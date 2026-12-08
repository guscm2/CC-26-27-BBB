"""Broker: sessions, subscriptions, reliable per-destination delivery and peer brokers.

Neighbour brokers (phase 4) are joined by flooding: every publication accepted
by this broker is forwarded as PUBLISH to every neighbour except the one it came
from (split horizon), with the same per-destination ACKs, retransmissions and
eviction used for subscribers. Subscriptions never leave the broker where they
were made: each broker delivers to its own subscribers by their filters.
"""

from __future__ import annotations

from dataclasses import dataclass, field
import errno
import ipaddress
import secrets
import selectors
import socket
import time

from config import BrokerConfig
from protocol import (
    IO_BATCH, Kind, MAX_CONTROL_BUFFER, Role, MAX_DATAGRAM, MAX_ID, RETRY_INTERVAL,
    ProtocolError, ack_packet, decode_datagram, encode_control, error_body,
    hello_body, matches, parse_filter, parse_hello, parse_publication, parse_welcome,
    pop_control_frame, publication_packet, welcome_body,
)

PEER_RETRY = 0.1             # seconds between attempts to (re)connect to a neighbour
PEER_HELLO_ID = 1            # transmission_id of the HELLO a broker sends to a neighbour
RECEIVERS = (Role.SUBSCRIBER, Role.BROKER)   # sessions that receive publications
SENDERS = (Role.PUBLISHER, Role.BROKER)      # sessions that send publications


@dataclass
class Pending:
    packet: bytes
    topic: str
    sent_at: float


@dataclass
class Client:
    """One SubControl connection: a publisher, a subscriber or a neighbour broker."""
    sock: socket.socket
    address: tuple                       # TCP address of the other side
    incoming: bytearray = field(default_factory=bytearray)
    outgoing: bytearray = field(default_factory=bytearray)
    role: Role | None = None
    client_id: str = ""
    session_id: int = 0
    endpoint: tuple | None = None        # UDP address of the other side
    ready: bool = False
    closing: bool = False
    subscriptions: dict = field(default_factory=dict)   # filter -> qos wanted by it
    pending: dict = field(default_factory=dict)         # txid -> Pending sent to it
    seen: set = field(default_factory=set)              # G2 identities received from it
    waiting_since: float | None = None
    next_transmission_id: int = 1
    # Neighbour brokers only.
    peer: tuple | None = None            # configured control address (if we dialled it)
    connecting: bool = False             # our TCP connect still in progress


def _order(address, port):
    return int(ipaddress.IPv4Address(address)), port


