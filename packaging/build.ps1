<#
.SYNOPSIS
  Build the download for non-technical users: dist\ThermalrightMonitor-<version>.zip

.DESCRIPTION
  Needs Python 3.10+ on PATH (or -Python). Creates a build venv, runs the tests, builds the program
  folder with PyInstaller and assembles it with the double-click scripts and instructions.
#>
[CmdletBinding()]
param([string]$Python = 'python')

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$build = Join-Path $root 'build'
$venv = Join-Path $build 'venv'

$version = (Select-String -Path "$root\src\thermalright_monitor\__init__.py" -Pattern '__version__ = "(.+)"').Matches[0].Groups[1].Value
Write-Host "Building Thermalright Monitor $version"

if (-not (Test-Path "$venv\Scripts\python.exe")) { & $Python -m venv $venv }
$py = "$venv\Scripts\python.exe"
& $py -m pip install --quiet --upgrade pip
& $py -m pip install --quiet "$root[test]" pyinstaller
if ($LASTEXITCODE) { throw 'pip install failed' }
& $py -m pytest -q "$root\tests"
if ($LASTEXITCODE) { throw 'tests failed' }

# Windows version resource for both launchers.
$v = ($version -split '\.') + @('0', '0', '0') | Select-Object -First 4
$tuple = ($v -join ', ')
@"
VSVersionInfo(
  ffi=FixedFileInfo(filevers=($tuple), prodvers=($tuple)),
  kids=[
    StringFileInfo([StringTable('040904B0', [
      StringStruct('CompanyName', 'thermalright-monitor contributors'),
      StringStruct('FileDescription', 'Thermalright Monitor'),
      StringStruct('FileVersion', '$version'),
      StringStruct('ProductName', 'Thermalright Monitor'),
      StringStruct('ProductVersion', '$version'),
      StringStruct('LegalCopyright', 'MIT License')])]),
    VarFileInfo([VarStruct('Translation', [1033, 1200])])
  ]
)
"@ | Set-Content -Encoding UTF8 "$PSScriptRoot\version_info.txt"

Push-Location $PSScriptRoot
try {
    & "$venv\Scripts\pyinstaller.exe" --noconfirm --clean --distpath "$build\dist" --workpath "$build\work" trmonitor.spec
    if ($LASTEXITCODE) { throw 'PyInstaller failed' }
}
finally {
    Remove-Item "$PSScriptRoot\version_info.txt" -ErrorAction SilentlyContinue
    Pop-Location
}

$name = "ThermalrightMonitor-$version"
$out = Join-Path $root "dist\$name"
if (Test-Path $out) { Remove-Item -Recurse -Force $out }
New-Item -ItemType Directory -Force "$out\scripts" | Out-Null
Copy-Item -Recurse "$build\dist\app" "$out\app"
Copy-Item "$root\scripts\install.ps1", "$root\scripts\uninstall.ps1" "$out\scripts"
Copy-Item "$PSScriptRoot\Install.cmd", "$PSScriptRoot\Uninstall.cmd" $out
Copy-Item "$PSScriptRoot\READ ME FIRST.txt" $out
Copy-Item "$root\LICENSE" "$out\LICENSE.txt"
Copy-Item "$PSScriptRoot\THIRD-PARTY-NOTICES.txt" $out

# Bundle the signed Virtual Display Driver (MIT) so setup works without an internet connection.
$vddVersion = '26.12.3'
$vddBase = "https://github.com/VirtualDrivers/Virtual-Display-Driver/releases/download/$vddVersion"
$vddZips = @{
    x64   = @('VirtualDisplayDriver-x64.Driver.Only.zip', '9238068c6288e05445381e7bfb111d71e1a554d44f5f9293d5156d181c83c066')
    arm64 = @('VirtualDisplayDriver-ARM64.Driver.Only.zip', '7cab01391c58219fd37d04d01114a1f9b55241c321b3b0b074ffbaa3868c2274')
}
$cache = Join-Path $build 'vdd'
New-Item -ItemType Directory -Force $cache | Out-Null
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
foreach ($arch in $vddZips.Keys) {
    $file, $sha = $vddZips[$arch]
    $zipPath = Join-Path $cache $file
    if (-not (Test-Path $zipPath)) { Invoke-WebRequest -UseBasicParsing -Uri "$vddBase/$file" -OutFile $zipPath }
    $got = (Get-FileHash -Algorithm SHA256 $zipPath).Hash.ToLowerInvariant()
    if ($got -ne $sha) { Remove-Item $zipPath; throw "$file has SHA-256 $got, expected $sha" }
    $dest = Join-Path $out "driver\$arch"
    Expand-Archive -Path $zipPath -DestinationPath $dest
    $inf = Get-ChildItem -Recurse $dest -Filter MttVDD.inf | Select-Object -First 1
    if (-not $inf) { throw "MttVDD.inf missing from $file" }
    if ($inf.DirectoryName -ne $dest) { Get-ChildItem $inf.DirectoryName | Move-Item -Destination $dest }
}
Invoke-WebRequest -UseBasicParsing -OutFile "$out\driver\LICENSE.txt" `
    -Uri "https://raw.githubusercontent.com/VirtualDrivers/Virtual-Display-Driver/$vddVersion/LICENSE"
Set-Content -Path "$out\driver\SOURCE.txt" -Value @"
Virtual Display Driver $vddVersion, unmodified, from
$vddBase/
by the Virtual Display Driver contributors, MIT License (see LICENSE.txt).
Source code: https://github.com/VirtualDrivers/Virtual-Display-Driver
"@
$installer = "$out\scripts\install.ps1"
(Get-Content -Raw $installer) -replace "\`$Version = '[^']*'", "`$Version = '$version'" | Set-Content -NoNewline $installer
# cmd.exe and Notepad on older Windows need CRLF line endings, whatever the checkout used.
Get-ChildItem $out -File -Include *.cmd, *.txt, *.ps1 -Recurse | ForEach-Object {
    $text = [IO.File]::ReadAllText($_.FullName) -replace "`r?`n", "`r`n"
    [IO.File]::WriteAllText($_.FullName, $text, (New-Object Text.UTF8Encoding $false))
}

$zip = Join-Path $root "dist\$name.zip"
if (Test-Path $zip) { Remove-Item $zip }
Compress-Archive -Path $out -DestinationPath $zip
$hash = (Get-FileHash -Algorithm SHA256 $zip).Hash.ToLowerInvariant()
Write-Host "`n$zip`nSHA-256 $hash"
