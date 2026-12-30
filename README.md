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
| grün | in dieser Fahrt neu erobert |
| leer | noch offen |
| Pfeil | Position + Fahrtrichtung (geglättet) |

- Eine Kachel zählt erst, wenn die Position mindestens **5 m innerhalb** liegt. Den Abstand
  kannst du beim Bauen ändern (siehe Kapitel 4, `-Margin`).
- Oben steht `neu: N` (neue Kacheln dieser Fahrt) und die Entfernung in Metern zur nächsten
  noch nie befahrenen Nachbarkachel (auch diagonal), sonst `-- m`.
- In einem kleinen Feld erscheint nur `+N  85 m`. Am besten das Feld als **einzelnes,
  bildschirmfüllendes Feld** auf eine eigene Datenseite legen.
- Die Kopfzeile hat vier gerahmte Felder: links und rechts je ein frei wählbarer Wert,
  dazwischen `neu: N` und die Entfernung. Die Werte links und rechts legst du **beim Bauen**
  fest (siehe Kapitel 4), denn bei selbst aufgespielten Apps bietet das Edge kein
  Einstellungsmenü an. Zum Ändern neu bauen und die `.prg` erneut aufs Edge kopieren.
- Neue Kacheln werden sofort auf dem Gerät gespeichert und bleiben auch nach einem Update der App erhalten.

Die „voll umschlossene Fläche“ (dunkelorange) ist die größte zusammenhängende Gruppe von
Kacheln, deren vier Nachbarn (N/O/S/W) alle befahren sind. Sie wird beim Einlesen des
Exports berechnet, nicht live.

## 1. Werkzeuge (einmalig)

1. **Java**: ein JDK, z. B. *Eclipse Temurin 17* von adoptium.net. `build.ps1` findet Temurin
   automatisch; bei einem anderen JDK muss `java` im Suchpfad (PATH) liegen.
2. **Connect IQ SDK Manager** von https://developer.garmin.com/connect-iq/sdk/ (Garmin-Konto nötig).
   Dort das aktuelle SDK laden und unter *Devices* **dein Edge-Modell**.
3. **Entwicklerschlüssel** erzeugen. Er „unterschreibt“ die App; ohne ihn lässt sie sich nicht bauen.
   Entweder in VS Code mit der Erweiterung „Monkey C“: `Strg+Shift+P` →
   **Monkey C: Generate a Developer Key**, oder in PowerShell (OpenSSL ist bei Git für Windows dabei):
   ```powershell
   mkdir $env:USERPROFILE\.garmin-dev
   cd $env:USERPROFILE\.garmin-dev
   openssl genrsa -out developer_key.pem 4096
   openssl pkcs8 -topk8 -inform PEM -outform DER -in developer_key.pem -out developer_key.der -nocrypt
   ```
   `build.ps1` erwartet den Schlüssel unter `%USERPROFILE%\.garmin-dev\developer_key.der`.
   Diesen Schlüssel niemals weitergeben oder hochladen.
4. **Python 3** von python.org. Enthält dein Strava-Export `.fit`-Dateien (meistens ja),
   zusätzlich:
   ```powershell
   python -m pip install fitdecode
   ```

## 2. Strava-Daten exportieren

strava.com → *Einstellungen* → *Mein Konto* → *Konto herunterladen oder löschen* → **Archiv anfordern**.
Nach einer Weile kommt eine E-Mail mit einer ZIP-Datei (`export_….zip`). Entpacken nicht notwendig.

## 3. Kacheln erzeugen

In diesem Schritt liest das strava_to_tiles Skript deinen Strava-Export und ermittelt, welche Kacheln du
schon befahren hast. Das Ergebnis wird später in die App eingebaut.

