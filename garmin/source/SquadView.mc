import Toybox.Activity;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Position;
import Toybox.System;
import Toybox.WatchUi;

class SquadView extends WatchUi.DataField {
    // Kachelgroesse: 30 px bei 246 px Bildschirmbreite (Edge 840), auf anderen Geraeten proportional
    const TILE_PX_REF = 30;
    const SCREEN_REF = 246;
    const N = 131072.0d;              // 2^17 Kacheln pro Achse
    const HEAD_ALPHA = 0.25d;         // Glaettung Richtungspfeil (kleiner = traeger)
    const HEAD_MIN_SPEED = 1.5d;      // m/s; darunter Richtung nicht nachfuehren

    // Farben je Zustand aus TileStore.state(): offen, besucht, umschlossene Flaeche, Fahrt (alt), Fahrt (neu)
    const COLORS = [null, 0xFFAA55, 0xCC5500, 0x2244FF, 0x55EE00];
    const COL_ME = 0xFF2200;          // eigene Position

    var _store;
    var _posX = null;                 // Position in Kachelkoordinaten (Bruchzahl)
    var _posY = null;
    var _hx = null;                   // geglaettete Richtung als Einheitsvektor
    var _hy = null;
    var _rideNew = 0;
    var _lastChunk = -1;
    var _gpsAcc = null;
    var _hasLoc = false;
    var _running = false;
    var _timerState = null;
    var _distOpen = null;             // m bis zur naechsten unbesuchten Nachbarkachel
    var _s = 30;                      // Pixel pro Kachel auf diesem Geraet
    var _fieldL = 1;                  // Auswahl Feld oben links/rechts (Nummern siehe build.ps1)
    var _fieldR = 3;
    var _valL = null;                 // fertiger Anzeigetext
    var _valR = null;
    var _pow = [null, null, null];   // letzte 3 Leistungswerte (compute ca. 1x pro Sekunde)

    function initialize() {
        DataField.initialize();
        _store = new TileStore();
        var sw = System.getDeviceSettings().screenWidth;
        _s = (sw * TILE_PX_REF + SCREEN_REF / 2) / SCREEN_REF;
        // Auswahl wird beim Bauen festgelegt (build.ps1 -Left/-Right -> source/FieldChoice.mc)
        _fieldL = FieldChoice.LEFT;
        _fieldR = FieldChoice.RIGHT;
    }

    function compute(info) {
        _pow = [_pow[1], _pow[2], info.currentPower];
        _valL = fieldText(_fieldL, info);
        _valR = fieldText(_fieldR, info);
        _gpsAcc = info.currentLocationAccuracy;
        _hasLoc = (info.currentLocation != null);
        if (!_hasLoc) {
            return;
        }
        if (_gpsAcc != null && _gpsAcc < Position.QUALITY_POOR) {
            return;
        }
        var deg = info.currentLocation.toDegrees();
        var lat = deg[0].toDouble();
        var lon = deg[1].toDouble();
        var latR = Math.toRadians(lat);
        _posX = (lon + 180.0d) / 360.0d * N;
        _posY = (1.0d - Math.ln(Math.tan(latR) + 1.0d / Math.cos(latR)) / Math.PI) / 2.0d * N;
        updateHeading(info);

        var tx = _posX.toNumber();
        var ty = _posY.toNumber();
        var ck = _store.chunkKey(tx >> 6, ty >> 6);
        if (ck != _lastChunk) {
            _store.prune(tx >> 6, ty >> 6);
            _lastChunk = ck;
        }

        // Erst zaehlen, wenn die Position mindestens MARGIN_M innerhalb der Kachel liegt
        // (wird beim Bauen festgelegt: build.ps1 -Margin -> source/FieldChoice.mc).
        // Kachelkante in Metern = Erdumfang * cos(Breite) / 2^17 (in beiden Achsen gleich).
        var tileM = 40075016.686d * Math.cos(latR) / N;
        var fx = _posX - tx;
        var fy = _posY - ty;
        var edge = fx;
        if (1.0d - fx < edge) { edge = 1.0d - fx; }
        if (fy < edge) { edge = fy; }
        if (1.0d - fy < edge) { edge = 1.0d - fy; }
        var inside = edge * tileM >= FieldChoice.MARGIN_M;

        _timerState = info.timerState;
        if (inside && (_running || _timerState == Activity.TIMER_STATE_ON)) {
            if (_store.markVisited(tx, ty)) {
                _rideNew++;
                save();   // jede neue Kachel sofort speichern (Absturz/Akku leer)
            }
        }

        _distOpen = nearestOpen(tx, ty, fx, fy, tileM);
    }

