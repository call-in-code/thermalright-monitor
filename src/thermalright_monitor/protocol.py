"""USB protocol for Thermalright LCD panels that use the "LY" bulk protocol (USB 0416:5408).

See docs/PROTOCOL.md for the byte-level description.
"""
from __future__ import annotations

import struct
from dataclasses import dataclass, replace

import libusb_package
import usb.core
import usb.util

VID = 0x0416
PID = 0x5408
EP_OUT = 0x09
EP_IN = 0x81

CHUNK = 496      # JPEG bytes carried per packet
PACKET = 512     # packet size on the wire (16-byte header + chunk + padding)
BLOCK = 4096     # bytes per bulk write
MAX_JPEG = 450_000

DEVICE_INFO_QUERY = bytes([0x02, 0xFF, 0, 0, 0, 0, 0, 0, 0x01]) + bytes(2048 - 9)

# Byte 20 of the device-info reply selects the panel. Values 0-3 are treated as 1.
PANEL_SIZES = {
    1: (1920, 462),
    4: (1280, 480),
    5: (1920, 440),
}


class ProtocolError(Exception):
    pass


@dataclass(frozen=True)
class PanelInfo:
    device_id: str
    model_code: int
    sub_code: int
    width: int
    height: int
    rotate_180: bool
    reported_size: tuple[int, int]

    @property
    def size(self) -> tuple[int, int]:
        return self.width, self.height


def parse_device_info(reply: bytes) -> PanelInfo:
    """Decode the 512-byte reply to DEVICE_INFO_QUERY."""
    if len(reply) < 32 or reply[0] != 0x03 or reply[1] != 0xFF or reply[8] != 0x01:
        raise ProtocolError(f"unexpected device-info reply: {reply[:16].hex(' ')}")
    model = reply[20] if reply[20] > 3 else 1
    sub = reply[22] + 1
    if model not in PANEL_SIZES:
        raise ProtocolError(
            f"unknown panel model code {reply[20]} (reply {reply[:32].hex(' ')}); "
            "please open an issue with this line")
    width, height = PANEL_SIZES[model]
    # The vendor app rotates the 1920-wide panels by 180 degrees unless the sub code is 2 or 4.
    rotate = width == 1920 and sub not in (2, 4)
    reported = struct.unpack_from("<II", reply, 24)
    return PanelInfo(
        device_id=reply[16:20].hex().upper(),
        model_code=reply[20],
        sub_code=sub,
        width=width,
        height=height,
        rotate_180=rotate,
        reported_size=reported,
    )


def packetize(jpeg: bytes) -> bytes:
    """Split a JPEG into 512-byte packets, padded to a multiple of four packets."""
    total = len(jpeg)
    if total > MAX_JPEG:
        raise ValueError(f"JPEG is {total} bytes; the panel accepts at most {MAX_JPEG}")
    count = total // CHUNK + 1
    out = bytearray()
    for index in range(count):
        size = total % CHUNK if index == count - 1 else CHUNK
        header = struct.pack("<BBIHBHH3x", 0x01, 0xFF, total, size, 0x01, count, index)
        data = jpeg[index * CHUNK: index * CHUNK + size]
        out += header + data + bytes(PACKET - len(header) - len(data))
    while (len(out) // PACKET) % 4:
        out += bytes(PACKET)
    return bytes(out)


class LyDisplay:
    """An open connection to one panel. Use as a context manager."""

    def __init__(self, timeout_ms: int = 1000, rotate: str = "auto"):
        """rotate: "auto" uses the panel's own setting; "0" or "180" overrides it."""
        self.timeout_ms = timeout_ms
        self.rotate = rotate
        self.dev = None
        self.info: PanelInfo | None = None

    def open(self) -> PanelInfo:
        dev = usb.core.find(idVendor=VID, idProduct=PID, backend=libusb_package.get_libusb1_backend())
        if dev is None:
            raise FileNotFoundError(f"no display with USB id {VID:04x}:{PID:04x} found")
        dev.set_configuration(1)
        usb.util.claim_interface(dev, 0)
        self.dev = dev
        try:
            dev.write(EP_OUT, DEVICE_INFO_QUERY, timeout=self.timeout_ms)
            reply = bytes(dev.read(EP_IN, 512, timeout=self.timeout_ms))
            info = parse_device_info(reply)
            if self.rotate != "auto":
                info = replace(info, rotate_180=self.rotate == "180")
            self.info = info
        except Exception:
            self.close()
            raise
        return self.info

    def send_jpeg(self, jpeg: bytes) -> None:
        if self.dev is None:
            raise ProtocolError("display is not open")
        payload = packetize(jpeg)
        for offset in range(0, len(payload), BLOCK):
            self.dev.write(EP_OUT, payload[offset: offset + BLOCK], timeout=self.timeout_ms)
        self.dev.read(EP_IN, 512, timeout=2 * self.timeout_ms)

    def close(self) -> None:
        if self.dev is None:
            return
        try:
            usb.util.release_interface(self.dev, 0)
        except usb.core.USBError:
            pass
        usb.util.dispose_resources(self.dev)
        self.dev = None

    def __enter__(self) -> "LyDisplay":
        self.open()
        return self

    def __exit__(self, *exc) -> None:
        self.close()
