"""Settings window: what the panel is doing, and the controls people need day to day."""
from __future__ import annotations

import os
import subprocess
import sys
import time
import tkinter as tk
import webbrowser
from pathlib import Path
from tkinter import ttk

from . import __version__
from .config import LOG_FILE, Settings, read_status

HELP_URL = "https://github.com/call-in-code/thermalright-monitor#if-something-doesnt-work"
TASK_NAME = "Thermalright Monitor"
FPS_CHOICES = {"Smooth (30 per second)": 30, "Balanced (20 per second)": 20, "Light (10 per second)": 10}

STATES = {
    "streaming": ("#1a7f37", "Showing your screen on the {width} x {height} panel ({fps:.0f} pictures per second)"),
    "test": ("#9a6700", "Showing the test picture"),
    "off": ("#57606a", "Turned off: the panel is blank"),
    "no-panel": ("#cf222e", "Panel not found. Check its USB cable, and close TRCC if it is running."),
    "no-monitor": ("#cf222e", "The virtual monitor is missing. Restart the computer, or run setup again."),
    "error": ("#cf222e", "Problem: {error}"),
    None: ("#cf222e", "The background program is not running."),
}


def start_background() -> None:
    """Start the stream: through its sign-in task if possible, otherwise directly."""
    result = subprocess.run(["schtasks", "/Run", "/TN", TASK_NAME], capture_output=True,
                            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    if result.returncode == 0:
        return
    exe = Path(sys.executable).with_name("trmonitor-background.exe")
    if getattr(sys, "frozen", False) and exe.exists():
        subprocess.Popen([str(exe), "--log", str(LOG_FILE), "stream"])
    else:
        subprocess.Popen([sys.executable, "-m", "thermalright_monitor", "--log", str(LOG_FILE), "stream"],
                         creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))