class Broker:
    def __init__(self, broker_id: str, config: BrokerConfig):
        self.broker_id = broker_id
        self.config = config
        self.selector = selectors.DefaultSelector()
        self.clients = {}
        self.sessions = {}
        self.running = False
        self.listener = None
        self.udp = None
        # Of two neighbours, the one with the lower (IP, control port) opens the session.
        me = _order(config.bind, config.control_port)
        self.peer_ips = {address for address, _ in config.peers}
        self.to_dial = {peer: 0.0 for peer in config.peers if me < _order(*peer)}
        self.dialled = {}                # configured peer -> Client while connecting/connected

    def run(self):
        deadline = time.monotonic() + self.config.duration
        self.running = True
        try:
            self.listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            self.listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            self.listener.bind((self.config.bind, self.config.control_port))
            self.listener.listen()
            self.listener.setblocking(False)
            self.udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            self.udp.bind((self.config.bind, self.config.data_port))
            self.udp.setblocking(False)
            self.selector.register(self.listener, selectors.EVENT_READ, "listener")
            self.selector.register(self.udp, selectors.EVENT_READ, "udp")
            while self.running:
                now = time.monotonic()
                if now >= deadline:
                    break
                self._dial_peers(now)
                self._timers(now)
                # Bounded reads prevent a busy client starving other sessions.
                for key, mask in self.selector.select(min(0.05, deadline - now)):
                    if key.data == "listener":
                        self._accept()
                    elif key.data == "udp":
                        self._receive_datagrams()
                    else:
                        self._control_io(key.data, mask)
        finally:
            self.close()

    def stop(self):
        self.running = False

    def close(self):
        self.running = False
        for client in list(self.clients.values()):
            self._disconnect(client)
        self.selector.close()
        for sock in (self.listener, self.udp):
            if sock is not None:
                sock.close()

    # --- Connections -----------------------------------------------------------

    def _accept(self):
        for _ in range(IO_BATCH):
            try:
                sock, address = self.listener.accept()
            except BlockingIOError:
                break
            sock.setblocking(False)
            client = Client(sock, address)
            self.clients[sock] = client
            self.selector.register(sock, selectors.EVENT_READ, client)

    def _dial_peers(self, now):
        """Open (or reopen) the sessions this broker is responsible for starting."""
        for peer, retry_at in self.to_dial.items():
            if peer in self.dialled or now < retry_at:
                continue
            sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            sock.setblocking(False)
            try:
                sock.bind((self.config.bind, 0))      # source address = our own address
                result = sock.connect_ex(peer)
            except OSError:
                result = errno.ECONNREFUSED
            if result not in (0, errno.EINPROGRESS, errno.EWOULDBLOCK, errno.EALREADY):
                sock.close()
                self.to_dial[peer] = now + PEER_RETRY
                continue
            link = Client(sock, peer, role=Role.BROKER, peer=peer, connecting=True)
            self.clients[sock] = link
            self.dialled[peer] = link
            self.selector.register(sock, selectors.EVENT_WRITE, link)

    def _disconnect(self, client):
        if client.sock not in self.clients:
            return
        self.selector.unregister(client.sock)
        del self.clients[client.sock]
        if self.sessions.get(client.session_id) is client:
            del self.sessions[client.session_id]
        client.ready = False
        client.closing = True
        client.waiting_since = None
        client.pending.clear()
        client.seen.clear()
        client.subscriptions.clear()
        client.sock.close()
        if client.peer is not None:
            # We started this session, so we are the one who reopens it.
            self.dialled.pop(client.peer, None)
            self.to_dial[client.peer] = time.monotonic() + PEER_RETRY

    def _interest(self, client):
        if client.sock in self.clients:
            mask = selectors.EVENT_READ
            if client.outgoing:
                mask |= selectors.EVENT_WRITE
            self.selector.modify(client.sock, mask, client)

    def _queue(self, client, data):
        client.outgoing.extend(data)
        if len(client.outgoing) > MAX_CONTROL_BUFFER:
            self._disconnect(client)
        else:
            self._interest(client)

    def _reply(self, client, kind, transmission_id, body=b""):
        self._queue(client, encode_control(kind, transmission_id, body))

    def _control_io(self, client, mask):
        if client.sock not in self.clients:
            return
        try:
            if client.connecting:
                if client.sock.getsockopt(socket.SOL_SOCKET, socket.SO_ERROR):
                    self._disconnect(client)
                    return
                client.connecting = False
                self._queue(client, encode_control(Kind.HELLO, PEER_HELLO_ID, hello_body(
                    Role.BROKER, self.config.data_port, self.broker_id)))
                return
            if mask & selectors.EVENT_READ and not client.closing:
                try:
                    data = client.sock.recv(65536)
                except BlockingIOError:
                    data = None
                if data == b"":
                    self._disconnect(client)
                    return
                if data:
                    client.incoming.extend(data)
                    while not client.closing and client.sock in self.clients:
                        frame = pop_control_frame(client.incoming)
                        if frame is None:
                            break
                        self._control_message(client, frame)
            if client.sock not in self.clients:
                return
            if mask & selectors.EVENT_WRITE and client.outgoing:
                try:
                    sent = client.sock.send(client.outgoing)
                except BlockingIOError:
                    sent = 0
                del client.outgoing[:sent]
                if not client.outgoing:
                    if client.closing:
                        self._disconnect(client)
                        return
                    # WELCOME has actually been written before UDP is accepted.
                    client.ready = client.role is not None and client.session_id != 0
                self._interest(client)
        except (OSError, ProtocolError):
            self._disconnect(client)

    # --- SubControl --------------------------------------------------------------

    def _control_message(self, client, frame):
        if frame.kind in (Kind.WELCOME, Kind.OK, Kind.ERROR):
            self._peer_welcome(client, frame)    # replies are never answered
            return
        try:
            if client.role is None:
                if frame.kind != Kind.HELLO:
                    raise ProtocolError("HELLO must be the first message")
                role, port, client_id = parse_hello(frame.body)
                if role == Role.BROKER and client.address[0] not in self.peer_ips:
                    raise ProtocolError("not a configured peer")
                endpoint = (client.address[0], port)
                if any(c.client_id == client_id or c.endpoint == endpoint
                       for c in self.sessions.values()):
                    raise ProtocolError("client ID or UDP endpoint already in use")
                session_id = secrets.randbits(32)
                while not session_id or session_id in self.sessions:
                    session_id = secrets.randbits(32)
                client.role, client.endpoint, client.client_id = role, endpoint, client_id
                client.session_id = session_id
                self.sessions[session_id] = client
                self._reply(client, Kind.WELCOME, frame.transmission_id,
                            welcome_body(session_id, self.config.data_port, self.broker_id))
            elif frame.kind == Kind.SUBSCRIBE and client.role == Role.SUBSCRIBER:
                topic_filter = parse_filter(frame.body)
                client.subscriptions[topic_filter] = frame.qos
                self._reply(client, Kind.OK, frame.transmission_id)
            elif frame.kind == Kind.UNSUBSCRIBE and client.role == Role.SUBSCRIBER:
                topic_filter = parse_filter(frame.body)
                client.subscriptions.pop(topic_filter, None)
                # Cancel retransmissions of topics with no remaining interest.
                for txid, pending in list(client.pending.items()):
                    if not any(matches(pending.topic, f) for f in client.subscriptions):
                        del client.pending[txid]
                if not client.pending:
                    client.waiting_since = None
                self._reply(client, Kind.OK, frame.transmission_id)
            elif frame.kind == Kind.BYE and not frame.body:
                client.closing = True
                client.ready = False
                client.pending.clear()
                client.subscriptions.clear()
                self._reply(client, Kind.OK, frame.transmission_id)
            else:
                raise ProtocolError("message not allowed for this session")
        except ProtocolError as exc:
            self._reply(client, Kind.ERROR, frame.transmission_id, error_body(str(exc)))
            if client.role is None:
                client.closing = True

    def _peer_welcome(self, link, frame):
        """WELCOME to the HELLO this broker sent to a neighbour; anything else closes it."""
        try:
            if (link.peer is None or link.session_id != 0 or frame.kind != Kind.WELCOME
                    or frame.transmission_id != PEER_HELLO_ID):
                raise ProtocolError("unexpected reply")
            session_id, data_port, broker_id = parse_welcome(frame.body)
            if session_id in self.sessions:
                raise ProtocolError("session ID already in use here")   # reconnect
            link.session_id, link.client_id = session_id, broker_id
            link.endpoint = (link.address[0], data_port)
            self.sessions[session_id] = link
            link.ready = True
        except ProtocolError:
            self._disconnect(link)

    # --- EventCast ---------------------------------------------------------------

    def _send_udp(self, packet, endpoint):
        try:
            self.udp.sendto(packet, endpoint)
        except OSError:
            # UDP failures are retried by the sender's timer, never a blocking wait.
            pass

    def _receive_datagrams(self):
        for _ in range(IO_BATCH):
            try:
                data, address = self.udp.recvfrom(MAX_DATAGRAM + 1)
            except OSError:          # includes BlockingIOError: nothing more to read
                break
            try:
                frame = decode_datagram(data)
                # The session_id in the EventCast header finds the sender's session.
                client = self.sessions.get(frame.session_id)
                if frame.kind == Kind.PUBLISH:
                    if not self._valid_sender(client, address, SENDERS):
                        continue
                    self._publish(client, frame.transmission_id, parse_publication(frame))
                elif frame.kind == Kind.ACK:
                    if not self._valid_sender(client, address, RECEIVERS):
                        continue
                    if frame.transmission_id in client.pending:
                        del client.pending[frame.transmission_id]
                        client.waiting_since = time.monotonic() if client.pending else None
            except ProtocolError:
                # One malformed datagram must not kill unrelated sessions.
                continue

    @staticmethod
    def _valid_sender(client, address, roles):
        return (client is not None and client.ready and not client.closing
                and client.role in roles and client.endpoint == address)

    def _publish(self, sender, transmission_id, publication):
        """Deliver to matching local subscribers and flood to the other neighbours."""
        identity = (publication.topic, publication.message_id)
        if publication.qos == 1 or identity not in sender.seen:
            now = time.monotonic()
            for dest in list(self.sessions.values()):
                # Never back to where it came from (split horizon).
                if (dest is sender or dest.role not in RECEIVERS
                        or not dest.ready or dest.closing):
                    continue
                if dest.role == Role.BROKER:
                    # Flooding: a neighbour gets everything, with the flow's guarantee.
                    qos, kind = publication.qos, Kind.PUBLISH
                else:
                    guarantees = [qos for topic_filter, qos in dest.subscriptions.items()
                                  if matches(publication.topic, topic_filter)]
                    if not guarantees:
                        continue
                    qos, kind = min(publication.qos, max(guarantees)), Kind.DELIVER
                if dest.next_transmission_id > MAX_ID:
                    # No ID reuse while an old ACK might still arrive.
                    self._disconnect(dest)
                    continue
                txid = dest.next_transmission_id
                dest.next_transmission_id += 1
                packet = publication_packet(
                    kind, txid, dest.session_id, qos,
                    publication.message_id, publication.topic, publication.payload)
                dest.pending[txid] = Pending(packet, publication.topic, now)
                if dest.waiting_since is None:
                    dest.waiting_since = now
                self._send_udp(packet, dest.endpoint)
            if publication.qos == 2:
                sender.seen.add(identity)
        # The ACK means accepted by this broker, not that every recipient has it.
        self._send_udp(ack_packet(transmission_id, sender.session_id), sender.endpoint)

    def _timers(self, now):
        for client in list(self.sessions.values()):
            if not client.pending:
                continue
            if now - client.waiting_since >= self.config.evict_after:
                self._disconnect(client)
                continue
            for pending in client.pending.values():
                if now - pending.sent_at >= RETRY_INTERVAL:
                    self._send_udp(pending.packet, client.endpoint)
                    pending.sent_at = now
