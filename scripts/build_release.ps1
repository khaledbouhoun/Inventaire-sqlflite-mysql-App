# Builds the release APK with the API configuration from env.json.
# Usage (PowerShell, from the project folder):  .\scripts\build_release.ps1
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

if (-not (Test-Path 'env.json')) {
    Write-Error 'env.json not found. Copy env.example.json to env.json and set API_KEY.'
}

$config = Get-Content 'env.json' -Raw | ConvertFrom-Json
$key = "$($config.API_KEY)".Trim()
if ([string]::IsNullOrEmpty($key) -or $key -eq 'your-api-key-here') {
    Write-Error 'API_KEY is empty in env.json (it must match APP_API_KEY on the Laravel server).'
}

flutter pub get
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
flutter test
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
flutter build apk --release --dart-define-from-file=env.json @args
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
Write-Host 'APK: build\app\outputs\flutter-apk\app-release.apk'
Write-Host 'Next (docs/RELEASE_SIGNING.md): while phones still run 1.0.0, re-sign with the key-rotation'
Write-Host 'step, then always check the certificates before distributing the APK.'
