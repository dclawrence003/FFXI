#Requires -Version 7.0
[CmdletBinding()]
param([string]$PythonExe = 'python')
$ErrorActionPreference = 'Stop'
$PythonExe = (Get-Command $PythonExe -ErrorAction Stop).Source
$runtimeInfo = & $PythonExe -c 'import json,struct,sys; print(json.dumps({"abi":"cp%d%d"%sys.version_info[:2],"platform":sys.platform,"bits":struct.calcsize("P")*8,"implementation":sys.implementation.name}))'
if ($LASTEXITCODE -ne 0) { throw 'Could not identify the configured Python interpreter.' }
$runtimeInfo = $runtimeInfo | ConvertFrom-Json
if ($runtimeInfo.platform -ne 'win32' -or $runtimeInfo.bits -ne 64 -or $runtimeInfo.implementation -ne 'cpython') {
    throw 'The pinned Lua 5.1 compiler tooling requires 64-bit Windows CPython 3.11 through 3.14.'
}
$pins = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'lua51-wheels.json') -Raw | ConvertFrom-Json
$wheel = $pins.($runtimeInfo.abi)
if (-not $wheel) { throw "No reviewed Lua 5.1 wheel for $($runtimeInfo.abi)." }
$packageRoot = Join-Path $PSScriptRoot '.python-packages'
$downloadRoot = Join-Path $packageRoot '.downloads'
$target = Join-Path $packageRoot $runtimeInfo.abi
New-Item -ItemType Directory -Path $downloadRoot -Force | Out-Null
New-Item -ItemType Directory -Path $target -Force | Out-Null
$wheelPath = Join-Path $downloadRoot $wheel.filename
if (-not (Test-Path -LiteralPath $wheelPath)) {
    Invoke-WebRequest -Uri $wheel.url -OutFile $wheelPath -TimeoutSec 30
}
if ((Get-FileHash -LiteralPath $wheelPath -Algorithm SHA256).Hash.ToLowerInvariant() -ne $wheel.sha256) {
    throw 'Lua 5.1 dependency SHA-256 mismatch. The compiler tooling was not installed.'
}
[IO.Compression.ZipFile]::ExtractToDirectory($wheelPath, $target, $true)
& $PythonExe (Join-Path $PSScriptRoot 'compile-lua51.py') --self-check
if ($LASTEXITCODE -ne 0) { throw 'The installed Lua 5.1 compiler failed its acceptance controls.' }
