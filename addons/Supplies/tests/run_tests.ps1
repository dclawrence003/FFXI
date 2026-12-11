#Requires -Version 7.0
[CmdletBinding()]
param([Parameter(Mandatory)][string]$NodeExe, [string]$PythonExe = 'python')
$ErrorActionPreference = 'Stop'
$addonRoot = Split-Path -Parent $PSScriptRoot
$workspace = Split-Path -Parent (Split-Path -Parent $addonRoot)
$tools = & (Join-Path $workspace 'tools/OfflineTests/Resolve-TestTools.ps1') -NodeExe $NodeExe -PythonExe $PythonExe
& $tools.Node $tools.Parser $addonRoot
if ($LASTEXITCODE -ne 0) { throw 'Supplies Lua syntax validation failed.' }
Push-Location $workspace
try {
    & $tools.Python (Join-Path $workspace 'tools/OfflineTests/compile-lua51.py') $addonRoot
    if ($LASTEXITCODE -ne 0) { throw 'Supplies Lua 5.1 bytecode validation failed.' }
    & $tools.Python (Join-Path $workspace 'tools/OfflineTests/run-lua51.py') 'addons/Supplies/tests/test_runtime.lua'
    if ($LASTEXITCODE -ne 0) { throw 'Supplies behavioral scenarios failed.' }
} finally { Pop-Location }
