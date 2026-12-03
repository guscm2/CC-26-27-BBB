"""Binary SubControl/EventCast wire format; see docs/protocol.md.

Fixed header (7 bytes), the same on TCP and UDP:

    byte 0     : type (4 high bits) | qos (2 bits) | reserved (2 low bits, always 0)
    bytes 1-2  : body length
    bytes 3-6  : transmission_id

All integers are unsigned big endian. A text field is 1 length byte followed by
that many UTF-8 bytes. IDs (transmission, session, message) use 4 bytes.
"""

from dataclasses import dataclass
from enum import IntEnum

HEADER_SIZE = 7
MAX_DATAGRAM = 65507                     # largest UDP payload over IPv4
MAX_BODY = MAX_DATAGRAM - HEADER_SIZE    # fits in the 2-byte length field
MAX_ID = (1 << 32) - 1                   # every ID is 4 bytes; counters never wrap
MAX_TEXT = 255                           # a text length is 1 byte
RETRY_INTERVAL = 0.25                    # UDP retransmission timer (seconds)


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


# Only these types carry a QoS (1 or 2) in the header; all others carry 0.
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
        try:
            return self.take(self.number(1)).decode("utf-8")
        except UnicodeDecodeError as exc:
            raise ProtocolError("invalid UTF-8") from exc

    def rest(self):
        return self.take(len(self.data) - self.offset)

    def finish(self):
        if self.offset != len(self.data):
            raise ProtocolError("unexpected trailing bytes")


@dataclass(frozen=True)
class Frame:
    kind: Kind
    qos: int
    transmission_id: int
    body: bytes


def _check_qos(kind, qos):
    expected = (1, 2) if kind in KINDS_WITH_QOS else (0,)
    if qos not in expected:
        raise ProtocolError(f"invalid QoS {qos} for {kind.name}")


def encode_frame(kind, transmission_id, body=b"", qos=0):
    try:
        kind = Kind(kind)
    except ValueError as exc:
        raise ProtocolError("unknown message type") from exc
    _check_qos(kind, qos)
    if len(body) > MAX_BODY:
        raise ProtocolError("body too large")
    first = (kind << 4) | (qos << 2)
    return uint(first, 1) + uint(len(body), 2) + uint(transmission_id, 4) + body


def read_header(data):
    """Return (kind, qos, body length, transmission_id) from the first 7 bytes."""
    if len(data) < HEADER_SIZE:
        raise ProtocolError("truncated header")
    first = data[0]
    if first & 0b11:
        raise ProtocolError("reserved header bits must be zero")
    try:
        kind = Kind(first >> 4)
    except ValueError as exc:
        raise ProtocolError("unknown message type") from exc
    qos = (first >> 2) & 0b11
    _check_qos(kind, qos)
    size = int.from_bytes(data[1:3], "big")
    if size > MAX_BODY:
        raise ProtocolError("body too large")
    return kind, qos, size, int.from_bytes(data[3:7], "big")


def decode_datagram(data):
    kind, qos, size, transmission_id = read_header(data)
    if len(data) != HEADER_SIZE + size:
        raise ProtocolError("datagram length mismatch")
    return Frame(kind, qos, transmission_id, bytes(data[HEADER_SIZE:]))


def pop_frame(buffer):
    """Consume one complete TCP frame, leaving partial/coalesced frames intact."""
    if len(buffer) < HEADER_SIZE:
        return None
    kind, qos, size, transmission_id = read_header(buffer)
    end = HEADER_SIZE + size
    if len(buffer) < end:
        return None
    frame = Frame(kind, qos, transmission_id, bytes(buffer[HEADER_SIZE:end]))
    del buffer[:end]
    return frame


# --- SubControl bodies -------------------------------------------------------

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


# --- EventCast bodies --------------------------------------------------------

@dataclass(frozen=True)
class Publication:
    session_id: int
    qos: int
    message_id: int
    topic: str
    payload: bytes


def publication_body(session_id, message_id, topic, payload):
    """Body of PUBLISH and DELIVER; the payload is whatever follows the topic."""
    return uint(session_id, 4) + uint(message_id, 4) + text(topic) + payload


def parse_publication(frame):
    reader = Reader(frame.body)
    session_id, message_id, topic = reader.number(4), reader.number(4), reader.text()
    payload = reader.rest()
    validate_topic(topic)
    return Publication(session_id, frame.qos, message_id, topic, payload)


def ack_body(session_id):
    return uint(session_id, 4)


def parse_ack(body):
    reader = Reader(body)
    session_id = reader.number(4)
    reader.finish()
    return session_id
