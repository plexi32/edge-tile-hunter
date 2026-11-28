# Tile Hunter – Kachel-Datenfeld für Garmin Edge

Ein Connect-IQ-Datenfeld, das um deine Position ein Raster aus OSM-Kacheln der Zoomstufe 17
(ca. 200 × 200 m) zeigt und markiert, welche du schon befahren hast. Grundlage sind deine
eigenen Aktivitäten aus dem Strava-Export. Die App braucht keine Internetverbindung und
greift auf keinen Online-Dienst zu.

Das Raster ist das öffentliche OSM-Kachelschema (Slippy Map Tiles, Zoom 17). Es ist damit
kompatibel zu Diensten, die dasselbe Raster verwenden. Dieses Projekt ist mit keinem
solchen Dienst verbunden.

## Farben

| Farbe | Bedeutung |
|---|---|
| hellorange | schon befahren (Strava-Export oder frühere Fahrten mit dem Edge) |
| dunkelorange | befahren und Teil der größten zusammenhängenden „voll umschlossenen“ Fläche |
| blau | in dieser Fahrt befahren, war schon erledigt |
| gelbgrün | in dieser Fahrt neu erobert |
| leer | noch offen |
| Pfeil | du, in Fahrtrichtung (geglättet) |

- Eine Kachel zählt erst, wenn die Position mindestens **5 m innerhalb** liegt.
- Oben steht `neu: N` (neue Kacheln dieser Fahrt) und die Entfernung in Metern zur nächsten
  noch nie befahrenen Nachbarkachel (auch diagonal), sonst `-- m`.
- In einem kleinen Feld erscheint nur `+N  85 m`. Am besten das Feld als **einzelnes,
  bildschirmfüllendes Feld** auf eine eigene Datenseite legen.
- Die Kopfzeile hat vier gerahmte Felder: links und rechts je ein frei wählbarer Wert: Aus, Geschwindigkeit,
  Ø Geschwindigkeit, Distanz, Fahrzeit, Uhrzeit, Höhe, Anstieg, Puls, Leistung oder
  Trittfrequenz (Standard: Geschwindigkeit links, Distanz rechts). Einstellbar in den
  Einstellungen des Datenfelds auf dem Edge, im Simulator unter
  *File → Edit Persistent Storage → Edit Application.Properties data*.
- Neue Kacheln werden sofort auf dem Gerät gespeichert und bleiben auch nach einem Update der App erhalten.

Die „voll umschlossene Fläche“ (dunkelorange) ist die größte zusammenhängende Gruppe von
Kacheln, deren vier Nachbarn (N/O/S/W) alle befahren sind. Sie wird beim Einlesen des
Exports berechnet, nicht live.

## 1. Werkzeuge (einmalig)

1. **Java**: ein JDK, z. B. *Eclipse Temurin 17* (adoptium.net).
2. **Connect IQ SDK Manager** von https://developer.garmin.com/connect-iq/sdk/ (Garmin-Konto nötig).
   Dort das aktuelle SDK und unter *Devices* das **Edge 840** laden.
3. **Entwicklerschlüssel** erzeugen, z. B. in VS Code mit der Erweiterung „Monkey C“:
   `Strg+Shift+P` → **Monkey C: Generate a Developer Key**. `build.ps1` erwartet ihn unter
   `%USERPROFILE%\.garmin-dev\developer_key.der`.
4. **Python 3** und das Paket für FIT-Dateien:
   ```powershell
   python -m pip install fitdecode
   ```

## 2. Strava-Daten exportieren

strava.com → *Einstellungen* → *Mein Konto* → *Konto herunterladen oder löschen* → **Archiv anfordern**.
Nach einer Weile kommt eine E-Mail mit einer ZIP-Datei (`export_….zip`). Nicht entpacken nötig.

## 3. Kacheln erzeugen

```powershell
python converter\strava_to_tiles.py C:\Pfad\zu\export_12345.zip --tiles-csv kacheln.csv
```

