#!/usr/bin/env python3
"""
Strava-Export -> OSM-Kacheln (Zoom 17) -> Ressourcen fuer das Garmin-Datenfeld.

Aufruf:
    python strava_to_tiles.py export_12345.zip
    python strava_to_tiles.py export_ordner/ weitere.gpx --bbox 47.2,5.8,55.1,15.1

Liest GPX, TCX und FIT (auch .gz) und schreibt:
    ../garmin/resources-tiles/tiles.xml + c_<cx>_<cy>.json   (Bitmaps je 64x64-Kachelblock)
    ../garmin/source/TileIndex.mc                           (Zuordnung Block -> Ressource)

Bereits verarbeitete Aktivitaeten merkt sich das Skript in ../strava-cache.json.gz.
Beim naechsten Export werden nur noch neue Aktivitaeten gelesen (--full liest alles neu).
"""
import argparse
import csv
import gzip
import io
import json
import math
import os
import sys
import zipfile
import xml.etree.ElementTree as ET
from collections import defaultdict
from pathlib import Path

ZOOM = 17
N = 1 << ZOOM
CHUNK_SHIFT = 6          # 64x64 Kacheln pro Block (= Zoom-11-Kachel)
CHUNK_KEY_MULT = 2048    # muss zu TileStore.mc passen
MAX_RESOURCES = 240      # Grenze aelterer Geraete: 254 jsonData-Eintraege
SUFFIXES = (".gpx", ".tcx", ".fit")


# ---------------------------------------------------------------- Kachelmathe
def tile_xy(lat, lon):
    lat_r = math.radians(lat)
    x = (lon + 180.0) / 360.0 * N
    y = (1.0 - math.asinh(math.tan(lat_r)) / math.pi) / 2.0 * N
    return x, y


def haversine_m(lat1, lon1, lat2, lon2):
    r = 6371000.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp, dl = p2 - p1, math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(math.sqrt(a))


def add_track(points, tiles, max_gap_m, bbox):
    """Fuegt alle Kacheln eines Tracks hinzu; Luecken bis max_gap_m werden linear aufgefuellt."""
    prev = None
    for lat, lon in points:
        if lat is None or lon is None or abs(lat) > 85 or abs(lon) > 180:
            prev = None
            continue
        if bbox and not (bbox[0] <= lat <= bbox[2] and bbox[1] <= lon <= bbox[3]):
            prev = None
            continue
        fx, fy = tile_xy(lat, lon)
        tiles.add((int(fx), int(fy)))
        if prev is not None:
            plat, plon, px, py = prev
            if haversine_m(plat, plon, lat, lon) <= max_gap_m:
                steps = int(max(abs(fx - px), abs(fy - py)) * 4)
                for i in range(1, steps):
                    t = i / steps
                    tiles.add((int(px + (fx - px) * t), int(py + (fy - py) * t)))
        prev = (lat, lon, fx, fy)


# ---------------------------------------------------------------- Parser
def _local(tag):
    return tag.rsplit("}", 1)[-1]


def parse_gpx(data):
    root = ET.fromstring(data.lstrip())
    for el in root.iter():
        if _local(el.tag) in ("trkpt", "rtept"):
            yield float(el.get("lat")), float(el.get("lon"))


def parse_tcx(data):
    root = ET.fromstring(data.lstrip())
    for el in root.iter():
        if _local(el.tag) == "Position":
            lat = lon = None
            for c in el:
                if _local(c.tag) == "LatitudeDegrees":
                    lat = float(c.text)
                elif _local(c.tag) == "LongitudeDegrees":
                    lon = float(c.text)
            yield lat, lon


def parse_fit(data):
    try:
        import fitdecode
    except ImportError:
        sys.exit("FIT-Dateien gefunden: bitte zuerst 'python -m pip install fitdecode' ausfuehren.")
    semi = 180.0 / (1 << 31)
    with fitdecode.FitReader(io.BytesIO(data), check_crc=fitdecode.CrcCheck.DISABLED,
                             error_handling=fitdecode.ErrorHandling.IGNORE) as fr:
        for frame in fr:
            if frame.frame_type != fitdecode.FIT_FRAME_DATA or frame.name != "record":
                continue
            if not (frame.has_field("position_lat") and frame.has_field("position_long")):
                continue
            lat, lon = frame.get_value("position_lat"), frame.get_value("position_long")
            if lat is None or lon is None:
                continue
            yield lat * semi, lon * semi


