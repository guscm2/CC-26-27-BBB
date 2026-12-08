"""Binary SubControl (TCP) and EventCast (UDP) formats; see docs/protocol.md.

Each protocol has its own fixed header. Both start with the same byte:

    byte 0 : type (4 high bits) | qos (2 bits) | reserved (2 low bits, always 0)

SubControl header, TCP only (7 bytes):
    byte 0     : type | qos | reserved
    bytes 1-2  : body length (delimits messages in the TCP stream)
    bytes 3-6  : transmission_id (links a reply to its request)

EventCast header, UDP only (9 bytes):
    byte 0     : type | qos | reserved
    bytes 1-4  : transmission_id (sequence number confirmed by the ACK)
    bytes 5-8  : session_id

After the EventCast header, PUBLISH and DELIVER carry message_id (4),
topic length (1), payload length (2), the topic and the payload. ACK carries
nothing else.

All integers are unsigned big endian. A text field is 1 length byte followed
by that many UTF-8 bytes. IDs (transmission, session, message) use 4 bytes.
"""

from dataclasses import dataclass
from enum import IntEnum

CONTROL_HEADER_SIZE = 7
EVENT_HEADER_SIZE = 9
PUBLICATION_FIELDS_SIZE = 7              # message_id (4) + topic length (1) + payload length (2)
MAX_DATAGRAM = 65507                     # largest UDP payload over IPv4
MAX_CONTROL_BODY = 0xFFFF                # fits in the 2-byte length field
MAX_ID = (1 << 32) - 1                   # every ID is 4 bytes; counters never wrap
MAX_TEXT = 255                           # a text length is 1 byte
RETRY_INTERVAL = 0.25                    # UDP retransmission timer (seconds)
IO_BATCH = 64                            # max messages handled per socket event
MAX_CONTROL_BUFFER = 1024 * 1024         # max queued SubControl bytes per connection


class ProtocolError(ValueError):
    pass


class Kind(IntEnum):
    # SubControl (TCP)
    HELLO = 1
    WELCOME = 2
    SUBSCRIBE = 3
    UNSUBSCRIBE = 4
    OK = 5
    ERROR = 6
    BYE = 7
    # EventCast (UDP)
    PUBLISH = 8
    DELIVER = 9
    ACK = 10


CONTROL_KINDS = frozenset(k for k in Kind if k <= Kind.BYE)
EVENT_KINDS = frozenset({Kind.PUBLISH, Kind.DELIVER, Kind.ACK})
# Only these types carry a QoS (1 or 2) in the first byte; all others carry 0.
KINDS_WITH_QOS = frozenset({Kind.SUBSCRIBE, Kind.PUBLISH, Kind.DELIVER})


class Role(IntEnum):
    PUBLISHER = 1
    SUBSCRIBER = 2
    BROKER = 3


def uint(value, size):
    if not isinstance(value, int) or not 0 <= value < 1 << (size * 8):
        raise ProtocolError("integer outside field range")
    return value.to_bytes(size, "big")


def valid_name(value):
    """IDs, topics and filters: 1..255 UTF-8 bytes, no spaces or control characters."""
    return (bool(value) and len(value.encode("utf-8")) <= MAX_TEXT
            and not any(c.isspace() or ord(c) < 32 or 127 <= ord(c) <= 159
                        for c in value))


def text(value):
    data = value.encode("utf-8")
    return uint(len(data), 1) + data


def _decode_text(data):
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise ProtocolError("invalid UTF-8") from exc


class Reader:
    def __init__(self, data):
        self.data = data
        self.offset = 0

    def take(self, size):
        end = self.offset + size
        if size < 0 or end > len(self.data):
            raise ProtocolError("truncated body")
        value = self.data[self.offset:end]
        self.offset = end
        return value

    def number(self, size):
        return int.from_bytes(self.take(size), "big")

    def text(self):
        return _decode_text(self.take(self.number(1)))

    def finish(self):
        if self.offset != len(self.data):
            raise ProtocolError("unexpected trailing bytes")


# --- First byte (common to both headers) -------------------------------------

def _kind(kind, allowed, protocol):
    try:
        kind = Kind(kind)
    except ValueError as exc:
        raise ProtocolError("unknown message type") from exc
    if kind not in allowed:
        raise ProtocolError(f"{kind.name} is not a {protocol} message")
    return kind


def _check_qos(kind, qos):
    expected = (1, 2) if kind in KINDS_WITH_QOS else (0,)
    if qos not in expected:
        raise ProtocolError(f"invalid QoS {qos} for {kind.name}")


def _first_byte(kind, qos, allowed, protocol):
    kind = _kind(kind, allowed, protocol)
    _check_qos(kind, qos)
    return uint((kind << 4) | (qos << 2), 1)


def _read_first_byte(first, allowed, protocol):
    if first & 0b11:
        raise ProtocolError("reserved header bits must be zero")
    kind = _kind(first >> 4, allowed, protocol)
    qos = (first >> 2) & 0b11
    _check_qos(kind, qos)
    return kind, qos


# --- SubControl (TCP) --------------------------------------------------------

@dataclass(frozen=True)
class ControlFrame:
    kind: Kind
    qos: int
    transmission_id: int
    body: bytes


def encode_control(kind, transmission_id, body=b"", qos=0):
    first = _first_byte(kind, qos, CONTROL_KINDS, "SubControl")
    if len(body) > MAX_CONTROL_BODY:
        raise ProtocolError("body too large")
    return first + uint(len(body), 2) + uint(transmission_id, 4) + body