    // Richtung als Vektor tiefpassfiltern, damit der Pfeil nicht zappelt.
    hidden function updateHeading(info) {
        var h = info.currentHeading;
        if (h == null) {
            return;
        }
        var v = info.currentSpeed;
        if (_hx != null && v != null && v < HEAD_MIN_SPEED) {
            return;   // im Stand / sehr langsam ist die GPS-Richtung Rauschen
        }
        var sx = Math.sin(h);
        var sy = Math.cos(h);
        if (_hx == null) {
            _hx = sx;
            _hy = sy;
        } else {
            _hx = _hx + (sx - _hx) * HEAD_ALPHA;
            _hy = _hy + (sy - _hy) * HEAD_ALPHA;
        }
    }

    // Entfernung (m) zur naechsten der 8 Nachbarkacheln (auch diagonal), die noch nie
    // befahren wurde; null wenn keine. Diagonal = Abstand zur gemeinsamen Ecke.
    hidden function nearestOpen(tx, ty, fx, fy, tileM) {
        var best = null;
        for (var dy = -1; dy <= 1; dy++) {
            for (var dx = -1; dx <= 1; dx++) {
                if (dx == 0 && dy == 0) { continue; }
                if (_store.isVisited(tx + dx, ty + dy)) { continue; }
                var ex = (dx < 0) ? fx : ((dx > 0) ? 1.0d - fx : 0.0d);
                var ey = (dy < 0) ? fy : ((dy > 0) ? 1.0d - fy : 0.0d);
                var d = Math.sqrt(ex * ex + ey * ey) * tileM;
                if (best == null || d < best) { best = d; }
            }
        }
        return best;
    }

    // Anzeigetext fuer ein Eckfeld; null = Feld aus
    hidden function fieldText(f, info) {
        if (f == 0) {
            return null;
        }
        var ds = System.getDeviceSettings();
        var metric = ds.distanceUnits == System.UNIT_METRIC;
        var v = null;
        if (f == 1 || f == 2) {
            v = (f == 1) ? info.currentSpeed : info.averageSpeed;
            if (v == null) { return "--"; }
            return (metric ? v * 3.6 : v * 2.23694).format("%.1f") + (metric ? " km/h" : " mph");
        } else if (f == 3) {
            v = info.elapsedDistance;
            if (v == null) { return "--"; }
            return (metric ? v / 1000.0 : v / 1609.344).format("%.2f") + (metric ? " km" : " mi");
        } else if (f == 4) {
            v = info.timerTime;
            if (v == null) { return "--"; }
            var t = v / 1000;
            return (t / 3600).toString() + ":" + (t / 60 % 60).format("%02d") + ":" + (t % 60).format("%02d");
        } else if (f == 5) {
            var c = System.getClockTime();
            return c.hour.format("%02d") + ":" + c.min.format("%02d");
        } else if (f == 6 || f == 7) {
            v = (f == 6) ? info.altitude : info.totalAscent;
            if (v == null) { return "--"; }
            var m = ds.elevationUnits == System.UNIT_METRIC;
            return (m ? v : v * 3.28084).toNumber().toString() + (m ? " m" : " ft");
        } else if (f == 8) {
            v = info.currentHeartRate;
            return (v == null) ? "-- bpm" : v.toString() + " bpm";
        } else if (f == 9) {
            v = info.currentPower;
            return (v == null) ? "-- W" : v.toString() + " W";
        } else if (f == 11) {
            // 3-s-Durchschnitt; fehlende Werte werden ausgelassen
            var sum = 0;
            var n = 0;
            for (var i = 0; i < 3; i++) {
                if (_pow[i] != null) { sum += _pow[i]; n++; }
            }
            return (n == 0) ? "-- W" : ((sum + n / 2) / n).toString() + " W";
        } else if (f == 10) {
            v = info.currentCadence;
            return (v == null) ? "-- rpm" : v.toString() + " rpm";
        }
        return null;
    }

    function save() {
        _store.save();
    }

    // Eigene Timer-Verfolgung, falls info.timerState nicht geliefert wird
    function onTimerStart() { _running = true; }
    function onTimerResume() { _running = true; }
    function onTimerPause() { _running = false; save(); }
    function onTimerStop() { _running = false; save(); }
    function onTimerReset() {
        _running = false;
        save();
        _store.clearRide();
        _rideNew = 0;
    }

    hidden function distText() {
        if (_distOpen == null) {
            return "  -- m";   // keine unbesuchte Nachbarkachel
        }
        return "  " + _distOpen.toNumber().toString() + " m";
    }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var bg = getBackgroundColor();
        var dark = (bg == Graphics.COLOR_BLACK);
        var fg = dark ? Graphics.COLOR_WHITE : Graphics.COLOR_BLACK;
        var grid = dark ? 0x444444 : 0xBBBBBB;

        dc.setColor(fg, bg);
        dc.clear();