def parse_file(name, data):
    lname = name.lower()
    if lname.endswith(".gz"):
        data = gzip.decompress(data)
        lname = lname[:-3]
    if lname.endswith(".gpx"):
        return list(parse_gpx(data))
    if lname.endswith(".tcx"):
        return list(parse_tcx(data))
    if lname.endswith(".fit"):
        return list(parse_fit(data))
    return []


def is_track(name):
    n = name.lower()
    if n.endswith(".gz"):
        n = n[:-3]
    return n.endswith(SUFFIXES)


def in_bbox(tile, bbox):
    """Liegt die Kachel (Mittelpunkt) in bbox = (minLat, minLon, maxLat, maxLon)?"""
    x, y = tile[0] + 0.5, tile[1] + 0.5
    lon = x / N * 360 - 180
    lat = math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * y / N))))
    return bbox[0] <= lat <= bbox[2] and bbox[1] <= lon <= bbox[3]


# ---------------------------------------------------------------- Cache
CACHE_VERSION = 1


def load_cache(path, settings):
    """Liefert (erledigte Aktivitaeten, Kacheln) oder leere Mengen, wenn der Cache fehlt
    oder mit anderen Einstellungen erstellt wurde."""
    if not path.exists():
        return set(), set()
    try:
        with gzip.open(path, "rt", encoding="utf-8") as f:
            c = json.load(f)
    except (OSError, ValueError) as e:
        print(f"Cache {path} unlesbar ({e}), lese alles neu.")
        return set(), set()
    if c.get("version") != CACHE_VERSION or c.get("settings") != settings:
        print(f"Cache {path} wurde mit anderen Einstellungen erstellt, lese alles neu.")
        return set(), set()
    t = c["tiles"]
    return set(c["done"]), set(zip(t[0::2], t[1::2]))


def save_cache(path, settings, done, tiles):
    flat = [v for xy in sorted(tiles) for v in xy]
    tmp = path.with_name(path.name + ".tmp")
    with gzip.open(tmp, "wt", encoding="utf-8") as f:
        json.dump({"version": CACHE_VERSION, "settings": settings,
                   "done": sorted(done), "tiles": flat}, f, separators=(",", ":"))
    os.replace(tmp, path)


def activity_key(name, size):
    """Strava benennt Dateien nach der Aktivitaets-ID; die Groesse trennt gleichnamige Einzeldateien."""
    return f"{os.path.basename(name).lower()}:{size}"


# ---------------------------------------------------------------- Eingaben
def read_excluded(csv_bytes, exclude_types):
    """Dateinamen von Aktivitaeten mit ausgeschlossenem Typ (aus activities.csv)."""
    if not exclude_types:
        return set()
    out = set()
    reader = csv.DictReader(io.StringIO(csv_bytes.decode("utf-8-sig", "replace")))
    for row in reader:
        typ = (row.get("Activity Type") or row.get("Aktivitätsart") or "").strip().lower()
        fn = (row.get("Filename") or row.get("Dateiname") or "").strip()
        if fn and typ in exclude_types:
            out.add(os.path.basename(fn).lower())
    return out


def iter_inputs(paths, exclude_types):
    for p in paths:
        p = Path(p)
        if p.is_file() and p.suffix.lower() == ".zip":
            with zipfile.ZipFile(p) as z:
                names = z.namelist()
                excl = set()
                csvs = [n for n in names if n.lower().endswith("activities.csv")]
                if csvs:
                    excl = read_excluded(z.read(csvs[0]), exclude_types)
                for n in names:
                    if is_track(n) and os.path.basename(n).lower() not in excl:
                        yield n, activity_key(n, z.getinfo(n).file_size), (lambda n=n, z=z: z.read(n))
        elif p.is_dir():
            excl = set()
            csvf = next(p.rglob("activities.csv"), None)
            if csvf:
                excl = read_excluded(csvf.read_bytes(), exclude_types)
            for f in sorted(p.rglob("*")):
                if f.is_file() and is_track(f.name) and f.name.lower() not in excl:
                    yield str(f), activity_key(f.name, f.stat().st_size), f.read_bytes
        elif p.is_file() and is_track(p.name):
            yield str(p), activity_key(p.name, p.stat().st_size), p.read_bytes
        else:
            print(f"Uebersprungen (unbekannt): {p}", file=sys.stderr)


