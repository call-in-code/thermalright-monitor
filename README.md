# thermalright-monitor

Use a Thermalright LCD panel, such as the **Trofeo Vision 11.3**, as a normal Windows monitor.
Drag windows onto it, play video on it, put a dashboard on it, like any other screen.

Out of the box these panels only show what Thermalright's TRCC app sends them (sensor themes,
pictures, short videos). Windows doesn't see them as a display because they don't get a video
signal; they receive JPEG frames over USB. This project:

1. creates a virtual monitor in Windows at the panel's exact resolution, using the signed
   open-source [Virtual Display Driver](https://github.com/VirtualDrivers/Virtual-Display-Driver), and
2. streams that monitor to the panel over USB at about 30 fps.

Nothing on the panel is modified: no firmware is changed, and unplugging it or reinstalling TRCC puts
everything back the way it was.

> Not affiliated with or endorsed by Thermalright. Use at your own risk.

## Supported panels

| Panel | USB id | Resolution | Status |
|---|---|---|---|
| Trofeo Vision 11.3 | `0416:5408` | 1920 × 440 | Works |
| Other panels with USB id `0416:5408` | `0416:5408` | 1920 × 462, 1280 × 480 | Should work, untested |

To find your panel's USB id, open Device Manager, find `USBDISPLAY`, then Properties › Details ›
Hardware Ids. Other Thermalright USB panels use related protocols; see
[docs/PROTOCOL.md](docs/PROTOCOL.md) if you'd like to help add one.

## Install

**No technical knowledge needed.** You need Windows 10 or 11 (64-bit) and the panel's USB cable plugged in.
The download includes everything else (the program, its runtime and the display driver), so setup
works offline and nothing else needs installing.

1. Go to the [**latest release**](https://github.com/call-in-code/thermalright-monitor/releases/latest) and
   download the `ThermalrightMonitor-….zip` file under **Assets**.
2. Right-click the downloaded file, choose **Extract All…**, then **Extract**.
3. In the extracted folder, double-click **Install.cmd**.
   - If Windows shows "Windows protected your PC", click **More info**, then **Run anyway**.
   - When Windows asks to allow changes, click **Yes**.
4. Follow the steps in the window. It closes TRCC if it's running (only one program can use the panel),
   shows a test picture and asks whether it looks right, then sets everything up.
5. When it says **All done!**, drag the new thin monitor to the right place in
   **Settings › System › Display** and click **Apply**.

The panel then works by itself every time you sign in. Open **Thermalright Monitor** from the Start menu
to see its status, switch it off and on, change the brightness, turn the picture upside down, choose
how smooth it is, or show the test picture. The download includes a **READ ME FIRST.txt**
with the same steps and help for common problems.

### Uninstall

**Settings › Apps › Installed apps › Thermalright Monitor › Uninstall**. This removes the program and the
virtual monitor, and lets TRCC start with Windows again if setup had turned that off.

### If something doesn't work

- **"The panel did not answer"**: check the USB cable and close TRCC, including its icon next to the clock.
- **The panel stays dark after setup**: open **Thermalright Monitor** from the Start menu, which says what's wrong;
  otherwise restart the computer; if it's still dark, run Install.cmd again.
- **The picture is upside down**: open **Thermalright Monitor** from the Start menu and choose **Upside down**.
- **Anything else**: [open an issue](https://github.com/call-in-code/thermalright-monitor/issues) with
  everything shown in the setup window. The log is `C:\ProgramData\Thermalright Monitor\trmonitor.log`.

## What setup changes

- Installs the program to `C:\Program Files\Thermalright Monitor`.
- Installs the signed [Virtual Display Driver](https://github.com/VirtualDrivers/Virtual-Display-Driver)
  26.12.3 (included in the download, unmodified, x64 and ARM64), checks its signature, and adds one virtual monitor at the
  panel's resolution (settings in `C:\VirtualDisplayDriver\vdd_settings.xml`). If Virtual Display Driver
  is already installed, it asks first and keeps a backup of your settings.
- Registers a **Thermalright Monitor** task that starts streaming when you sign in, and adds a
  **Thermalright Monitor** Start menu shortcut for the settings. Settings are kept in
  `C:\ProgramData\Thermalright Monitor\config.json`.
- With your permission, closes TRCC and turns off its start-up entries (restored on uninstall).
- Adds Thermalright Monitor to Settings › Apps.

## For developers

Run from source with Python 3.10+:

```powershell
git clone https://github.com/call-in-code/thermalright-monitor
cd thermalright-monitor
py -m venv .venv
.venv\Scripts\pip install -e ".[test]"
.venv\Scripts\pytest
.venv\Scripts\trmonitor test
```

`scripts\install.ps1` run from an elevated PowerShell in a checkout uses the program in `.venv` instead of
copying it to Program Files. `-Unattended` skips the questions.

```
trmonitor info            what the panel reports (id, resolution, orientation)
trmonitor test            show a test card
trmonitor send IMAGE      show one image
trmonitor stream          mirror the matching monitor onto the panel (what the sign-in task runs)
trmonitor settings        open the settings window
trmonitor bench           measure how many frames per second the panel accepts
```

`--rotate auto|0|180` overrides the orientation for any command. `stream` follows the settings file
(on/off, brightness, upside down, frames per second, JPEG quality) and reloads it within a second of a change.

To build the download, run `packaging\build.ps1`; it writes `dist\ThermalrightMonitor-<version>.zip`.
Pushing a tag `v<version>` makes GitHub Actions build it and publish a release.

## How it was worked out

The protocol was reverse engineered for interoperability with
[REA](https://github.com/morluto/rea) and ILSpy by studying how TRCC talks to the panel, then checked
step by step against a real panel. The details are in [docs/PROTOCOL.md](docs/PROTOCOL.md). No
Thermalright code or files are included in this repository.

## License

MIT. See [LICENSE](LICENSE).
