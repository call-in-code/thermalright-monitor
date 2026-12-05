<#
.SYNOPSIS
  Undo install.ps1: remove the logon task and, unless -KeepDriver, the virtual display and its driver.
  Run from an elevated PowerShell.
#>
[CmdletBinding()]
param([switch]$KeepDriver)

$ErrorActionPreference = 'Stop'
$TaskName = 'Thermalright Monitor'

$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this script from an elevated PowerShell (Run as administrator).'
}

if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
    Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    Write-Host "Removed task '$TaskName'."
}
Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -match 'trmonitor|thermalright_monitor' -and $_.ProcessId -ne $PID } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

if (-not $KeepDriver) {
    Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.HardwareID -contains 'Root\MttVDD' } | ForEach-Object {
        pnputil /remove-device $_.InstanceId | Out-Host
    }
    $drivers = pnputil /enum-drivers | Out-String
    foreach ($block in ($drivers -split "(\r?\n){2,}")) {
        if ($block -match 'Original Name:\s+mttvdd\.inf' -and $block -match 'Published Name:\s+(oem\d+\.inf)') {
            pnputil /delete-driver $Matches[1] /uninstall /force | Out-Host
        }
    }
    Write-Host 'Removed the virtual display driver. Settings were left in C:\VirtualDisplayDriver.'
}
