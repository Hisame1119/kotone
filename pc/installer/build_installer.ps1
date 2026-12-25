# Build the Windows installer with the pinned Inno Setup, and check what it's made of.
#
#   pwsh pc/installer/build_installer.ps1 -Version 0.2.1 [-Arm64]
#
# The app must be built already (pc/installer/README.md). Returns the installer's path.
# An installed Inno Setup of the right version is used; otherwise the official one is
# downloaded, checked and unpacked to a temporary folder.
param(
    [Parameter(Mandatory)][string]$Version,
    [switch]$Arm64
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$innoVersion = '6.7.1'
$innoSha256 = '4D11E8050B6185E0D49BD9E8CC661A7A59F44959A621D31D11033124C4E8A7B0'
$pc = Split-Path $PSScriptRoot
$script = Join-Path $PSScriptRoot 'kotone.iss'
$temp = $env:RUNNER_TEMP ?? [IO.Path]::GetTempPath()

# ISCC.exe has no version of its own, but says it when it compiles.
function Test-Inno([string]$Dir) {
    $iscc = Join-Path $Dir 'ISCC.exe'
    if (-not (Test-Path $iscc)) { return $false }
    $said = "[Setup]`nAppName=x`nAppVersion=1`nDefaultDirName=x`nCreateAppDir=no" | & $iscc '/O-' '-' 2>&1 | Out-String
    return $said -match "Compiler engine version: Inno Setup $([regex]::Escape($innoVersion))\s"
}

$inno = @("${env:ProgramFiles(x86)}\Inno Setup 6", "$env:ProgramFiles\Inno Setup 6", "$env:LOCALAPPDATA\Programs\Inno Setup 6") |
    Where-Object { Test-Inno $_ } | Select-Object -First 1
if (-not $inno) {
    Write-Host "Inno Setup $innoVersion isn't installed: downloading it."
    $setup = Join-Path $temp "innosetup-$innoVersion.exe"
    $tag = 'is-' + $innoVersion.Replace('.', '_')
    Invoke-WebRequest "https://github.com/jrsoftware/issrc/releases/download/$tag/innosetup-$innoVersion.exe" -OutFile $setup
    if ((Get-FileHash $setup -Algorithm SHA256).Hash -ne $innoSha256) { throw "innosetup-$innoVersion.exe isn't the pinned file." }
    $inno = Join-Path $temp "innosetup-$innoVersion"
    $run = Start-Process $setup -Wait -PassThru -ArgumentList '/PORTABLE=1', '/CURRENTUSER', '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/DIR=`"$inno`""
    if ($run.ExitCode -ne 0) { throw "Unpacking Inno Setup failed ($($run.ExitCode))." }
    if (-not (Test-Inno $inno)) { throw "This isn't Inno Setup $innoVersion." }
}
Write-Host "Inno Setup $innoVersion`: $inno"

python (Join-Path $PSScriptRoot 'verify_installer.py') --inno-dir $inno | Out-Host
if ($LASTEXITCODE -ne 0) { throw 'The installer checks failed.' }

$suffix = $Arm64 ? '-arm64' : ''
$name = "kotone-setup-$Version$suffix.exe"
$options = @("/DAppVersion=$Version") + ($Arm64 ? @('/DArm64') : @())

function Invoke-Iscc([string[]]$Extra, [string]$OutDir) {
    $built = Join-Path $OutDir $name
    Remove-Item $built -ErrorAction SilentlyContinue
    $log = & (Join-Path $inno 'ISCC.exe') @options @Extra "/O$OutDir" $script 2>&1 | ForEach-Object { "$_" }
    $code = $LASTEXITCODE
    $log | Out-Host
    if ($code -ne 0) { throw "iscc failed ($code)." }
    # A message a language lacks is only a warning, and would be shown in English.
    if ($log -match '^\s*Warning:') { throw 'iscc gave warnings.' }
    if (-not (Test-Path $built)) { throw "$name wasn't built." }
    return $built
}

# With the folder given on the command line, then as anyone would run it.
$bin = Join-Path $pc ($Arm64 ? 'target\aarch64-pc-windows-msvc\release' : 'target\release')
Invoke-Iscc @("/DBinDir=$bin") (Join-Path $temp 'kotone-bindir-check') | Out-Null
Invoke-Iscc @() (Join-Path $PSScriptRoot 'Output')