1. Den Ordner `edge-tile-hunter` im Explorer öffnen.
2. In die Adresszeile `powershell` eintippen und Enter drücken.
3. Diesen Befehl einfügen. Den Pfad hinter `strava_to_tiles.py` ersetzt du durch den Ort
   deiner ZIP-Datei (Tipp: ZIP-Datei mit gedrückter Umschalttaste rechts anklicken →
   *Als Pfad kopieren*, dann den Beispielpfad samt Anführungszeichen damit ersetzen):
   ```powershell
   python converter\strava_to_tiles.py "C:\Users\DEINNAME\Downloads\export_12345.zip" --tiles-csv kacheln.csv
   ```
   **Einfacher:** `kacheln-erzeugen.bat` doppelklicken. Sie nimmt die neueste
   `export_….zip` aus deinem Ordner *Downloads*. Liegt die ZIP woanders, ziehst du sie
   im Explorer einfach auf `kacheln-erzeugen.bat`. Zusätze wie `--full` oder `--bbox`
   kannst du in PowerShell anhängen, z. B. `.\kacheln-erzeugen.bat --full`.
4. Warten. Beim ersten Mal kann das je nach Anzahl der Fahrten einige Minuten dauern.
   Am Ende steht, wie viele Kacheln gefunden wurden.

Das Skript merkt sich in der Datei `strava-cache.json.gz`, welche Aktivitäten es schon
gelesen hat. Bei einem späteren, neuen Export liest es deshalb nur noch die neuen Fahrten
und ist auch bei mehreren tausend Aktivitäten in kurzer Zeit fertig. Der Befehl bleibt
derselbe. Änderst du `--max-gap-m` oder `--exclude-types`, wird automatisch alles neu
gelesen; mit `--full` erzwingst du das selbst (z. B. wenn du Fahrten bei Strava gelöscht
hast und deren Kacheln verschwinden sollen).

Dabei entsteht auch die Datei `kacheln.csv`, eine Liste aller deiner Kacheln. Wenn du
später nur die App neu bauen willst, geht es damit in Sekunden statt Minuten:
```powershell
python converter\strava_to_tiles.py kacheln.csv
```

### Zusätzliche Einstellungen (optional)

Diese Zusätze hängst du einfach hinten an den Befehl an:

| Zusatz | Wofür |
|---|---|
| `--exclude-types "Virtual Ride,Virtual Run"` | Zwift- und andere virtuelle Fahrten weglassen |
| `--bbox 47.2,5.8,55.1,15.1` | Nur Fahrten in einem Gebiet übernehmen (südlichster Breitengrad, westlichster Längengrad, nördlichster, östlichster). Das Beispiel ist ungefähr Deutschland. Spart Speicher auf dem Edge, wenn du sehr viele Kacheln hast. |
| `--full` | Gespeicherten Stand (`strava-cache.json.gz`) ignorieren und alle Aktivitäten neu lesen |
| `--max-gap-m 1000` | Wenn das GPS kurz aussetzt, wird die Lücke bis zu dieser Länge (in Metern) mit einer geraden Linie überbrückt. Standard: 1000 |

### Wichtig: deine Daten bleiben privat

Das Skript legt die Ordner/Dateien `garmin/resources-tiles/` und `garmin/source/TileIndex.mc`
an. Darin stehen deine Fahrten. Sie werden **nicht** zu GitHub hochgeladen (sie stehen in
`.gitignore`), genauso wenig wie `kacheln.csv`, `strava-cache.json.gz` und die fertigen `.prg`-Dateien.

## Unterstützte Geräte

Edge 530, 540, 550, 830, 840, 850, 1030 (auch Bontrager und Plus), 1040, 1050, 1060,
Explore 2, Explore 3 / 3 Plus und MTB. Alle haben 128 KiB Speicher für Datenfelder.
Kachelgröße, Pfeil und die Schwelle für das kleine Feld skalieren mit der Bildschirmbreite
(30 px pro Kachel beim Edge 840 mit 246 px Breite).

Nicht unterstützt: Edge 130/130 Plus und der alte Edge 520 (nur 32 KiB) sowie Geräte mit
Connect IQ unter 3.2 (Edge 520 Plus, 820, Explore der ersten Generation, 1000).

## 4. App bauen

„Bauen“ heißt: Aus dem Programmcode und deinen Kacheln entsteht eine Datei mit der Endung
`.prg`. Diese Datei kopierst du später aufs Edge.

