[CmdletBinding()]
param([switch]$Check, [switch]$Setup)

$ErrorActionPreference = 'Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $python = Join-Path $PWD '.venv\Scripts\python.exe'
    if (-not (Test-Path -LiteralPath $python)) { throw 'Create the Python 3.12 .venv per README.md first.' }
    if ($Setup) {
        & $python -m pip install -r virtual_esp32/requirements.txt
        if ($LASTEXITCODE -ne 0) { throw 'Windows BLE dependencies failed to install.' }
    }
    $options = @()
    if ($Check) { $options += '--check' }
    do {
        & $python -u -m virtual_esp32 @options
        $code = $LASTEXITCODE
        if ($code -eq 42) {
            Start-Sleep -Seconds 10
        }
    } while ($code -eq 42)
    if ($code -ne 0) { throw "BLE transmitter exited with code $code." }
} finally {
    Pop-Location
}

