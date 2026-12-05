<#
.SYNOPSIS
  Remove Thermalright Monitor and put things back as they were.

.DESCRIPTION
  Started from Settings > Apps, or by double-clicking Uninstall.cmd. Removes the sign-in task, the
  program, and the virtual monitor (only if this setup added it), and lets TRCC start with Windows
  again if setup had turned that off.
#>
[CmdletBinding()]
param([switch]$Unattended, [switch]$KeepDriver)

$ErrorActionPreference = 'Stop'
$TaskName = 'Thermalright Monitor'
$InstallDir = Join-Path $env:ProgramFiles 'Thermalright Monitor'
$DataDir = Join-Path $env:ProgramData 'Thermalright Monitor'
$StateFile = Join-Path $InstallDir 'install-state.json'
$VddConfigDir = 'C:\VirtualDisplayDriver'
$StartMenuShortcut = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Thermalright Monitor.lnk'
$UninstallKey = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ThermalrightMonitor'

function Write-Ok([string]$Text) { Write-Host "   OK  $Text" -ForegroundColor Green }

try {
    Write-Host 'Thermalright Monitor - uninstall' -ForegroundColor White
    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Host 'Please start this by double-clicking Uninstall.cmd and answer Yes when Windows asks for permission.' -ForegroundColor Yellow
        exit 1
    }
    if (-not $Unattended) {
        $answer = (Read-Host 'Remove Thermalright Monitor and the virtual monitor? [Y/n]').Trim().ToLowerInvariant()
        if ($answer -in 'n', 'no') { Write-Host 'Nothing was changed.'; exit 0 }
    }

    $state = $null
    if (Test-Path $StateFile) { $state = Get-Content -Raw $StateFile | ConvertFrom-Json }

    if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
        Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    }
    Get-Process trmonitor, trmonitor-background -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Write-Ok 'Stopped showing the screen on the panel.'

    $installedDriver = (-not $state) -or $state.installedDriver
    if (-not $KeepDriver -and $installedDriver) {
        Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.HardwareID -contains 'Root\MttVDD' } |
            ForEach-Object { pnputil /remove-device $_.InstanceId | Out-Null }
        $drivers = pnputil /enum-drivers | Out-String
        foreach ($block in ($drivers -split '(\r?\n){2,}')) {
            if ($block -match 'Original Name:\s+mttvdd\.inf') {
                if ($block -match 'Published Name:\s+(oem\d+\.inf)') { pnputil /delete-driver $Matches[1] /uninstall /force | Out-Null }
            }
        }
        Write-Ok 'Removed the virtual monitor.'
    }
    $settings = Join-Path $VddConfigDir 'vdd_settings.xml'
    if (Test-Path "$settings.before-thermalright-monitor") {
        Move-Item -Force "$settings.before-thermalright-monitor" $settings
        Write-Ok 'Restored the previous Virtual Display Driver settings.'
    }
    elseif ($installedDriver -and -not $KeepDriver -and (Test-Path $VddConfigDir)) {
        Remove-Item -Recurse -Force $VddConfigDir
    }

    if ($state -and $state.disabledStartup) {
        foreach ($item in $state.disabledStartup) {
            try {
                switch ($item.kind) {
                    'run' { New-ItemProperty -Path $item.key -Name $item.name -Value $item.value -PropertyType String -Force | Out-Null }
                    'shortcut' { if (Test-Path $item.backup) { Move-Item -Force $item.backup $item.path } }
                    'task' { Enable-ScheduledTask -TaskPath $item.path -TaskName $item.name | Out-Null }
                }
            }
            catch { Write-Host "   Could not restore TRCC start-up item $($item.name)$($item.path): $_" -ForegroundColor Yellow }
        }
        Write-Ok 'TRCC will start with Windows again.'
    }

    Remove-Item -Path $UninstallKey -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -Path $StartMenuShortcut -Force -ErrorAction SilentlyContinue
    Remove-Item -Recurse -Force $DataDir -ErrorAction SilentlyContinue

    if (Test-Path $InstallDir) {
        Remove-Item -Recurse -Force "$InstallDir\app", "$InstallDir\disabled-startup", $StateFile -ErrorAction SilentlyContinue
        $runningFromInstallDir = $PSScriptRoot.StartsWith($InstallDir, [StringComparison]::OrdinalIgnoreCase)
        if (-not $runningFromInstallDir) {
            Remove-Item -Recurse -Force $InstallDir
        }
        else {
            # Uninstall.cmd in this folder is still running, so remove the folder once its window has closed,
            # unless setup has been run again in the meantime.
            $parent = (Get-CimInstance Win32_Process -Filter "ProcessId=$PID").ParentProcessId
            $cleanup = "Wait-Process -Id $parent -ErrorAction SilentlyContinue; Start-Sleep 1; " +
                "if (-not (Test-Path '$InstallDir\app') -and -not (Test-Path '$StateFile')) { Remove-Item -Recurse -Force '$InstallDir' }"
            Start-Process powershell -WindowStyle Hidden -ArgumentList '-NoProfile', '-Command', $cleanup
        }
    }

    Write-Host ''
    Write-Host 'Thermalright Monitor has been removed.' -ForegroundColor Green
    Write-Host 'If you use TRCC, start it again (or restart the computer) to get its themes back on the panel.'
}
catch {
    Write-Host ''
    Write-Host 'Uninstall stopped because of an unexpected error:' -ForegroundColor Red
    Write-Host $_ -ForegroundColor Red
    Write-Host $_.ScriptStackTrace
    exit 1
}
