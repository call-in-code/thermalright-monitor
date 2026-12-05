"""Mirror a Windows monitor onto the panel, following the settings file."""
from __future__ import annotations

import ctypes
import logging
import re
import sys
import time
from dataclasses import replace

import usb.core
from PIL import Image, ImageEnhance

from .config import ConfigWatcher, Settings, write_status
from .imaging import prepare, test_card, to_jpeg
from .protocol import LyDisplay, PanelInfo, ProtocolError

KEEPALIVE_S = 1.0
TEST_CARD_S = 10
log = logging.getLogger(__name__)

_OUTPUT_RE = re.compile(r"Device\[(\d+)\] Output\[(\d+)\]: Res:\((\d+), (\d+)\)")


def find_camera(size: tuple[int, int]):
    """Return a DXGI desktop-duplication camera for the output of the given size, or None."""
    import dxcam  # Windows only

    for device, output, w, h in _OUTPUT_RE.findall(dxcam.output_info()):
        if (int(w), int(h)) == size:
            return dxcam.create(device_idx=int(device), output_idx=int(output), output_color="BGRA")
    return None


def effective_panel(panel: PanelInfo, settings: Settings, rotate: str) -> PanelInfo:
    if rotate != "auto":
        return replace(panel, rotate_180=rotate == "180")
    return replace(panel, rotate_180=panel.rotate_180 != settings.flip)


def render(img: Image.Image, panel: PanelInfo, settings: Settings) -> bytes:
    img = prepare(img, panel)
    if settings.brightness < 100:
        img = ImageEnhance.Brightness(img).enhance(settings.brightness / 100)
    return to_jpeg(img, settings.quality)


def frame_to_image(frame) -> Image.Image:
    h, w = frame.shape[:2]
    return Image.frombuffer("RGB", (w, h), frame.tobytes(), "raw", "BGRX", 0, 1)


def single_instance() -> bool:
    """Hold a named mutex for the life of the process; False if another stream already holds it."""
    if sys.platform != "win32":
        return True
    kernel32 = ctypes.windll.kernel32
    kernel32.CreateMutexW.restype = ctypes.c_void_p
    single_instance.handle = kernel32.CreateMutexW(None, False, "Local\\ThermalrightMonitorStream")
    return kernel32.GetLastError() != 183  # ERROR_ALREADY_EXISTS


def run(rotate: str = "auto") -> None:
    """Stream forever, reconnecting when the panel or the monitor goes away."""
    if not single_instance():
        log.info("another stream is already running; exiting")
        return
    watcher = ConfigWatcher()
    display = LyDisplay()
    cam = None
    while True:
        settings = watcher.poll()
        try:
            if not settings.enabled:
                if display.dev is not None:
                    black = Image.new("RGB", display.info.size)
                    display.send_jpeg(to_jpeg(black))
                    display.close()
                    log.info("turned off in settings")
                write_status(state="off")
                time.sleep(1)
                continue

            if display.dev is None:
                panel = display.open()
                log.info("panel %s connected: %dx%d (model %d, sub %d)", panel.device_id,
                         panel.width, panel.height, panel.model_code, panel.sub_code)
            if cam is None:
                cam = find_camera(display.info.size)
                if cam is None:
                    log.warning("no %dx%d monitor found; is the virtual display installed?", *display.info.size)
                    write_status(state="no-monitor", width=display.info.width, height=display.info.height)
                    time.sleep(2)
                    continue
                log.info("capturing %dx%d monitor", cam.width, cam.height)

            last_image, last_sent, last_key = None, 0.0, None
            frames, window_start, status_at = 0, time.monotonic(), 0.0
            fps_now = 0.0
            while True:
                start = time.monotonic()
                settings = watcher.poll()
                if not settings.enabled:
                    break
                panel = effective_panel(display.info, settings, rotate)
                key = (panel.rotate_180, settings.brightness, settings.quality)

                frame = cam.grab()  # None when nothing changed since the last grab
                if frame is not None:
                    last_image = frame_to_image(frame)
                testing = time.time() < settings.test_until
                source = test_card(panel.width, panel.height) if testing else last_image
                changed = frame is not None or testing or key != last_key
                if source is not None and (changed or start - last_sent >= KEEPALIVE_S):
                    display.send_jpeg(render(source, panel, settings))
                    last_sent, last_key = start, key
                    frames += 1

                if start - window_start >= 2:
                    fps_now = frames / (start - window_start)
                    frames, window_start = 0, start
                if start - status_at >= 1:
                    status_at = start
                    write_status(state="test" if testing else "streaming", fps=round(fps_now, 1),
                                 width=panel.width, height=panel.height, panel_id=panel.device_id)
                time.sleep(max(0.0, 1.0 / settings.fps - (time.monotonic() - start)))
        except ProtocolError as exc:
            write_status(state="error", error=str(exc))
            raise  # unknown panel: retrying will not help
        except FileNotFoundError:
            write_status(state="no-panel")
            time.sleep(2)
        except usb.core.USBError as exc:
            log.warning("usb error: %s; reconnecting", exc)
            write_status(state="no-panel", error=str(exc))
            display.close()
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