class SettingsWindow:
    def __init__(self, root: tk.Tk):
        self.root = root
        self.settings = Settings.load()
        root.title("Thermalright Monitor")
        root.resizable(False, False)
        style = ttk.Style(root)
        if "vista" in style.theme_names():
            style.theme_use("vista")

        pad = {"padx": 16, "pady": 6}
        frame = ttk.Frame(root, padding=12)
        frame.grid(sticky="nsew")

        # status
        status_row = ttk.Frame(frame)
        status_row.grid(row=0, column=0, columnspan=2, sticky="we", **pad)
        self.dot = tk.Canvas(status_row, width=14, height=14, highlightthickness=0)
        self.dot.grid(row=0, column=0, padx=(0, 8))
        self.dot_id = self.dot.create_oval(2, 2, 12, 12, fill="#57606a", outline="")
        self.status = ttk.Label(status_row, text="Checking...", wraplength=420)
        self.status.grid(row=0, column=1, sticky="w")
        self.start_button = ttk.Button(status_row, text="Start", command=self.on_start)

        ttk.Separator(frame).grid(row=1, column=0, columnspan=2, sticky="we", pady=6)

        # on / off
        self.enabled = tk.BooleanVar(value=self.settings.enabled)
        ttk.Checkbutton(frame, text="Show my screen on the panel", variable=self.enabled,
                        command=self.save).grid(row=2, column=0, columnspan=2, sticky="w", **pad)

        # brightness
        ttk.Label(frame, text="Brightness").grid(row=3, column=0, sticky="w", **pad)
        bright_row = ttk.Frame(frame)
        bright_row.grid(row=3, column=1, sticky="we", **pad)
        self.brightness = tk.IntVar(value=self.settings.brightness)
        ttk.Scale(bright_row, from_=10, to=100, orient="horizontal", length=240, variable=self.brightness,
                  command=self.on_brightness).grid(row=0, column=0)
        self.bright_label = ttk.Label(bright_row, width=5, text=f"{self.settings.brightness}%")
        self.bright_label.grid(row=0, column=1, padx=(8, 0))

        # orientation
        ttk.Label(frame, text="Picture").grid(row=4, column=0, sticky="w", **pad)
        orient_row = ttk.Frame(frame)
        orient_row.grid(row=4, column=1, sticky="w", **pad)
        self.flip = tk.BooleanVar(value=self.settings.flip)
        ttk.Radiobutton(orient_row, text="Normal", value=False, variable=self.flip,
                        command=self.save).grid(row=0, column=0, padx=(0, 12))
        ttk.Radiobutton(orient_row, text="Upside down", value=True, variable=self.flip,
                        command=self.save).grid(row=0, column=1)

        # frame rate
        ttk.Label(frame, text="Smoothness").grid(row=5, column=0, sticky="w", **pad)
        current = next((k for k, v in FPS_CHOICES.items() if v == self.settings.fps), next(iter(FPS_CHOICES)))
        self.fps = tk.StringVar(value=current)
        ttk.Combobox(frame, textvariable=self.fps, values=list(FPS_CHOICES), state="readonly",
                     width=26).grid(row=5, column=1, sticky="w", **pad)
        self.fps.trace_add("write", lambda *_: self.save())

        ttk.Separator(frame).grid(row=6, column=0, columnspan=2, sticky="we", pady=6)

        # actions
        buttons = ttk.Frame(frame)
        buttons.grid(row=7, column=0, columnspan=2, sticky="we", **pad)
        ttk.Button(buttons, text="Show test picture", command=self.on_test).grid(row=0, column=0, padx=(0, 6))
        ttk.Button(buttons, text="Move the panel...",
                   command=lambda: os.startfile("ms-settings:display")).grid(row=0, column=1, padx=6)
        ttk.Button(buttons, text="Open log", command=self.on_log).grid(row=0, column=2, padx=6)
        ttk.Button(buttons, text="Help", command=lambda: webbrowser.open(HELP_URL)).grid(row=0, column=3, padx=6)

        ttk.Label(frame, text=f"Version {__version__}. Changes apply straight away.",
                  foreground="#57606a").grid(row=8, column=0, columnspan=2, sticky="w", padx=16, pady=(10, 0))

        self.refresh()

    # ---- actions
    def save(self) -> None:
        s = Settings.load()  # keep fields this window does not show
        s.enabled = self.enabled.get()
        s.flip = self.flip.get()
        s.brightness = int(self.brightness.get())
        s.fps = FPS_CHOICES.get(self.fps.get(), 30)
        s.save()

    def on_brightness(self, _value) -> None:
        value = int(float(_value))
        self.bright_label.config(text=f"{value}%")
        # Saving on every pixel of slider movement would rewrite the file constantly; save when it settles.
        if hasattr(self, "_bright_after"):
            self.root.after_cancel(self._bright_after)
        self._bright_after = self.root.after(150, self.save)

    def on_test(self) -> None:
        self.enabled.set(True)
        self.save()
        s = Settings.load()
        s.test_until = time.time() + 10
        s.save()

    def on_start(self) -> None:
        start_background()
        self.status.config(text="Starting...")

    def on_log(self) -> None:
        if LOG_FILE.exists():
            os.startfile(str(LOG_FILE))

    # ---- status
    def refresh(self) -> None:
        status = read_status()
        state = status.get("state") if status else None
        colour, template = STATES.get(state, STATES["error"])
        values = {"width": "?", "height": "?", "fps": 0.0, "error": ""}
        values.update(status or {})
        try:
            text = template.format(**values)
        except (KeyError, ValueError):
            text = template
        self.status.config(text=text)
        self.dot.itemconfig(self.dot_id, fill=colour)
        if state is None:
            self.start_button.grid(row=0, column=2, padx=(12, 0))
        else:
            self.start_button.grid_remove()
        self.root.after(1000, self.refresh)


def main() -> None:
    root = tk.Tk()
    SettingsWindow(root)
    root.mainloop()
