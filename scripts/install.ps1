<#
.SYNOPSIS
  Make a Thermalright LCD panel appear as a normal Windows monitor.

.DESCRIPTION
  Guided installer. Most people start it by double-clicking Install.cmd in the download.

  1. Closes TRCC (Thermalright's own app) and stops it starting with Windows, if the user agrees.
  2. Checks the panel answers, shows a test picture and asks whether it is the right way up.
  3. Installs the signed Virtual Display Driver (VirtualDrivers/Virtual-Display-Driver) bundled in the
     download, after checking its signature, with one virtual monitor at the panel's resolution.
     (From a source checkout it downloads the same release and checks its SHA-256.)
  4. Installs the program to Program Files and starts it at every sign-in.
  5. Adds "Thermalright Monitor" to Settings > Apps so it can be uninstalled like any app.

  Developers can run it from a source checkout; it then uses the program in .venv instead of app\.

.PARAMETER Unattended
  Do not ask questions: close TRCC, keep the panel's own orientation, reconfigure an existing
  Virtual Display Driver.
#>
[CmdletBinding()]
param(
    [string]$Venv,
    [switch]$Unattended
)

$ErrorActionPreference = 'Stop'

$Version = '0.2.0'
$VddVersion = '26.12.3'
$VddUrl = "https://github.com/VirtualDrivers/Virtual-Display-Driver/releases/download/$VddVersion/VirtualDisplayDriver-x64.Driver.Only.zip"
$VddSha256 = '9238068c6288e05445381e7bfb111d71e1a554d44f5f9293d5156d181c83c066'
$VddHardwareId = 'Root\MttVDD'
$VddConfigDir = 'C:\VirtualDisplayDriver'
$TaskName = 'Thermalright Monitor'
$InstallDir = Join-Path $env:ProgramFiles 'Thermalright Monitor'
$DataDir = Join-Path $env:ProgramData 'Thermalright Monitor'
$StateFile = Join-Path $InstallDir 'install-state.json'
$StartMenuShortcut = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Thermalright Monitor.lnk'
$UninstallKey = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ThermalrightMonitor'
$IssuesUrl = 'https://github.com/call-in-code/thermalright-monitor/issues'

# ---------------------------------------------------------------- helpers

function Write-Step([string]$Text) { Write-Host ''; Write-Host "== $Text" -ForegroundColor Cyan }
function Write-Ok([string]$Text) { Write-Host "   OK  $Text" -ForegroundColor Green }
function Write-Note([string]$Text) { Write-Host "   $Text" }

function Stop-WithMessage([string]$Text) {
    Write-Host ''
    Write-Host $Text -ForegroundColor Yellow
    Write-Host ''
    Write-Host "Nothing else was changed. If you need help, open an issue at $IssuesUrl"
    Write-Host 'and paste everything shown in this window.'
    exit 1
}

function Read-YesNo([string]$Question, [bool]$Default = $true) {
    if ($Unattended) { return $Default }
    $hint = if ($Default) { '[Y/n]' } else { '[y/N]' }
    while ($true) {
        $answer = (Read-Host "   $Question $hint").Trim().ToLowerInvariant()
        if ($answer -eq '') { return $Default }
        if ($answer -in 'y', 'yes') { return $true }
        if ($answer -in 'n', 'no') { return $false }
    }
}

function Read-Choice([string]$Question, [string[]]$Options) {
    Write-Host "   $Question"
    for ($i = 0; $i -lt $Options.Count; $i++) { Write-Host "     $($i + 1) = $($Options[$i])" }
    while ($true) {
        $answer = (Read-Host '   Type a number and press Enter').Trim()
        $n = 0
        if ([int]::TryParse($answer, [ref]$n) -and $n -ge 1 -and $n -le $Options.Count) { return $n }
    }
}

function Get-State {
    if (Test-Path $StateFile) { return Get-Content -Raw $StateFile | ConvertFrom-Json }
    return [pscustomobject]@{ installedDriver = $false; disabledStartup = @() }
}

function Save-State($State) {
    New-Item -ItemType Directory -Force $InstallDir | Out-Null
    $State | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 $StateFile
}

function Get-InteractiveUser {
    # The person signed in at the screen, even when an administrator account approved the elevation.
    $user = (Get-CimInstance Win32_ComputerSystem).UserName
    if ($user) { return $user }
    return "$env:USERDOMAIN\$env:USERNAME"
}

# ---------------------------------------------------------------- program location

function Get-ProgramSource {
    $release = Join-Path (Split-Path -Parent $PSScriptRoot) 'app'
    if (Test-Path (Join-Path $release 'trmonitor.exe')) { return @{ Kind = 'release'; Path = $release } }
    if (-not $Venv) { $Venv = Join-Path (Split-Path -Parent $PSScriptRoot) '.venv' }
    if (Test-Path (Join-Path $Venv 'Scripts\trmonitor.exe')) { return @{ Kind = 'venv'; Path = (Resolve-Path "$Venv\Scripts").Path } }
    Stop-WithMessage ("The program files are missing. Make sure you extracted the whole zip file (right-click it, " +
        "then 'Extract All...') and run Install.cmd from the extracted folder.")
}

function Invoke-Trmonitor([string]$Exe, [string[]]$Arguments) {
    # Windows PowerShell turns a program's error output into exceptions when 'Stop' is in effect.
    $ErrorActionPreference = 'Continue'
    $output = & $Exe @Arguments 2>&1 | ForEach-Object { "$_" } | Out-String
    return @{ Ok = ($LASTEXITCODE -eq 0); Text = $output.Trim() }
}

# ---------------------------------------------------------------- steps

function Stop-OurStream {
    if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
        Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    }
    Get-Process trmonitor, trmonitor-background -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
}