        if (_posX == null) {
            var msg = _hasLoc ? "GPS zu ungenau" : "Warte auf GPS";
            var q = (_gpsAcc == null) ? "-" : _gpsAcc.toString();
            dc.drawText(w / 2, h / 2, Graphics.FONT_MEDIUM, msg + "\n(Qualitaet " + q + ")",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        // Kleines Feld: nur die Zahl (+ Entfernung)
        if (h < 3 * _s || w < 3 * _s) {
            dc.drawText(w / 2, h / 2, Graphics.FONT_LARGE, "+" + _rideNew.toString() + distText(),
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }

        var s = _s;
        var cx = w / 2.0d;
        var cy = h / 2.0d;
        var x0 = (_posX - cx / s).toNumber() - 1;
        var x1 = (_posX + cx / s).toNumber() + 1;
        var y0 = (_posY - cy / s).toNumber() - 1;
        var y1 = (_posY + cy / s).toNumber() + 1;

        for (var ty = y0; ty <= y1; ty++) {
            var sy = (cy + (ty - _posY) * s).toNumber();
            for (var tx = x0; tx <= x1; tx++) {
                var sx = (cx + (tx - _posX) * s).toNumber();
                var st = _store.state(tx, ty);
                if (st > 0) {
                    dc.setColor(COLORS[st], Graphics.COLOR_TRANSPARENT);
                    dc.fillRectangle(sx, sy, s, s);
                }
                dc.setColor(grid, Graphics.COLOR_TRANSPARENT);
                dc.drawRectangle(sx, sy, s + 1, s + 1);
            }
        }

        drawMarker(dc, cx.toNumber(), cy.toNumber(), fg);

        // Kopfzeile mit vier Feldern: Wert links | neu | Entfernung | Wert rechts.
        // Schrift wird kleiner, bis alles in eine Zeile passt.
        var counting = _running || _timerState == Activity.TIMER_STATE_ON;
        var neu = "neu: " + _rideNew.toString();
        var dist = distText().substring(2, null);
        var fonts = [Graphics.FONT_MEDIUM, Graphics.FONT_SMALL, Graphics.FONT_TINY, Graphics.FONT_XTINY];
        var texts = counting ? [neu] : [neu + " (Timer aus)", neu];
        var font = fonts[fonts.size() - 1];
        var ok = false;
        for (var t = 0; t < texts.size() && !ok; t++) {
            for (var k = 0; k < fonts.size() && !ok; k++) {
                var cells = [_valL, texts[t], dist, _valR];
                if (cellWidth(dc, cells, fonts[k]) <= w) {
                    font = fonts[k];
                    neu = texts[t];
                    ok = true;
                }
            }
        }
        var cells = [_valL, neu, dist, _valR];
        var widths = new [4];
        var used = 0;
        var n = 0;
        for (var c = 0; c < 4; c++) {
            widths[c] = (cells[c] == null) ? 0 : dc.getTextWidthInPixels(cells[c], font) + 8;
            used += widths[c];
            if (cells[c] != null) { n++; }
        }
        // Restplatz gleichmaessig auf die Felder verteilen
        var extra = (w - used) / n;
        var fh = dc.getFontHeight(font);
        var hh = fh + 2;
        dc.setColor(bg, bg);
        dc.fillRectangle(0, 0, w, hh);
        dc.setColor(fg, Graphics.COLOR_TRANSPARENT);
        dc.drawRectangle(0, 0, w, hh + 1);
        var x = 0;
        for (var c = 0; c < 4; c++) {
            if (cells[c] == null) { continue; }
            var cw = widths[c] + extra;
            if (x > 0) {
                dc.drawLine(x, 0, x, hh);
            }
            dc.drawText(x + cw / 2, 1, font, cells[c], Graphics.TEXT_JUSTIFY_CENTER);
            x += cw;
        }
    }

    // Benoetigte Breite der Kopfzeile in dieser Schrift
    hidden function cellWidth(dc, cells, font) {
        var sum = 0;
        for (var c = 0; c < cells.size(); c++) {
            if (cells[c] != null) {
                sum += dc.getTextWidthInPixels(cells[c], font) + 8;
            }
        }
        return sum;
    }

    hidden function drawMarker(dc, x, y, outline) {
        if (_hx == null) {
            dc.setColor(COL_ME, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(x, y, _s * 7 / 30);
            return;
        }
        var a = Math.atan2(_hx, _hy);
        var r = _s / 2.0d;
        var tip = [x + Math.sin(a) * r, y - Math.cos(a) * r];
        var left = [x + Math.sin(a + 2.5d) * r * 0.7d, y - Math.cos(a + 2.5d) * r * 0.7d];
        var right = [x + Math.sin(a - 2.5d) * r * 0.7d, y - Math.cos(a - 2.5d) * r * 0.7d];
        var pts = [
            [tip[0].toNumber(), tip[1].toNumber()],
            [left[0].toNumber(), left[1].toNumber()],
            [x, y],
            [right[0].toNumber(), right[1].toNumber()]
        ];
        // Pfeil in Vordergrundfarbe (schwarz/weiss), damit er auf allen Kachelfarben sichtbar bleibt
        dc.setColor(outline, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(pts);
        dc.setColor(COL_ME, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x, y, _s / 10);
    }
}
