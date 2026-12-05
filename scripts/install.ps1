<#
.SYNOPSIS
  Make a Thermalright LCD panel appear as a normal Windows monitor.

.DESCRIPTION
  1. Asks the panel for its resolution (trmonitor info).
  2. Downloads the signed Virtual Display Driver (VirtualDrivers/Virtual-Display-Driver), checks its SHA-256,
     configures one virtual monitor at the panel's resolution and installs it.
  3. Registers a logon task that streams that monitor to the panel.

  Run from an elevated PowerShell in the repository folder, after creating .venv and installing the package
  (see README.md).
#>
[CmdletBinding()]
param(
    [string]$Venv,
    [switch]$SkipDriver,
    [switch]$SkipTask,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is empty inside param() defaults on Windows PowerShell 5.1.
if (-not $Venv) { $Venv = Join-Path (Split-Path -Parent $PSScriptRoot) '.venv' }
$Venv = (Resolve-Path $Venv).Path

$VddVersion = '26.12.3'
$VddUrl = "https://github.com/VirtualDrivers/Virtual-Display-Driver/releases/download/$VddVersion/VirtualDisplayDriver-x64.Driver.Only.zip"
$VddSha256 = '9238068c6288e05445381e7bfb111d71e1a554d44f5f9293d5156d181c83c066'
$VddHardwareId = 'Root\MttVDD'
$VddConfigDir = 'C:\VirtualDisplayDriver'
$TaskName = 'Thermalright Monitor'
$DataDir = Join-Path $env:ProgramData 'thermalright-monitor'

function Assert-Admin {
    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Run this script from an elevated PowerShell (Run as administrator).'
    }
}

function Get-PanelSize {
    $python = Join-Path $Venv 'Scripts\python.exe'
    if (-not (Test-Path $python)) { throw "No Python found at $python. Create the venv first (see README.md)." }
    $out = & $python -m thermalright_monitor info 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { throw "Could not read the panel:`n$out" }
    if ($out -notmatch 'resolution:\s+(\d+)x(\d+)') { throw "Unexpected output from trmonitor info:`n$out" }
    Write-Host $out
    return [int]$Matches[1], [int]$Matches[2]
}

function Write-VddSettings([string]$Template, [int]$Width, [int]$Height) {
    [xml]$xml = Get-Content -Raw -Encoding UTF8 $Template
    $root = $xml.vdd_settings
    $root.monitors.count = '1'

    $global = $root.global
    $global.SelectNodes('g_refresh_rate') | ForEach-Object { [void]$global.RemoveChild($_) }
    $rate = $xml.CreateElement('g_refresh_rate'); $rate.InnerText = '60'; [void]$global.AppendChild($rate)

    $resolutions = $root.resolutions
    $resolutions.SelectNodes('resolution') | ForEach-Object { [void]$resolutions.RemoveChild($_) }
    $res = $xml.CreateElement('resolution')
    foreach ($pair in @(@('width', $Width), @('height', $Height), @('refresh_rate', 60))) {
        $node = $xml.CreateElement($pair[0]); $node.InnerText = [string]$pair[1]; [void]$res.AppendChild($node)
    }
    [void]$resolutions.AppendChild($res)

    # Software cursor, so the pointer is part of the captured image.
    $root.cursor.HardwareCursor = 'false'

    New-Item -ItemType Directory -Force $VddConfigDir | Out-Null
    $xml.Save((Join-Path $VddConfigDir 'vdd_settings.xml'))
}

