[CmdletBinding()]
param([switch]$Json)

$nodePath = (Get-Command node -ErrorAction SilentlyContinue).Source
if (-not $nodePath) {
    $partyOpsRoot = Join-Path $env:USERPROFILE 'Documents\Tesseract\FFXI\projects\FFXI-Private'
    $nodePath = Get-Process node -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -like "$partyOpsRoot\.tools\*\node.exe" } |
        Select-Object -First 1 -ExpandProperty Path
}
if (-not $nodePath) {
    $partyOpsTools = Join-Path $env:USERPROFILE 'Documents\Tesseract\FFXI\projects\FFXI-Private\.tools'
    $nodePath = Get-ChildItem -LiteralPath $partyOpsTools -Filter node.exe -File `
        -Recurse -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
}
if (-not $nodePath) {
    throw 'Node.js was not found. Start PartyOps or put node.exe on PATH.'
}

$arguments = @((Join-Path $PSScriptRoot 'status.mjs'))
if ($Json) { $arguments += '--json' }
& $nodePath @arguments
exit $LASTEXITCODE