function Disable-Trcc($State) {
    Write-Step 'Checking for Thermalright Control Center (TRCC)'
    $procs = Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $_.ProcessName -in 'TRCC', 'USBLCD', 'USBLCDNEW' -or ($_.Path -and $_.Path -match '\\TRCC')
    }

    $startup = @()
    foreach ($key in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
                     'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run',
                     'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run') {
        $props = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
        if (-not $props) { continue }
        foreach ($p in $props.PSObject.Properties) {
            if ($p.Name -notlike 'PS*' -and "$($p.Value)" -match 'TRCC') {
                $startup += [pscustomobject]@{ kind = 'run'; key = $key; name = $p.Name; value = "$($p.Value)" }
            }
        }
    }
    $folders = @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup'))
    foreach ($folder in $folders) {
        Get-ChildItem -Path $folder -Filter '*.lnk' -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match 'TRCC|Thermalright' } |
            ForEach-Object { $startup += [pscustomobject]@{ kind = 'shortcut'; path = $_.FullName } }
    }
    Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
        $_.State -ne 'Disabled' -and $_.TaskName -ne $TaskName -and ($_.Actions | Where-Object { "$($_.Execute)" -match 'TRCC' })
    } | ForEach-Object { $startup += [pscustomobject]@{ kind = 'task'; path = $_.TaskPath; name = $_.TaskName } }

    if (-not $procs -and -not $startup) { Write-Ok 'TRCC is not running.'; return }

    Write-Note 'TRCC (Thermalright''s own app) uses the panel too, and only one program can use it at a time.'
    if (-not (Read-YesNo 'Close TRCC now and stop it from starting with Windows? (Uninstalling this restores it.)')) {
        Stop-WithMessage 'Please close TRCC yourself (also from the system tray, next to the clock), then run Install.cmd again.'
    }
    $procs | Stop-Process -Force -ErrorAction SilentlyContinue
    $backup = Join-Path $InstallDir 'disabled-startup'
    $done = @($State.disabledStartup)
    foreach ($item in $startup) {
        switch ($item.kind) {
            'run' { Remove-ItemProperty -Path $item.key -Name $item.name }
            'shortcut' {
                New-Item -ItemType Directory -Force $backup | Out-Null
                $dest = Join-Path $backup (Split-Path -Leaf $item.path)
                Move-Item -Force $item.path $dest
                $item | Add-Member -NotePropertyName backup -NotePropertyValue $dest
            }
            'task' { Disable-ScheduledTask -TaskPath $item.path -TaskName $item.name | Out-Null }
        }
        $done += $item
    }
    $State.disabledStartup = $done
    Save-State $State
    Write-Ok 'TRCC closed and will not start with Windows.'
}

