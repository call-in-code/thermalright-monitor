"""Mirror a Windows monitor onto the panel."""
from __future__ import annotations

import logging
import re
import time

import usb.core
from PIL import Image

from .imaging import prepare, to_jpeg
from .protocol import LyDisplay, PanelInfo, ProtocolError

KEEPALIVE_S = 1.0
log = logging.getLogger(__name__)

_OUTPUT_RE = re.compile(r"Device\[(\d+)\] Output\[(\d+)\]: Res:\((\d+), (\d+)\)")


def find_camera(size: tuple[int, int]):
    """Return a DXGI desktop-duplication camera for the output of the given size, or None."""
    import dxcam  # Windows only

    for device, output, w, h in _OUTPUT_RE.findall(dxcam.output_info()):
        if (int(w), int(h)) == size:
            return dxcam.create(device_idx=int(device), output_idx=int(output), output_color="BGRA")
    return None


def frame_to_jpeg(frame, panel: PanelInfo, quality: int) -> bytes:
    h, w = frame.shape[:2]
    img = Image.frombuffer("RGB", (w, h), frame.tobytes(), "raw", "BGRX", 0, 1)
    return to_jpeg(prepare(img, panel), quality)


def run(fps: float = 30, quality: int = 85, rotate: str = "auto") -> None:
    """Stream forever, reconnecting when the panel or the monitor goes away."""
    frame_s = 1.0 / fps
    display = LyDisplay(rotate=rotate)
    cam = None
    while True:
        try:
            if display.info is None or display.dev is None:
                panel = display.open()
                log.info("panel %s connected: %dx%d (model %d, sub %d)", panel.device_id,
                         panel.width, panel.height, panel.model_code, panel.sub_code)
            panel = display.info
            if cam is None:
                cam = find_camera(panel.size)
                if cam is None:
                    log.warning("no %dx%d monitor found; is the virtual display installed?", *panel.size)
                    time.sleep(2)
                    continue
                log.info("capturing %dx%d monitor", cam.width, cam.height)

            jpeg, last_sent = None, 0.0
            frames, window_start = 0, time.monotonic()
            while True:
                start = time.monotonic()
                frame = cam.grab()  # None when nothing changed since the last grab
                if frame is not None:
                    jpeg = frame_to_jpeg(frame, panel, quality)
                if jpeg is not None and (frame is not None or start - last_sent >= KEEPALIVE_S):
                    display.send_jpeg(jpeg)
                    last_sent = start
                    frames += 1
                if start - window_start >= 60:
                    log.info("%.1f fps over the last minute", frames / (start - window_start))
                    frames, window_start = 0, start
                time.sleep(max(0.0, frame_s - (time.monotonic() - start)))
        except ProtocolError:
            raise  # unknown panel: retrying will not help
        except FileNotFoundError:
            time.sleep(2)  # panel not plugged in
        except usb.core.USBError as exc:
            log.warning("usb error: %s; reconnecting", exc)
            display.close()
            display.info = None
            time.sleep(2)
        except Exception as exc:  # display topology changes surface as assorted DXGI/COM errors
            log.warning("capture error: %r; looking for the monitor again", exc)
            if cam is not None:
                try:
                    cam.release()
                except Exception:
                    pass
            cam = None
            time.sleep(2)