def read_control_header(data):
    """Return (kind, qos, body length, transmission_id) from the first 7 bytes."""
    if len(data) < CONTROL_HEADER_SIZE:
        raise ProtocolError("truncated header")
    kind, qos = _read_first_byte(data[0], CONTROL_KINDS, "SubControl")
    size = int.from_bytes(data[1:3], "big")
    return kind, qos, size, int.from_bytes(data[3:7], "big")


def pop_control_frame(buffer):
    """Consume one complete TCP message, leaving partial/coalesced data intact."""
    if len(buffer) < CONTROL_HEADER_SIZE:
        return None
    kind, qos, size, transmission_id = read_control_header(buffer)
    end = CONTROL_HEADER_SIZE + size
    if len(buffer) < end:
        return None
    frame = ControlFrame(kind, qos, transmission_id, bytes(buffer[CONTROL_HEADER_SIZE:end]))
    del buffer[:end]
    return frame


def hello_body(role, data_port, client_id):
    return uint(role, 1) + uint(data_port, 2) + text(client_id)


def parse_hello(body):
    reader = Reader(body)
    try:
        role = Role(reader.number(1))
    except ValueError as exc:
        raise ProtocolError("unknown role") from exc
    port, client_id = reader.number(2), reader.text()
    reader.finish()
    if not port or not valid_name(client_id):
        raise ProtocolError("invalid UDP port or client ID")
    return role, port, client_id


def welcome_body(session_id, data_port, broker_id):
    return uint(session_id, 4) + uint(data_port, 2) + text(broker_id)


def parse_welcome(body):
    reader = Reader(body)
    session_id, data_port, broker_id = reader.number(4), reader.number(2), reader.text()
    reader.finish()
    if not session_id or not data_port or not valid_name(broker_id):
        raise ProtocolError("invalid WELCOME")
    return session_id, data_port, broker_id


def filter_body(topic_filter):
    """Body of SUBSCRIBE and UNSUBSCRIBE (the QoS of a SUBSCRIBE is in the header)."""
    return text(topic_filter)


def parse_filter(body):
    reader = Reader(body)
    topic_filter = reader.text()
    reader.finish()
    validate_topic(topic_filter, is_filter=True)
    return topic_filter


def error_body(reason):
    data = reason.encode("utf-8")[:MAX_TEXT]
    return text(data.decode("utf-8", "ignore"))


def parse_error(body):
    reader = Reader(body)
    reason = reader.text()
    reader.finish()
    return reason


# --- EventCast (UDP) ---------------------------------------------------------

@dataclass(frozen=True)
class EventFrame:
    kind: Kind
    qos: int
    transmission_id: int
    session_id: int
    body: bytes


def encode_event(kind, transmission_id, session_id, body=b"", qos=0):
    first = _first_byte(kind, qos, EVENT_KINDS, "EventCast")
    packet = first + uint(transmission_id, 4) + uint(session_id, 4) + body
    if len(packet) > MAX_DATAGRAM:
        raise ProtocolError("datagram too large")
    return packet


def decode_datagram(data):
    """One UDP datagram is exactly one EventCast message."""
    if len(data) < EVENT_HEADER_SIZE:
        raise ProtocolError("truncated header")
    if len(data) > MAX_DATAGRAM:
        raise ProtocolError("datagram too large")
    kind, qos = _read_first_byte(data[0], EVENT_KINDS, "EventCast")
    transmission_id = int.from_bytes(data[1:5], "big")
    session_id = int.from_bytes(data[5:9], "big")
    body = bytes(data[EVENT_HEADER_SIZE:])
    if kind == Kind.ACK and body:
        raise ProtocolError("ACK has no body")
    return EventFrame(kind, qos, transmission_id, session_id, body)


def publication_packet(kind, transmission_id, session_id, qos, message_id, topic, payload):
    """PUBLISH or DELIVER: header + message_id, topic length, payload length, topic, payload."""
    if kind not in (Kind.PUBLISH, Kind.DELIVER):
        raise ProtocolError("not a publication")
    topic_bytes = topic.encode("utf-8")
    if len(topic_bytes) > MAX_TEXT:
        raise ProtocolError("topic too long")
    body = (uint(message_id, 4) + uint(len(topic_bytes), 1) + uint(len(payload), 2)
            + topic_bytes + payload)
    return encode_event(kind, transmission_id, session_id, body, qos)


def ack_packet(transmission_id, session_id):
    return encode_event(Kind.ACK, transmission_id, session_id)


@dataclass(frozen=True)
class Publication:
    """A PUBLISH/DELIVER as seen by the application (the session is in the frame header)."""
    qos: int
    message_id: int
    topic: str
    payload: bytes


def parse_publication(frame):
    if frame.kind not in (Kind.PUBLISH, Kind.DELIVER):
        raise ProtocolError("not a publication")
    reader = Reader(frame.body)
    message_id, topic_size, payload_size = reader.number(4), reader.number(1), reader.number(2)
    topic = _decode_text(reader.take(topic_size))
    payload = reader.take(payload_size)
    reader.finish()        # the datagram must have exactly the announced sizes
    validate_topic(topic)
    return Publication(frame.qos, message_id, topic, payload)


# --- Topics ------------------------------------------------------------------

def validate_topic(topic, is_filter=False):
    parts = topic.split("/")
    if not valid_name(topic) or any(not part for part in parts):
        raise ProtocolError("invalid topic")
    if is_filter and parts[-1] == "*":
        if len(parts) not in (2, 3) or any("*" in p for p in parts[:-1]):
            raise ProtocolError("invalid subscription filter")
    elif len(parts) != 3 or "*" in topic:
        raise ProtocolError("topic must have three levels and no wildcards")


def matches(topic, topic_filter):
    return topic.startswith(topic_filter[:-1]) if topic_filter.endswith("/*") else topic == topic_filter
