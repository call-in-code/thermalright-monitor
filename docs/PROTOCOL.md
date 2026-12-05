# Thermalright LCD USB protocol ("LY", USB 0416:5408)

This describes how the panel is driven over USB, worked out for interoperability by
studying how the vendor's Windows app (TRCC 2.1.8) talks to the panel and checking each step
against a real Trofeo Vision 11.3. No vendor code is included in this repository.

All multi-byte numbers are little-endian.

## USB

| | |
|---|---|
| Vendor / product | `0416:5408` (product string `USBDISPLAY`) |
| Driver | WinUSB, bound automatically through Microsoft OS descriptors; no vendor driver needed |
| Interface | 0, class `FF` (vendor-specific), configuration 1 |
| Endpoints | `0x09` bulk OUT, `0x81` bulk IN, 512-byte packets |

## Device info (handshake)

Host sends 2048 bytes to `0x09`:

```
02 FF 00 00 00 00 00 00 01 00 00 ... 00
```

Panel answers 512 bytes on `0x81`. Fields known so far:

| Offset | Size | Meaning |
|---|---|---|
| 0 | 2 | `03 FF` |
| 8 | 1 | `01` |
| 16 | 4 | Panel ID (the end of the USB serial number, byte-reversed) |
| 20 | 1 | Panel model code (see below) |
| 22 | 1 | Sub code; the vendor app uses `sub + 1` to choose orientation |
| 24 | 4 | Width reported by the panel |
| 28 | 4 | Height reported by the panel |

Model codes (values 0 to 3 are treated as 1):

| Code | Resolution used by the vendor app | Seen on |
|---|---|---|
| 1 | 1920 × 462 | |
| 4 | 1280 × 480 | |
| 5 | 1920 × 440 | Trofeo Vision 11.3 (panel reports 1920 × 480) |

For the 1920-wide panels the vendor app rotates the image by 180° unless `sub + 1` is 2 or 4.

## Frames

Each frame is a baseline JPEG at the panel resolution, at most 450,000 bytes. The vendor app
starts at quality 95 and steps down when a frame is too large.

The JPEG is cut into 496-byte chunks. Each chunk travels in a 512-byte packet:

| Offset | Size | Value |
|---|---|---|
| 0 | 2 | `01 FF` |
| 2 | 4 | Total JPEG length |
| 6 | 2 | Bytes of JPEG in this packet (496, or the remainder in the last packet) |
| 8 | 1 | `01` |
| 9 | 2 | Number of packets in the frame (`length / 496 + 1`) |
| 11 | 2 | Index of this packet, from 0 |
| 13 | 3 | `00 00 00` |
| 16 | 496 | JPEG bytes, zero padded |

Zero-filled packets are added until the count is a multiple of four. The result is written to
`0x09` in 4096-byte transfers (a final 2048 when that is what remains), then the host reads 512
bytes from `0x81` as the acknowledgement before sending the next frame.

The handshake is needed once per connection. On a Trofeo Vision 11.3 a 1920 × 440 frame of about
60 to 110 KB takes 15 to 30 ms, so 30 fps is comfortable.

## Other panels the vendor app supports

The same app drives several other USB panels with related protocols. They are not supported here
yet; these notes are a starting point for anyone who owns one.

| USB id | Out endpoint | Notes |
|---|---|---|
| `87AD:70DB` | `0x01` | 64-byte header starting `12 34 56 78`, command at byte 4 (2 = picture), width and height at 8 and 12, length at 60, then the JPEG. Zero-length packet when the transfer is a multiple of 512. |
| `0416:5302` | `0x02` | 20-byte header starting `DA DB DC DD`, length at 16, whole transfer rounded up to 512. |
| `0416:5406` | `0x02` | 16-byte header starting `F5 01 01 00 BC FF B6 C8`, length at 12, followed by raw frame data; 16-byte reply after each frame. |
| `0416:5409` | `0x02` | Same chunking as above with byte 8 = `02`, frame data taken after a 20-byte header. |

If you have one of these, please open an issue with the output of a USB capture or of
`trmonitor info` (once support is added).