function Wait-ForPanel([string]$Exe) {
    Write-Step 'Looking for the panel'
    while ($true) {
        $r = Invoke-Trmonitor $Exe @('info')
        if ($r.Ok -and $r.Text -match 'resolution:\s+(\d+)x(\d+)') {
            $size = @([int]$Matches[1], [int]$Matches[2])
            $autoRotate = $r.Text -match 'rotate 180:\s+True'
            Write-Ok "Found a $($size[0]) x $($size[1]) panel."
            return @{ Width = $size[0]; Height = $size[1]; AutoRotate180 = $autoRotate; Info = $r.Text }
        }
        if ($r.Text -match 'unknown panel model') {
            Stop-WithMessage ("Your panel answered, but it is a model this version does not know yet:`n$($r.Text)`n" +
                'Please open an issue with this message so support can be added.')
        }
        Write-Host ''
        Write-Host '   The panel did not answer.' -ForegroundColor Yellow
        Write-Note '- Check its USB cable is plugged into the computer (a motherboard USB header or port).'
        Write-Note '- Make sure TRCC is closed, including its icon next to the clock.'
        Write-Note "  Details: $($r.Text)"
        if ($Unattended) { Stop-WithMessage 'The panel was not found.' }
        $again = Read-Host '   Press Enter to try again, or type Q and press Enter to stop'
        if ($again.Trim().ToLowerInvariant() -eq 'q') { Stop-WithMessage 'Stopped. Run Install.cmd again when the panel is connected.' }
    }
}

function Get-Settings {
    # Shared with the settings window (src/thermalright_monitor/config.py).
    $file = Join-Path $DataDir 'config.json'
    if (Test-Path $file) {
        try { return Get-Content -Raw $file | ConvertFrom-Json } catch { }
    }
    return [pscustomobject]@{}
}

