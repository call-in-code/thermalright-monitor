import struct

import pytest

from thermalright_monitor.protocol import (
    CHUNK, PACKET, ProtocolError, packetize, parse_device_info,
)

# Device-info reply captured from a Trofeo Vision 11.3 (panel id replaced).
TROFEO_11_3_REPLY = bytes.fromhex(
    "03ff000000000000 0100000000000000"
    "11223344 05000100 80070000 e0010000"
    "4100000000000000 000000002800 0000".replace(" ", "")
) + bytes(512 - 48)


def reassemble(wire: bytes) -> bytes:
    out = bytearray()
    for off in range(0, len(wire), PACKET):
        pkt = wire[off: off + PACKET]
        if pkt[:2] != b"\x01\xff":
            assert pkt == bytes(PACKET)  # padding packet
            continue
        total, size, _, count, index = struct.unpack_from("<IHBHH", pkt, 2)
        assert index == len(out) // CHUNK
        out += pkt[16: 16 + size]
    assert len(out) == total
    return bytes(out)


@pytest.mark.parametrize("length", [1, CHUNK - 1, CHUNK, CHUNK + 1, 4 * CHUNK, 67_154])
def test_packetize_roundtrip(length):
    data = bytes(i % 251 for i in range(length))
    wire = packetize(data)
    assert len(wire) % (4 * PACKET) == 0
    assert reassemble(wire) == data


def test_packet_header_layout():
    wire = packetize(bytes(1000))
    first = wire[:16]
    assert first[:2] == b"\x01\xff"
    assert struct.unpack_from("<I", first, 2)[0] == 1000
    assert struct.unpack_from("<H", first, 6)[0] == CHUNK
    assert first[8] == 1
    assert struct.unpack_from("<H", first, 9)[0] == 3  # 1000 // 496 + 1 packets
    assert struct.unpack_from("<H", first, 11)[0] == 0
    assert first[13:16] == b"\0\0\0"


def test_rejects_oversized_jpeg():
    with pytest.raises(ValueError):
        packetize(bytes(450_001))


def test_parse_trofeo_vision_11_3():
    info = parse_device_info(TROFEO_11_3_REPLY)
    assert info.device_id == "11223344"
    assert info.size == (1920, 440)
    assert info.reported_size == (1920, 480)
    assert info.sub_code == 2
    assert not info.rotate_180


def test_rotation_follows_sub_code():
    reply = bytearray(TROFEO_11_3_REPLY)
    reply[22] = 0  # sub code 1
    assert parse_device_info(bytes(reply)).rotate_180


def test_parse_rejects_bad_reply():
    with pytest.raises(ProtocolError):
        parse_device_info(bytes(512))


def test_parse_rejects_unknown_model():
    reply = bytearray(TROFEO_11_3_REPLY)
    reply[20] = 9
    with pytest.raises(ProtocolError):
        parse_device_info(bytes(reply))
