# Builds the DEBUG APK (standard Flutter debug signing, no custom key) with
# the API configuration from env.json, then prints the certificate of the APK
# and of this PC's debug key so you can compare them with the installed 1.0.0
# app before installing anything. Installs nothing.
#
# Usage (PowerShell, from the project folder):
#   .\scripts\build_debug.ps1
#   .\scripts\build_debug.ps1 -EnvFile C:\path\to\env.json
param([string]$EnvFile = 'env.json')
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

if (-not (Test-Path $EnvFile)) {
    Write-Error "$EnvFile not found. Copy env.example.json to env.json and set API_KEY (same value as APP_API_KEY on the server)."
}
$config = Get-Content $EnvFile -Raw | ConvertFrom-Json
$key = "$($config.API_KEY)".Trim()
if ([string]::IsNullOrEmpty($key) -or $key -eq 'your-api-key-here') {
    Write-Error "API_KEY is empty in $EnvFile: an APK built without it never synchronizes."
}

flutter pub get
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
flutter test
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
flutter build apk --debug "--dart-define-from-file=$EnvFile"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$apk = 'build\app\outputs\flutter-apk\app-debug.apk'
Write-Host "APK: $((Resolve-Path $apk).Path)"

# Certificate checks (read-only).
$sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } elseif ($env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT } else { Join-Path $env:LOCALAPPDATA 'Android\sdk' }
$apksigner = Get-ChildItem (Join-Path $sdk 'build-tools') -Recurse -Filter 'apksigner.bat' -ErrorAction SilentlyContinue | Sort-Object FullName | Select-Object -Last 1
if ($apksigner) {
    Write-Host "`nCertificate of the new APK:"
    & $apksigner.FullName verify --print-certs $apk | Select-String 'SHA-256'
} else {
    Write-Host 'apksigner not found: install Android SDK build-tools to print the APK certificate.'
}
Write-Host "`nNext: compare with the phone (read-only, see docs/EMPLOYEE_APP_UPGRADE_GUIDE.md):"
Write-Host '  adb shell pm path com.example.invontaire_local      # e.g. package:/data/app/.../base.apk'
Write-Host '  adb pull <that path> installed-1.0.0.apk            # copies the installed APK, changes nothing on the phone'
Write-Host '  apksigner verify --print-certs installed-1.0.0.apk  # compare the SHA-256 with the line above'
Write-Host 'Install ONLY if the certificates match: adb install -r (never uninstall a phone with unsent data).'
