[CmdletBinding()]
param(
    [ValidateSet('serve','test','live','migrate','reports')]
    [string] $Action = 'serve'
)

$ErrorActionPreference = 'Stop'
$previousPath = $env:PYTHONPATH
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $python = Join-Path $PWD '.venv\Scripts\python.exe'
    if (-not (Test-Path -LiteralPath $python)) {
        throw 'Create the Python 3.12 environment per README.md first.'
    }
    $pure = Join-Path $PWD '.venv\pure'
    if (Test-Path -LiteralPath $pure) {
        $env:PYTHONPATH = $pure
    }
    switch ($Action) {
        'test' { & $python -m pytest -q }
        'live' { & $python -m tests.live }
        'reports' { & $python -m backend.jobs }
        'migrate' { & $python -m backend.db }
        'serve' {
            & $python -m backend.db
            if ($LASTEXITCODE -ne 0) { throw 'Database migration failed.' }
            & $python -m uvicorn backend.main:app --host 127.0.0.1 --port 8000
        }
    }
    if ($LASTEXITCODE -ne 0) { throw "Backend action $Action failed ($LASTEXITCODE)." }
}
finally {
    $env:PYTHONPATH = $previousPath
    Pop-Location
}