function New-RootDevice([string]$Inf, [string]$HardwareId) {
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
public static class TrmRootDevice {
    [StructLayout(LayoutKind.Sequential)]
    struct SP_DEVINFO_DATA { public int cbSize; public Guid ClassGuid; public int DevInst; public IntPtr Reserved; }
    [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool SetupDiGetINFClass(string inf, out Guid cls, StringBuilder name, int size, IntPtr req);
    [DllImport("setupapi.dll", SetLastError = true)]
    static extern IntPtr SetupDiCreateDeviceInfoList(ref Guid cls, IntPtr hwnd);
    [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool SetupDiCreateDeviceInfo(IntPtr set, string name, ref Guid cls, string desc, IntPtr hwnd, int flags, ref SP_DEVINFO_DATA d);
    [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool SetupDiSetDeviceRegistryProperty(IntPtr set, ref SP_DEVINFO_DATA d, int prop, byte[] buf, int size);
    [DllImport("setupapi.dll", SetLastError = true)]
    static extern bool SetupDiCallClassInstaller(int fn, IntPtr set, ref SP_DEVINFO_DATA d);
    [DllImport("setupapi.dll", SetLastError = true)]
    static extern bool SetupDiDestroyDeviceInfoList(IntPtr set);

    public static void Create(string inf, string hwid) {
        Guid cls; var name = new StringBuilder(64);
        if (!SetupDiGetINFClass(inf, out cls, name, 64, IntPtr.Zero)) throw new Win32Exception();
        IntPtr set = SetupDiCreateDeviceInfoList(ref cls, IntPtr.Zero);
        try {
            var d = new SP_DEVINFO_DATA(); d.cbSize = Marshal.SizeOf(d);
            if (!SetupDiCreateDeviceInfo(set, name.ToString(), ref cls, null, IntPtr.Zero, 1, ref d)) throw new Win32Exception();
            byte[] ids = Encoding.Unicode.GetBytes(hwid + "\0\0");
            if (!SetupDiSetDeviceRegistryProperty(set, ref d, 1, ids, ids.Length)) throw new Win32Exception();
            if (!SetupDiCallClassInstaller(0x19, set, ref d)) throw new Win32Exception();
        } finally { SetupDiDestroyDeviceInfoList(set); }
    }
}
'@
    [TrmRootDevice]::Create($Inf, $HardwareId)
}

function Install-Driver([int]$Width, [int]$Height) {
    $existing = Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.HardwareID -contains $VddHardwareId }
    if ($existing -and -not $Force) {
        throw "A Virtual Display Driver device is already installed. If you use it for something else, add a " +
              "${Width}x${Height} resolution to $VddConfigDir\vdd_settings.xml yourself and rerun with -SkipDriver; " +
              "otherwise rerun with -Force to reconfigure it for the panel."
    }

    New-Item -ItemType Directory -Force $DataDir | Out-Null
    $zip = Join-Path $DataDir "vdd-$VddVersion.zip"
    Write-Host "Downloading Virtual Display Driver $VddVersion..."
    Invoke-WebRequest -Uri $VddUrl -OutFile $zip -UseBasicParsing
    $hash = (Get-FileHash -Algorithm SHA256 $zip).Hash.ToLowerInvariant()
    if ($hash -ne $VddSha256) { Remove-Item $zip; throw "Driver download has SHA-256 $hash, expected $VddSha256." }

    $dir = Join-Path $DataDir "vdd-$VddVersion"
    if (Test-Path $dir) { Remove-Item -Recurse -Force $dir }
    Expand-Archive -Path $zip -DestinationPath $dir
    $inf = Get-ChildItem -Recurse -Path $dir -Filter 'MttVDD.inf' | Select-Object -First 1
    if (-not $inf) { throw 'MttVDD.inf not found in the driver archive.' }
    $sig = Get-AuthenticodeSignature (Join-Path $inf.DirectoryName 'MttVDD.dll')
    if ($sig.Status -ne 'Valid') { throw "Driver signature is $($sig.Status)." }

    $settings = Join-Path $VddConfigDir 'vdd_settings.xml'
    if (Test-Path $settings) { Copy-Item $settings "$settings.bak" -Force; Write-Host "Backed up existing settings to $settings.bak" }
    Write-VddSettings (Join-Path $inf.DirectoryName 'vdd_settings.xml') $Width $Height

    if (-not $existing) {
        New-RootDevice $inf.FullName $VddHardwareId
        Write-Host 'Created the virtual display device.'
    }
    pnputil /add-driver $inf.FullName /install | Out-Host
    if ($existing) { $existing | ForEach-Object { pnputil /restart-device $_.InstanceId | Out-Host } }
}

function Install-Task {
    $exe = Join-Path $Venv 'Scripts\trmonitor-background.exe'
    if (-not (Test-Path $exe)) { throw "$exe not found; install the package into the venv first." }
    $log = Join-Path $env:LOCALAPPDATA 'thermalright-monitor\trmonitor.log'
    New-Item -ItemType Directory -Force (Split-Path $log) | Out-Null

    $action = New-ScheduledTaskAction -Execute $exe -Argument "--log `"$log`" stream"
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) `
        -MultipleInstances IgnoreNew
    $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings `
        -Principal $principal -Description 'Streams the virtual monitor to the Thermalright LCD panel.' -Force | Out-Null
    Start-ScheduledTask -TaskName $TaskName
    Write-Host "Registered and started task '$TaskName'. Log: $log"
}

Assert-Admin
$width, $height = Get-PanelSize
if (-not $SkipDriver) { Install-Driver $width $height }
if (-not $SkipTask) { Install-Task }
Write-Host "`nDone. The panel is now a ${width}x${height} monitor; arrange it in Settings > System > Display."
