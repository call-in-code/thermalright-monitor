# PyInstaller spec: one folder with two launchers sharing the same files.
#   trmonitor.exe             console, for the installer and for running commands by hand
#   trmonitor-background.exe  no window, run by the logon task
# Build with packaging/build.ps1.
from PyInstaller.utils.hooks import collect_all, collect_submodules

datas, binaries, hiddenimports = collect_all("libusb_package")
hiddenimports += collect_submodules("dxcam")

a = Analysis(
    ["entry.py"],
    datas=datas,
    binaries=binaries,
    hiddenimports=hiddenimports,
    excludes=["tkinter", "cv2"],
)
pyz = PYZ(a.pure)

common = dict(exclude_binaries=True, upx=False, version="version_info.txt", icon=None)
console = EXE(pyz, a.scripts, [], name="trmonitor", console=True, **common)
background = EXE(pyz, a.scripts, [], name="trmonitor-background", console=False, **common)

coll = COLLECT(console, background, a.binaries, a.datas, name="app", upx=False)