function Save-Settings([bool]$Flip) {
    $settings = Get-Settings
    $settings | Add-Member -Force -NotePropertyName flip -NotePropertyValue $Flip
    $settings | Add-Member -Force -NotePropertyName enabled -NotePropertyValue $true
    New-Item -ItemType Directory -Force $DataDir | Out-Null
    [IO.File]::WriteAllText((Join-Path $DataDir 'config.json'), ($settings | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
}

function Select-Flip([string]$Exe, $Panel) {
    # Returns whether to turn the picture upside down relative to the panel's own orientation.
    Write-Step 'Checking the picture'
    $flip = [bool](Get-Settings).flip
    if ($Unattended) { return $flip }
    while ($true) {
        $rotate = if ($Panel.AutoRotate180 -ne $flip) { '180' } else { '0' }
        $r = Invoke-Trmonitor $Exe @('--rotate', $rotate, 'test')
        if (-not $r.Ok) { Stop-WithMessage "Could not show the test picture:`n$($r.Text)" }
        Write-Note 'Look at the panel now. It should show coloured stripes with an orange border,'
        Write-Note "'TOP LEFT' in the top-left corner and '$($Panel.Width) x $($Panel.Height)' in the middle."
        $choice = Read-Choice 'What do you see?' @(
            'Yes, it looks right',
            'It is upside down',
            'Nothing changed on the panel',
            'Something else is wrong (cut off, stretched, garbled)')
        switch ($choice) {
            1 { Write-Ok 'Picture confirmed.'; return $flip }
            2 {
                $flip = -not $flip
                Write-Note 'Turning the picture around. Look again:'
            }
            3 { Stop-WithMessage ("The panel accepted the picture but did not show it. Unplug the panel's USB cable, " +
                    "plug it back in, wait 10 seconds and run Install.cmd again.`nPanel details:`n$($Panel.Info)") }
            4 { Stop-WithMessage ("Please open an issue describing what you see (a phone photo helps), with these details:`n" +
                    $Panel.Info) }
        }
    }
}

function Copy-Program($Source) {
    Write-Step 'Installing the program'
    New-Item -ItemType Directory -Force $InstallDir, "$InstallDir\scripts", $DataDir | Out-Null
    # Let the signed-in user write the log.
    icacls $DataDir /grant '*S-1-5-32-545:(OI)(CI)M' /T /Q | Out-Null
    $here = Split-Path -Parent $PSScriptRoot
    Copy-Item -Force (Join-Path $PSScriptRoot 'uninstall.ps1') "$InstallDir\scripts"
    $uninstallCmd = Join-Path $here 'Uninstall.cmd'
    if (-not (Test-Path $uninstallCmd)) { $uninstallCmd = Join-Path $here 'packaging\Uninstall.cmd' }
    Copy-Item -Force $uninstallCmd $InstallDir
    if ($Source.Kind -eq 'release') {
        $target = Join-Path $InstallDir 'app'
        if (Test-Path $target) { Remove-Item -Recurse -Force $target }
        Copy-Item -Recurse $Source.Path $target
        Write-Ok "Program installed to $InstallDir"
        return $target
    }
    Write-Ok "Using the program from $($Source.Path) (developer install)"
    return $Source.Path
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
    $root.cursor.HardwareCursor = 'false'  # draw the pointer into the captured picture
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

function Get-DriverArchitecture {
    # Ask the processor, not this PowerShell process, which may be running under emulation.
    switch ((Get-CimInstance Win32_Processor | Select-Object -First 1).Architecture) {
        9 { return 'x64' }
        12 {
            if ([Environment]::OSVersion.Version.Build -lt 22000) { Stop-WithMessage 'Windows on ARM needs Windows 11 for this program.' }
            return 'arm64'
        }
        default { Stop-WithMessage 'This needs a 64-bit Intel/AMD or ARM processor.' }
    }
}

function Install-VirtualMonitor($Panel, $State) {
    Write-Step 'Adding the virtual monitor'
    $existing = Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.HardwareID -contains $VddHardwareId }
    if ($existing -and -not $State.installedDriver) {
        Write-Note 'Virtual Display Driver is already installed on this computer, maybe by another program.'
        Write-Note 'Continuing changes its settings to a single monitor the size of the panel (a backup is kept).'
        if (-not (Read-YesNo 'Continue?')) {
            Stop-WithMessage ("Add a $($Panel.Width) x $($Panel.Height) resolution to $VddConfigDir\vdd_settings.xml " +
                'yourself, then run Install.cmd again and answer Y.')
        }
    }

    $arch = Get-DriverArchitecture
    $bundled = Join-Path (Split-Path -Parent $PSScriptRoot) "driver\$arch"
    if (Test-Path (Join-Path $bundled 'MttVDD.inf')) {
        $dir = $bundled
    }
    else {
        # Source checkout: fetch the same release the download bundles.
        if ($arch -ne 'x64') { Stop-WithMessage 'From a source checkout only x64 is supported; use the release download.' }
        New-Item -ItemType Directory -Force $DataDir | Out-Null
        $zip = Join-Path $DataDir "vdd-$VddVersion.zip"
        Write-Note "Downloading Virtual Display Driver $VddVersion from GitHub..."
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $ProgressPreference = 'SilentlyContinue'
            Invoke-WebRequest -Uri $VddUrl -OutFile $zip -UseBasicParsing
        }
        catch { Stop-WithMessage "Could not download the display driver. Check the internet connection and try again.`n$_" }
        $hash = (Get-FileHash -Algorithm SHA256 $zip).Hash.ToLowerInvariant()
        if ($hash -ne $VddSha256) { Remove-Item $zip; Stop-WithMessage "The downloaded driver is not the expected file (SHA-256 $hash)." }
        $dir = Join-Path $DataDir "vdd-$VddVersion"
        if (Test-Path $dir) { Remove-Item -Recurse -Force $dir }
        Expand-Archive -Path $zip -DestinationPath $dir
    }
    $inf = Get-ChildItem -Recurse -Path $dir -Filter 'MttVDD.inf' | Select-Object -First 1
    $sig = Get-AuthenticodeSignature (Join-Path $inf.DirectoryName 'MttVDD.dll')
    if ($sig.Status -ne 'Valid') { Stop-WithMessage "The display driver's digital signature is not valid ($($sig.Status))." }
    Write-Ok "Display driver ($arch) verified."

    $settings = Join-Path $VddConfigDir 'vdd_settings.xml'
    if ((Test-Path $settings) -and -not (Test-Path "$settings.before-thermalright-monitor")) {
        Copy-Item $settings "$settings.before-thermalright-monitor"
    }
    Write-VddSettings (Join-Path $inf.DirectoryName 'vdd_settings.xml') $Panel.Width $Panel.Height

    if (-not $existing) {
        New-RootDevice $inf.FullName $VddHardwareId
        $State.installedDriver = $true
        Save-State $State
    }
    $out = pnputil /add-driver $inf.FullName /install | Out-String
    if ($LASTEXITCODE -notin 0, 259, 3010) { Stop-WithMessage "Windows could not install the display driver:`n$out" }
    if ($existing) { $existing | ForEach-Object { pnputil /restart-device $_.InstanceId | Out-Null } }

    # Ask a fresh process each time: .NET caches the screen list inside a running process.
    $probe = "Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.Screen]::AllScreens | ForEach-Object { '{0}x{1}' -f `$_.Bounds.Width, `$_.Bounds.Height }"
    $want = "$($Panel.Width)x$($Panel.Height)"
    $deadline = (Get-Date).AddSeconds(60)
    while ((Get-Date) -lt $deadline) {
        if ((powershell -NoProfile -Command $probe) -contains $want) {
            Write-Ok "Windows now has a $($Panel.Width) x $($Panel.Height) monitor."
            return
        }
        Start-Sleep -Seconds 2
    }
    Write-Note 'The new monitor has not appeared yet. If the panel stays dark after this, restart the computer.'
}

function Register-Stream([string]$ProgramDir) {
    Write-Step 'Starting the panel at every sign-in'
    $exe = Join-Path $ProgramDir 'trmonitor-background.exe'
    $log = Join-Path $DataDir 'trmonitor.log'
    $user = Get-InteractiveUser
    $action = New-ScheduledTaskAction -Execute $exe -Argument "--log `"$log`" stream" -WorkingDirectory $ProgramDir
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) `
        -MultipleInstances IgnoreNew
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal `
        -Description 'Shows the Thermalright Monitor virtual monitor on the Thermalright LCD panel.' -Force | Out-Null
    Start-ScheduledTask -TaskName $TaskName

    for ($i = 0; $i -lt 20; $i++) {
        Start-Sleep -Seconds 1
        if ((Test-Path $log) -and (Get-Content $log -Tail 5 | Select-String 'capturing')) {
            Write-Ok "Running for $user."
            return
        }
    }
    Write-Note "It was started but has not reported in yet. If the panel stays dark, restart the computer; the log is $log"
}

function New-StartMenuShortcut([string]$ProgramDir) {
    $exe = Join-Path $ProgramDir 'trmonitor-background.exe'
    $shell = New-Object -ComObject WScript.Shell
    $link = $shell.CreateShortcut($StartMenuShortcut)
    $link.TargetPath = $exe
    $link.Arguments = 'settings'
    $link.WorkingDirectory = $ProgramDir
    $link.Description = 'Settings for the Thermalright LCD panel'
    $link.IconLocation = "$env:SystemRoot\System32\imageres.dll,-27"  # the Windows display icon
    $link.Save()
    Write-Ok "Added 'Thermalright Monitor' to the Start menu for the settings."
}

function Register-App {
    New-Item -Path $UninstallKey -Force | Out-Null
    $values = @{
        DisplayName     = 'Thermalright Monitor'
        DisplayVersion  = $Version
        Publisher       = 'thermalright-monitor contributors'
        InstallLocation = $InstallDir
        UninstallString = "`"$InstallDir\Uninstall.cmd`""
        URLInfoAbout    = 'https://github.com/call-in-code/thermalright-monitor'
    }
    foreach ($k in $values.Keys) { Set-ItemProperty -Path $UninstallKey -Name $k -Value $values[$k] }
    Set-ItemProperty -Path $UninstallKey -Name NoModify -Value 1 -Type DWord
    Set-ItemProperty -Path $UninstallKey -Name NoRepair -Value 1 -Type DWord
}

