# Baut das Datenfeld fuer Garmin-Edge-Geraete.
# Aufruf:
#   powershell -ExecutionPolicy Bypass -File build.ps1                  # Edge 840 -> tile-hunter.prg
#   powershell -ExecutionPolicy Bypass -File build.ps1 -Device edge1040 # anderes Geraet -> tile-hunter-edge1040.prg
#   powershell -ExecutionPolicy Bypass -File build.ps1 -All             # alle Geraete aus manifest.xml -> out\
#   ... -Left power3s -Right hr                                         # Werte oben links/rechts festlegen
#   ... -Margin 10                                                      # Kachel zaehlt erst 10 m innerhalb (Standard 5)
param(
    [string]$Device = "edge840",
    [switch]$All,
    [string]$Left = "speed",
    [string]$Right = "distance",
    [double]$Margin = 5
)
$ErrorActionPreference = "Stop"

# Namen der Eckfelder -> Nummer (siehe fieldText() in garmin/source/SquadView.mc)
$fields = [ordered]@{
    off = 0; speed = 1; avgspeed = 2; distance = 3; time = 4; clock = 5
    altitude = 6; ascent = 7; hr = 8; power = 9; cadence = 10; power3s = 11
}
foreach ($f in @($Left, $Right)) {
    if (-not $fields.Contains($f.ToLower())) {
        throw "Unbekannter Feldname '$f'. Moeglich: $($fields.Keys -join ', ')"
    }
}

if ($Margin -lt 0 -or $Margin -gt 50) {
    throw "Ungueltiger Wert fuer -Margin: $Margin. Erlaubt sind 0 bis 50 (Meter)."
}

$sdk = Get-ChildItem "$env:APPDATA\Garmin\ConnectIQ\Sdks" -Directory | Sort-Object Name | Select-Object -Last 1
if (-not $sdk) { throw "Kein Connect IQ SDK gefunden - SDK Manager ausfuehren." }
$jdk = Get-ChildItem "C:\Program Files\Eclipse Adoptium" -Directory -Filter "jdk-*" -ErrorAction SilentlyContinue | Select-Object -Last 1
if ($jdk) { $env:JAVA_HOME = $jdk.FullName; $env:PATH = "$($jdk.FullName)\bin;$env:PATH" }
$key = "$env:USERPROFILE\.garmin-dev\developer_key.der"
if (-not (Test-Path $key)) { throw "Entwicklerschluessel fehlt: $key" }
if (-not (Test-Path "$PSScriptRoot\garmin\source\TileIndex.mc")) {
    throw "Erst die Kacheln erzeugen: python converter\strava_to_tiles.py <Strava-Export.zip>"
}

function Build-One([string]$dev, [string]$out) {
    Write-Host "== $dev"
    & "$($sdk.FullName)\bin\monkeyc.bat" -d $dev -f monkey.jungle -o $out -y $key
    if ($LASTEXITCODE -ne 0) { throw "Build fuer $dev fehlgeschlagen" }
}

# Auswahl fest in die App einbauen (Datei ist per .gitignore ausgeschlossen)
$l = $fields[$Left.ToLower()]
$r = $fields[$Right.ToLower()]
$m = $Margin.ToString("0.0###", [Globalization.CultureInfo]::InvariantCulture)
$fc = "module FieldChoice {`n    const LEFT = $l;`n    const RIGHT = $r;`n    const MARGIN_M = ${m}d;`n}`n"
[IO.File]::WriteAllText("$PSScriptRoot\garmin\source\FieldChoice.mc", $fc)
Write-Host "Felder oben: links $Left, rechts $Right"
Write-Host "Kachel zaehlt ab $m m innerhalb"

Push-Location "$PSScriptRoot\garmin"
try {
    if ($All) {
        [xml]$m = Get-Content "manifest.xml"
        $devices = $m.manifest.application.products.product | ForEach-Object { $_.id }
        $outDir = "$PSScriptRoot\out"
        New-Item -ItemType Directory -Force $outDir | Out-Null
        foreach ($d in $devices) { Build-One $d "$outDir\tile-hunter-$d.prg" }
        Write-Host "Fertig: $($devices.Count) Dateien in $outDir"
    } else {
        $out = if ($Device -eq "edge840") { "$PSScriptRoot\tile-hunter.prg" } else { "$PSScriptRoot\tile-hunter-$Device.prg" }
        Build-One $Device $out
        Write-Host "Fertig: $out  ->  nach <Edge>\Internal Storage\Garmin\Apps kopieren"
    }
} finally { Pop-Location }