1. Den Ordner `edge-tile-hunter` im Explorer öffnen.
2. In die Adresszeile `powershell` eintippen und Enter drücken. Es öffnet sich ein
   Fenster, das schon im richtigen Ordner steht.
3. Den passenden Befehl einfügen und Enter drücken:

   **Du hast ein Edge 840:**
   ```powershell
   powershell -ExecutionPolicy Bypass -File build.ps1
   ```
   Ergebnis: `tile-hunter.prg`

   **Du hast ein anderes Edge**, z. B. ein 1040:
   ```powershell
   powershell -ExecutionPolicy Bypass -File build.ps1 -Device edge1040
   ```
   Ergebnis: `tile-hunter-edge1040.prg`

4. Warten, bis `BUILD SUCCESSFUL` und `Fertig` erscheint. Das dauert etwa eine Minute.

Gerätenamen für `-Device`:

| Edge | Name |
|---|---|
| 530 / 540 / 550 | `edge530` / `edge540` / `edge550` |
| 830 / 840 / 850 | `edge830` / `edge840` / `edge850` |
| 1030 / 1030 Bontrager / 1030 Plus | `edge1030` / `edge1030bontrager` / `edge1030plus` |
| 1040 / 1050 / 1060 | `edge1040` / `edge1050` / `edge1060` |
| Explore 2 / Explore 3 / Explore 3 Plus | `edgeexplore2` / `edgeexplore3` / `edgeexplore3plus` |
| MTB | `edgemtb` |

**Werte oben links und rechts festlegen** (Standard: Geschwindigkeit und Distanz):
```powershell
powershell -ExecutionPolicy Bypass -File build.ps1 -Left power3s -Right hr
```

| Name | Wert |
|---|---|
| `speed` / `avgspeed` | Geschwindigkeit / Ø Geschwindigkeit |
| `distance` | Distanz |
| `time` / `clock` | Fahrzeit / Uhrzeit |
| `altitude` / `ascent` | Höhe / Anstieg |
| `hr` | Puls |
| `power` / `power3s` | Leistung / Leistung 3-s-Durchschnitt |
| `cadence` | Trittfrequenz |
| `off` | Feld leer lassen |

**Toleranz an der Kachelkante festlegen** (Standard: 5 m): Eine Kachel zählt erst, wenn deine
Position mindestens so viele Meter innerhalb liegt. Ein größerer Wert verhindert, dass ungenaues
GPS am Rand eine Nachbarkachel „mitnimmt“; ein kleinerer zählt auch knapp gestreifte Kacheln.
Erlaubt sind 0 bis 50 Meter, auch mit Komma-Stelle als Punkt (z. B. `2.5`):
```powershell
powershell -ExecutionPolicy Bypass -File build.ps1 -Margin 10
```

`-Left`, `-Right` und `-Margin` lassen sich mit `-Device` und `-All` kombinieren.

Für alle Geräte auf einmal (dauert einige Minuten, Dateien landen im Ordner `out`):
```powershell
powershell -ExecutionPolicy Bypass -File build.ps1 -All
```

### Optional: vorher am PC ausprobieren

1. Den Simulator starten: im SDK-Ordner `bin\simulator.exe` doppelklicken.
2. Die App hineinladen (`monkeydo` liegt ebenfalls im SDK-Ordner `bin`, z. B.
   `%APPDATA%\Garmin\ConnectIQ\Sdks\<Version>\bin`):
   ```powershell
   monkeydo tile-hunter.prg edge840
   ```
3. Im Simulator *Simulation → Activity Data* öffnen, eine GPX-Datei laden
   (z. B. `testdata/muenchen_test.gpx`) und abspielen.
4. Den Timer starten (*Simulation → Activity Data → Start* bzw. die Start-Taste).
   Jetzt bewegt sich der Pfeil und neue Kacheln werden grün.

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

Copyright (C) 2026 plexi32

GNU General Public License v3.0, siehe [LICENSE](LICENSE). Du darfst den Code nutzen,
verändern und weitergeben. Wer eine veränderte Version weitergibt, muss deren Quellcode
ebenfalls unter der GPL-3.0 offenlegen.