# ---------------------------------------------------------------- main

try {
    Write-Host "Thermalright Monitor $Version setup" -ForegroundColor White
    Write-Host 'This makes your Thermalright LCD panel work as a normal monitor.'

    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Stop-WithMessage 'Please start setup by double-clicking Install.cmd and answer Yes when Windows asks for permission.'
    }
    if (-not [Environment]::Is64BitOperatingSystem) { Stop-WithMessage 'This needs 64-bit Windows 10 or 11.' }

    $source = Get-ProgramSource
    $exe = Join-Path $source.Path 'trmonitor.exe'
    $state = Get-State

    Stop-OurStream
    Disable-Trcc $state
    $panel = Wait-ForPanel $exe
    $flip = Select-Flip $exe $panel

    $programDir = Copy-Program $source
    Save-Settings $flip
    Install-VirtualMonitor $panel $state
    Register-Stream $programDir
    New-StartMenuShortcut $programDir
    Register-App
    Save-State $state

    Write-Host ''
    Write-Host 'All done! The panel now works as a monitor.' -ForegroundColor Green
    Write-Host ''
    Write-Host 'Next: in Display settings (Settings > System > Display), drag the small monitor that is'
    Write-Host "$($panel.Width) x $($panel.Height) to where the panel sits on your desk, then click Apply."
    Write-Host 'You can drag windows, videos or widgets onto it like any other screen.'
    Write-Host ''
    Write-Host 'To change brightness, turn the picture around or switch the panel off, open'
    Write-Host '"Thermalright Monitor" from the Start menu.'
    Write-Host ''
    Write-Host 'You can delete the downloaded folder. To remove everything later, go to'
    Write-Host 'Settings > Apps > Installed apps > Thermalright Monitor > Uninstall.'
    if (-not $Unattended) { Start-Process 'ms-settings:display' }
}
catch {
    Write-Host ''
    Write-Host 'Setup stopped because of an unexpected error:' -ForegroundColor Red
    Write-Host $_ -ForegroundColor Red
    Write-Host $_.ScriptStackTrace
    Write-Host ''
    Write-Host "Please open an issue at $IssuesUrl and paste everything shown in this window."
    exit 1
}
