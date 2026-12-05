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

## Install (Windows 10/11, x64)

You need [Python 3.10 or newer](https://www.python.org/downloads/) and the panel plugged in.
**Close TRCC first** (and stop it from starting with Windows); only one program can use the panel at a time.

```powershell
git clone https://github.com/call-in-code/thermalright-monitor
cd thermalright-monitor
py -m venv .venv
.venv\Scripts\pip install .
.venv\Scripts\trmonitor test      # the panel should show colour bars and "TOP LEFT" in the top-left corner
```

If the test card looks right, open PowerShell **as administrator** in the same folder and run:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\install.ps1
```

The installer:

- asks the panel for its resolution,
- downloads Virtual Display Driver 26.12.3 from its GitHub release and checks its SHA-256 and signature,
- adds one virtual monitor at the panel's resolution (settings in `C:\VirtualDisplayDriver\vdd_settings.xml`),
- registers a **Thermalright Monitor** task that starts the stream when you sign in.

Then arrange the new monitor next to your others in **Settings › System › Display**.

If you already use Virtual Display Driver for something else, the installer stops rather than change your
setup. Add the panel's resolution to your settings yourself and run it with `-SkipDriver`.

## Commands

```
trmonitor info            what the panel reports (id, resolution, orientation)
trmonitor test            show a test card
trmonitor send IMAGE      show one image
trmonitor stream          mirror the matching monitor onto the panel (what the logon task runs)
trmonitor bench           measure how many frames per second the panel accepts
```

`stream` takes `--fps` (default 30) and `--quality` (JPEG quality, default 85). The logon task logs to
`%LOCALAPPDATA%\thermalright-monitor\trmonitor.log`.

## Uninstall

From an elevated PowerShell in the repository folder:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\uninstall.ps1
```

This removes the task, the virtual monitor and the driver. Use `-KeepDriver` to keep the virtual monitor.

## Troubleshooting

- **`no display with USB id 0416:5408 found`**: the panel isn't plugged in, has a different USB id, or
  another program (usually TRCC) has it open.
- **The picture is upside down or mirrored**: run `trmonitor info` and open an issue with the output.
- **Nothing shows after sign-in**: check the log, and that the virtual monitor in Display settings has
  the same resolution as `trmonitor info` reports.

## How it was worked out

The protocol was reverse engineered for interoperability with
[REA](https://github.com/morluto/rea) and ILSpy by studying how TRCC talks to the panel, then checked
step by step against a real panel. The details are in [docs/PROTOCOL.md](docs/PROTOCOL.md). No
Thermalright code or files are included in this repository.

## License

MIT. See [LICENSE](LICENSE).
