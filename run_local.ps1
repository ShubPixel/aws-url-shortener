# Starts the local development server.
# Usage:  .\run_local.ps1

$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
    Write-Host "ERROR: Python 3 is not installed or not on PATH." -ForegroundColor Red
    Write-Host "Install it from https://www.python.org/downloads/ (tick 'Add to PATH')."
    exit 1
}

Write-Host "Starting URL Shorter..." -ForegroundColor Cyan
Write-Host "Open in Chrome: http://localhost:8000" -ForegroundColor Green
Write-Host "Press Ctrl+C to stop."
Write-Host ""

python local_server.py
