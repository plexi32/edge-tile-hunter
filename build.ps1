# Baut das Datenfeld fuer das Edge 840 -> tile-hunter.prg
# Aufruf:  powershell -ExecutionPolicy Bypass -File build.ps1
$ErrorActionPreference = "Stop"
$sdk = Get-ChildItem "$env:APPDATA\Garmin\ConnectIQ\Sdks" -Directory | Sort-Object Name | Select-Object -Last 1
if (-not $sdk) { throw "Kein Connect IQ SDK gefunden - SDK Manager ausfuehren." }
$jdk = Get-ChildItem "C:\Program Files\Eclipse Adoptium" -Directory -Filter "jdk-*" | Select-Object -Last 1
if ($jdk) { $env:JAVA_HOME = $jdk.FullName; $env:PATH = "$($jdk.FullName)\bin;$env:PATH" }
$key = "$env:USERPROFILE\.garmin-dev\developer_key.der"
Push-Location "$PSScriptRoot\garmin"
try {
    & "$($sdk.FullName)\bin\monkeyc.bat" -d edge840 -f monkey.jungle -o "$PSScriptRoot\tile-hunter.prg" -y $key
} finally { Pop-Location }
Write-Host "Fertig: $PSScriptRoot\tile-hunter.prg  ->  nach Edge 840\Internal Storage\Garmin\Apps kopieren"
