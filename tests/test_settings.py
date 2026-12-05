import json
import time

import pytest

from thermalright_monitor import config
from thermalright_monitor.protocol import parse_device_info
from thermalright_monitor.stream import effective_panel
from test_protocol import TROFEO_11_3_REPLY


@pytest.fixture(autouse=True)
def data_dir(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "DATA_DIR", tmp_path)
    monkeypatch.setattr(config, "CONFIG_FILE", tmp_path / "config.json")
    monkeypatch.setattr(config, "STATUS_FILE", tmp_path / "status.json")
    return tmp_path


def test_defaults_when_missing():
    s = config.Settings.load()
    assert s.enabled and not s.flip and s.brightness == 100 and s.fps == 30


def test_roundtrip_and_clamping(data_dir):
    config.Settings(brightness=50, flip=True, fps=20).save()
    assert config.Settings.load() == config.Settings(brightness=50, flip=True, fps=20)
    (data_dir / "config.json").write_text(json.dumps({"brightness": 0, "fps": 999, "unknown": 1}))
    s = config.Settings.load()
    assert s.brightness == 10 and s.fps == 60


def test_corrupt_file_falls_back_to_defaults(data_dir):
    (data_dir / "config.json").write_text("{not json")
    assert config.Settings.load() == config.Settings()


def test_status_goes_stale(data_dir):
    config.write_status(state="streaming")
    assert config.read_status()["state"] == "streaming"
    status = json.loads((data_dir / "status.json").read_text())
    status["updated"] = time.time() - 60
    (data_dir / "status.json").write_text(json.dumps(status))
    assert config.read_status() is None


def test_flip_combines_with_panel_orientation():
    panel = parse_device_info(TROFEO_11_3_REPLY)  # panel's own setting: not rotated
    assert not effective_panel(panel, config.Settings(), "auto").rotate_180
    assert effective_panel(panel, config.Settings(flip=True), "auto").rotate_180
    # an explicit --rotate wins over the settings file
    assert not effective_panel(panel, config.Settings(flip=True), "0").rotate_180