Optionen:

- `--exclude-types "Virtual Ride,Virtual Run"`: virtuelle Fahrten ignorieren
  (Typen wie in der Spalte *Activity Type* in `activities.csv`).
- `--bbox 47.2,5.8,55.1,15.1`: nur eine Region übernehmen (minLat,minLon,maxLat,maxLon), spart Speicher.
- `--max-gap-m 1000`: GPS-Lücken bis zu dieser Länge werden linear aufgefüllt.
- `--tiles-csv kacheln.csv`: alle Kacheln zusätzlich als Liste speichern. Eine `.csv` kann später
  wieder als Eingabe dienen; das geht in Sekunden statt Minuten.

Das Skript schreibt `garmin/resources-tiles/` und `garmin/source/TileIndex.mc`.
**Diese Dateien enthalten deine Fahrten und sind per `.gitignore` vom Repository ausgeschlossen.**

## Unterstützte Geräte

Edge 530, 540, 550, 830, 840, 850, 1030 (auch Bontrager und Plus), 1040, 1050, 1060,
Explore 2, Explore 3 / 3 Plus und MTB. Alle haben 128 KiB Speicher für Datenfelder.
Kachelgröße, Pfeil und die Schwelle für das kleine Feld skalieren mit der Bildschirmbreite
(30 px pro Kachel beim Edge 840 mit 246 px Breite).

Nicht unterstützt: Edge 130/130 Plus und der alte Edge 520 (nur 32 KiB) sowie Geräte mit
Connect IQ unter 3.2 (Edge 520 Plus, 820, Explore der ersten Generation, 1000).

## 4. Bauen

```powershell
powershell -ExecutionPolicy Bypass -File build.ps1                    # Edge 840 -> tile-hunter.prg
powershell -ExecutionPolicy Bypass -File build.ps1 -Device edge1040   # -> tile-hunter-edge1040.prg
powershell -ExecutionPolicy Bypass -File build.ps1 -All               # alle Geräte -> out
```

Die Gerätenamen stehen in `garmin/manifest.xml`. Ein Build dauert mit vielen Kacheln gut eine Minute.

Zum Testen im Simulator (`connectiq` starten, dann
`monkeydo tile-hunter.prg edge840`) unter *Simulation → Activity Data* eine GPX-Datei
abspielen, z. B. `testdata/muenchen_test.gpx`, und den Timer starten.

## 5. Aufs Edge kopieren

1. Edge per USB anschließen.
2. Die `.prg` für dein Gerät nach `<Edge>\Internal Storage\Garmin\Apps\` kopieren.
3. Edge trennen. Aktivitätsprofil → *Datenseiten* → neue Seite mit **1 Feld** → *Connect IQ* → **Tile Hunter**.

Ab und zu einen neuen Strava-Export einlesen (Schritt 2–5), damit Fahrten mit anderen Geräten dazukommen.

## Technik

- Kacheln werden in Blöcken zu 64 × 64 (= Zoom 11) als Bitmaps (128 × 32 Bit) gespeichert,
  mehrere benachbarte Blöcke je JSON-Ressource (ältere Geräte erlauben höchstens 254 Ressourcen).
  Auf dem Gerät werden nur die Blöcke um die aktuelle Position geladen.
- Mit rund 1.200 Blöcken (ca. 225.000 Kacheln) belegt das Feld beim Edge 840 etwa 80 von 124,5 kB.
  Bei deutlich mehr hilft `--bbox`.
- Neue Kacheln liegen im `Application.Storage` des Geräts.

## Grenzen

- Es wird keine Straßenkarte gezeichnet, nur das Raster. Connect IQ kann nicht auf die Garmin-Karte zeichnen.
- Auf echter Hardware bisher nur mit dem Edge 840 getestet, die anderen Edges im Simulator.
- Uhren sind nicht eingetragen; viele haben für Datenfelder nur 32 KiB.

## Lizenz

MIT, siehe [LICENSE](LICENSE).