# ---------------------------------------------------------------- Umschlossene Flaeche
def compute_core_area(tiles):
    """Groesste 4-zusammenhaengende Flaeche aus Kacheln, deren 4 Nachbarn (N/O/S/W) alle besucht sind."""
    inner = {(x, y) for x, y in tiles
             if (x + 1, y) in tiles and (x - 1, y) in tiles and (x, y + 1) in tiles and (x, y - 1) in tiles}
    best, seen = set(), set()
    for start in inner:
        if start in seen:
            continue
        comp, stack = set(), [start]
        seen.add(start)
        while stack:
            x, y = stack.pop()
            comp.add((x, y))
            for n in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
                if n in inner and n not in seen:
                    seen.add(n)
                    stack.append(n)
        if len(comp) > len(best):
            best = comp
    return best


# ---------------------------------------------------------------- Ausgabe
def to_int32(v):
    return v - (1 << 32) if v >= (1 << 31) else v


def write_garmin(tiles, yard, garmin_dir):
    """Pro Block: 128 Woerter besucht-Bitmap, bei Kacheln der umschlossenen Flaeche weitere 128 Woerter dafuer."""
    chunks = defaultdict(lambda: [0] * 128)
    for x, y in tiles:
        idx = (y & 63) * 64 + (x & 63)
        chunks[(x >> CHUNK_SHIFT, y >> CHUNK_SHIFT)][idx >> 5] |= 1 << (idx & 31)
    for x, y in yard:
        words = chunks[(x >> CHUNK_SHIFT, y >> CHUNK_SHIFT)]
        if len(words) == 128:
            words.extend([0] * 128)
        idx = (y & 63) * 64 + (x & 63)
        words[128 + (idx >> 5)] |= 1 << (idx & 31)

    # Standardwerte fuer Kopfzeilenfelder (Geschwindigkeit/Distanz) und Randabstand (5 m);
    # build.ps1 -Left/-Right/-Margin ueberschreibt sie
    fc = garmin_dir / "source" / "FieldChoice.mc"
    if not fc.exists() or "MARGIN_M" not in fc.read_text(encoding="utf-8"):
        fc.write_text("module FieldChoice {\n    const LEFT = 1;\n    const RIGHT = 3;\n"
                      "    const MARGIN_M = 5.0d;\n}\n", encoding="utf-8")

    res_dir = garmin_dir / "resources-tiles"
    res_dir.mkdir(parents=True, exist_ok=True)
    for old in list(res_dir.glob("c_*.json")) + list(res_dir.glob("g_*.json")):
        old.unlink()

    # Aeltere Geraete (Connect IQ 3.x) erlauben hoechstens 254 jsonData-Ressourcen.
    # Deshalb werden je PER aufeinanderfolgende Bloecke (sortiert nach Schluessel, also
    # raeumlich benachbart) in eine Ressource gepackt: [[Block], [Block], ...].
    # tileKeys.json = {"p": PER, "k": [sortierte Blockschluessel]}; das Geraet sucht binaer
    # in k und findet die Ressource ids()[i / p] mit dem Block an Position i % p.
    items = sorted(chunks.items())
    per = max(1, -(-len(items) // MAX_RESOURCES))
    keys = [cx * CHUNK_KEY_MULT + cy for (cx, cy), _ in items]
    xml = ["<resources>", '    <jsonData id="tileKeys" filename="tileKeys.json"/>']
    ids = []
    for g in range(0, len(items), per):
        rid = f"g_{g // per}"
        body = ",".join("[" + ",".join(str(to_int32(w)) for w in words) + "]"
                        for _, words in items[g:g + per])
        (res_dir / f"{rid}.json").write_text("[" + body + "]", encoding="ascii")
        xml.append(f'    <jsonData id="{rid}" filename="{rid}.json"/>')
        ids.append(f"Rez.JsonData.{rid}")
    xml.append("</resources>")
    (res_dir / "tileKeys.json").write_text(
        '{"p":' + str(per) + ',"k":[' + ",".join(map(str, keys)) + "]}", encoding="ascii")

    mc = [
        "// AUTOMATISCH ERZEUGT von converter/strava_to_tiles.py - nicht von Hand aendern.",
        "import Toybox.Lang;",
        "",
        "module TileIndex {",
        "    // Ressourcen-IDs; Ressource i enthaelt die Bloecke k[i*p .. i*p+p-1] aus tileKeys.json",
        "    function ids() as Array {",
        "        return [",
    ]
    for i in range(0, len(ids), 4):
        mc.append("            " + ", ".join(ids[i:i + 4]) + ",")
    mc += ["        ];", "    }", "}", ""]

    (res_dir / "tiles.xml").write_text("\n".join(xml) + "\n", encoding="utf-8")
    (garmin_dir / "source" / "TileIndex.mc").write_text("\n".join(mc), encoding="utf-8")
    return len(chunks)


def main():
    here = Path(__file__).resolve().parent
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("inputs", nargs="+", help="Strava-Export (.zip oder entpackter Ordner) und/oder GPX/TCX/FIT-Dateien")
    ap.add_argument("--garmin", default=str(here.parent / "garmin"), help="Garmin-Projektordner")
    ap.add_argument("--bbox", help="Nur Region: minLat,minLon,maxLat,maxLon (spart Speicher auf dem Edge)")
    ap.add_argument("--max-gap-m", type=float, default=1000.0,
                    help="GPS-Luecken bis zu dieser Laenge werden aufgefuellt (Standard 1000 m)")
    ap.add_argument("--exclude-types", default="",
                    help="Aktivitaetstypen aus activities.csv ignorieren, z.B. 'Virtual Ride,Ski'")
    ap.add_argument("--tiles-csv", help="Zusaetzlich alle Kacheln als CSV (x,y) speichern")
    ap.add_argument("--cache", default=str(here.parent / "strava-cache.json.gz"),
                    help="Merkt sich verarbeitete Aktivitaeten, damit spaeter nur neue gelesen werden")
    ap.add_argument("--full", action="store_true", help="Cache ignorieren und alle Aktivitaeten neu lesen")
    args = ap.parse_args()

    bbox = tuple(float(v) for v in args.bbox.split(",")) if args.bbox else None
    excl = {t.strip().lower() for t in args.exclude_types.split(",") if t.strip()}

    tiles = set()
    # Fruehere Ergebnisse (--tiles-csv) koennen direkt wieder eingelesen werden
    csv_inputs = [p for p in args.inputs if p.lower().endswith(".csv")]
    for p in csv_inputs:
        n_before = len(tiles)
        with open(p, newline="") as f:
            for row in csv.DictReader(f):
                tiles.add((int(row["x"]), int(row["y"])))
        print(f"{p}: {len(tiles) - n_before} Kacheln uebernommen.")
    track_inputs = [p for p in args.inputs if p not in csv_inputs]

    if track_inputs:
        # Die bbox wird erst am Ende angewendet, damit der Cache fuer jede bbox passt.
        cache = Path(args.cache)
        settings = {"max_gap_m": args.max_gap_m, "exclude_types": sorted(excl)}
        done, track_tiles = (set(), set()) if args.full else load_cache(cache, settings)
        if done:
            print(f"Cache: {len(done)} Aktivitaeten mit {len(track_tiles)} Kacheln schon bekannt.")
        files = errors = skipped = 0
        for name, key, read in iter_inputs(track_inputs, excl):
            if key in done:
                skipped += 1
                continue
            try:
                pts = parse_file(name, read())
            except Exception as e:  # kaputte Einzeldatei soll nicht alles abbrechen
                errors += 1
                print(f"  Fehler in {name}: {e}", file=sys.stderr)
                continue
            if pts:
                add_track(pts, track_tiles, args.max_gap_m, None)
            done.add(key)
            files += 1
            if files % 100 == 0:
                print(f"  {files} neue Aktivitaeten gelesen, {len(track_tiles)} Kacheln ...")
        print(f"{files} neue Aktivitaeten gelesen ({errors} Fehler, {skipped} schon bekannt), "
              f"{len(track_tiles)} Kacheln aus Aktivitaeten.")
        save_cache(cache, settings, done, track_tiles)
        tiles |= track_tiles

    if bbox:
        tiles = {t for t in tiles if in_bbox(t, bbox)}
    print(f"{len(tiles)} Kacheln besucht.")
    if args.tiles_csv:
        with open(args.tiles_csv, "w", newline="") as f:
            w = csv.writer(f)
            w.writerow(["x", "y"])
            w.writerows(sorted(tiles))
    yard = compute_core_area(tiles)
    print(f"Groesste umschlossene Flaeche: {len(yard)} Kacheln.")
    n_chunks = write_garmin(tiles, yard, Path(args.garmin))
    print(f"{n_chunks} Bloecke nach {args.garmin} geschrieben. Jetzt die Garmin-App neu bauen.")
    if n_chunks > 1500:
        print("Hinweis: sehr viele Bloecke. Falls das Datenfeld auf dem Edge abstuerzt, mit --bbox einschraenken.")


if __name__ == "__main__":
    main()
