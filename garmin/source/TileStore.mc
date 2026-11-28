import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

// Verwaltet OSM-Kacheln (Zoom 17) in Bloecken zu 64x64 (= Zoom 11).
// Eine Bitmap hat 128 32-Bit-Zahlen (4096 Bits).
//  - Basis: aus dem Strava-Export, als JSON-Ressource (nur lesen).
//           Woerter 0..127 = besucht, optional 128..255 = gehoert zur umschlossenen Flaeche
//  - Neu:   auf dem Edge erfahren, im Application.Storage gespeichert (128 Woerter)
//  - Fahrt: diese Fahrt, nur im Speicher. Woerter 0..127 = schon besucht gewesen, 128..255 = neu
class TileStore {
    const KEY_MULT = 2048;          // muss zu converter/strava_to_tiles.py passen
    const NEW_PREFIX = 10000000;    // Storage-Schluessel: NEW_PREFIX + Blockschluessel

    // Zustaende fuer die Anzeige
    const ST_OPEN = 0;
    const ST_VISITED = 1;
    const ST_YARD = 2;
    const ST_RIDE_OLD = 3;
    const ST_RIDE_NEW = 4;

    var _keys;           // sortierte Blockschluessel (aus tileKeys.json)
    var _ids;            // Ressourcen-IDs, gleiche Reihenfolge wie _keys
    var _base = {};      // Blockschluessel -> Array oder null (Cache)
    var _new = {};       // Blockschluessel -> Array oder null (Cache)
    var _dirty = {};     // Blockschluessel -> true
    var _ride = {};      // Blockschluessel -> Array(256)

    function initialize() {
        _keys = WatchUi.loadResource(Rez.JsonData.tileKeys);
        _ids = TileIndex.ids();
    }

    // Binaersuche nach dem Blockschluessel; Ressourcen-ID oder null
    hidden function findId(key) {
        var lo = 0;
        var hi = _keys.size() - 1;
        while (lo <= hi) {
            var mid = (lo + hi) / 2;
            var k = _keys[mid];
            if (k == key) {
                return _ids[mid];
            } else if (k < key) {
                lo = mid + 1;
            } else {
                hi = mid - 1;
            }
        }
        return null;
    }

    function chunkKey(cx, cy) {
        return cx * KEY_MULT + cy;
    }

    hidden function baseChunk(key) {
        if (_base.hasKey(key)) {
            return _base[key];
        }
        var arr = null;
        var rid = findId(key);
        if (rid != null) {
            arr = WatchUi.loadResource(rid);
        }
        _base[key] = arr;
        return arr;
    }

    hidden function zeros(n) {
        var arr = new [n];
        for (var i = 0; i < n; i++) {
            arr[i] = 0;
        }
        return arr;
    }

    hidden function newChunk(key, create) {
        var arr = null;
        if (_new.hasKey(key)) {
            arr = _new[key];
        } else {
            arr = Application.Storage.getValue(NEW_PREFIX + key);
            _new[key] = arr;
        }
        if (arr == null && create) {
            arr = zeros(128);
            _new[key] = arr;
        }
        return arr;
    }

    hidden function rideChunk(key, create) {
        var arr = _ride[key];
        if (arr == null && create) {
            arr = zeros(256);
            _ride[key] = arr;
        }
        return arr;
    }

    // Bit idx (0..4095) ab Wort-Offset off
    hidden function bitSet(arr, off, idx) {
        if (arr == null || arr.size() < off + 128) {
            return false;
        }
        return ((arr[off + (idx >> 5)] >> (idx & 31)) & 1) == 1;
    }

    hidden function setBit(arr, off, idx) {
        var w = off + (idx >> 5);
        arr[w] = arr[w] | (1 << (idx & 31));
    }

    function isVisited(tx, ty) {
        var key = chunkKey(tx >> 6, ty >> 6);
        var idx = (ty & 63) * 64 + (tx & 63);
        return bitSet(baseChunk(key), 0, idx) || bitSet(newChunk(key, false), 0, idx);
    }

    function state(tx, ty) {
        var key = chunkKey(tx >> 6, ty >> 6);
        var idx = (ty & 63) * 64 + (tx & 63);
        var ride = _ride[key];
        if (ride != null) {
            if (bitSet(ride, 128, idx)) { return ST_RIDE_NEW; }
            if (bitSet(ride, 0, idx)) { return ST_RIDE_OLD; }
        }
        var base = baseChunk(key);
        if (bitSet(base, 128, idx)) { return ST_YARD; }
        if (bitSet(base, 0, idx) || bitSet(newChunk(key, false), 0, idx)) { return ST_VISITED; }
        return ST_OPEN;
    }

    // Markiert eine befahrene Kachel; true, wenn sie neu war.
    function markVisited(tx, ty) {
        var key = chunkKey(tx >> 6, ty >> 6);
        var idx = (ty & 63) * 64 + (tx & 63);
        var ride = rideChunk(key, true);
        if (bitSet(ride, 0, idx) || bitSet(ride, 128, idx)) {
            return false;   // in dieser Fahrt schon erfasst
        }
        if (isVisited(tx, ty)) {
            setBit(ride, 0, idx);
            return false;
        }
        setBit(ride, 128, idx);
        setBit(newChunk(key, true), 0, idx);
        _dirty[key] = true;
        return true;
    }

    function save() {
        var keys = _dirty.keys();
        for (var i = 0; i < keys.size(); i++) {
            Application.Storage.setValue(NEW_PREFIX + keys[i], _new[keys[i]]);
        }
        _dirty = {};
    }

    function clearRide() {
        _ride = {};
    }

    // Wirft Basis-/Neu-Bloecke aus dem Speicher, die weiter als 1 Block entfernt sind.
    // Fahrt-Bloecke bleiben, damit die Spur beim Zurueckfahren sichtbar ist.
    function prune(cx, cy) {
        pruneDict(_base, cx, cy, false);
        pruneDict(_new, cx, cy, true);
    }

    hidden function pruneDict(dict, cx, cy, keepDirty) {
        var keys = dict.keys();
        for (var i = 0; i < keys.size(); i++) {
            var k = keys[i];
            var kx = k / KEY_MULT;
            var ky = k % KEY_MULT;
            var far = (kx - cx).abs() > 1 || (ky - cy).abs() > 1;
            if (far && !(keepDirty && _dirty.hasKey(k))) {
                dict.remove(k);
            }
        }
    }
}
