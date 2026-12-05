"""Settings shared by the settings window and the background stream, plus the stream's status report.

Both live in %ProgramData%\\Thermalright Monitor, which setup makes writable for signed-in users.
"""
from __future__ import annotations

import json
import os
import time
from dataclasses import asdict, dataclass, fields
from pathlib import Path

DATA_DIR = Path(os.environ.get("ProgramData", r"C:\ProgramData")) / "Thermalright Monitor"
CONFIG_FILE = DATA_DIR / "config.json"
STATUS_FILE = DATA_DIR / "status.json"
LOG_FILE = DATA_DIR / "trmonitor.log"
STATUS_STALE_S = 10


@dataclass
class Settings:
    enabled: bool = True          # show the screen on the panel; False blanks it
    flip: bool = False            # turn the picture upside down relative to the panel's own orientation
    brightness: int = 100         # 10-100 %, applied by darkening the picture
    fps: int = 30
    quality: int = 85             # JPEG quality
    test_until: float = 0.0       # show the test picture until this time (epoch seconds)

    @classmethod
    def load(cls) -> "Settings":
        try:
            raw = json.loads(CONFIG_FILE.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return cls()
        known = {f.name for f in fields(cls)}
        s = cls(**{k: v for k, v in raw.items() if k in known})
        s.brightness = max(10, min(100, int(s.brightness)))
        s.fps = max(1, min(60, int(s.fps)))
        s.quality = max(30, min(95, int(s.quality)))
        return s

    def save(self) -> None:
        DATA_DIR.mkdir(parents=True, exist_ok=True)
        tmp = CONFIG_FILE.with_suffix(".tmp")
        tmp.write_text(json.dumps(asdict(self), indent=2), encoding="utf-8")
        os.replace(tmp, CONFIG_FILE)


class ConfigWatcher:
    """Reloads Settings when the file changes; cheap to call every frame."""

    def __init__(self, interval_s: float = 1.0):
        self.interval_s = interval_s
        self._checked = 0.0
        self._mtime = None
        self.settings = Settings.load()

    def poll(self) -> Settings:
        now = time.monotonic()
        if now - self._checked >= self.interval_s:
            self._checked = now
            try:
                mtime = CONFIG_FILE.stat().st_mtime
            except OSError:
                mtime = None
            if mtime != self._mtime:
                self._mtime = mtime
                self.settings = Settings.load()
        return self.settings


def write_status(**status) -> None:
    try:
        DATA_DIR.mkdir(parents=True, exist_ok=True)
        tmp = STATUS_FILE.with_suffix(".tmp")
        tmp.write_text(json.dumps({**status, "updated": time.time()}), encoding="utf-8")
        os.replace(tmp, STATUS_FILE)
    except OSError:
        pass


def read_status() -> dict | None:
    """The stream's last report, or None when it is not running."""
    try:
        status = json.loads(STATUS_FILE.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    if time.time() - status.get("updated", 0) > STATUS_STALE_S:
        return None
    return status
