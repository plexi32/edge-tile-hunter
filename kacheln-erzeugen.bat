@echo off
rem Strava-Export einlesen und Kacheln erzeugen (Schritt 3 im README).
rem
rem Benutzung:
rem   - Doppelklick: nimmt die neueste export_*.zip aus dem Ordner Downloads
rem   - ZIP-Datei auf diese Datei ziehen: nimmt genau diese ZIP
rem   - In PowerShell/cmd: kacheln-erzeugen.bat "C:\Pfad\export_12345.zip" [weitere Zusaetze, z. B. --full]
setlocal
cd /d "%~dp0"

rem Kein Parameter oder nur Zusaetze (--...): neueste ZIP aus Downloads nehmen
set "ARG1=%~1"
if not defined ARG1 goto :findZip
if "%ARG1:~0,1%"=="-" goto :findZip
if not exist "%~1" (
    echo Datei nicht gefunden: "%~1"
    goto :end
)
rem %* enthaelt die ZIP und alle Zusaetze unveraendert (auch Kommas wie bei --bbox)
set "ZIP=%~1"
set "ZIPARG="
goto :run

:findZip
set "ZIP="
for /f "delims=" %%F in ('dir /b /o-d "%USERPROFILE%\Downloads\export_*.zip" 2^>nul') do (
    set "ZIP=%USERPROFILE%\Downloads\%%F"
    goto :foundZip
)
echo Keine export_*.zip in "%USERPROFILE%\Downloads" gefunden.
echo ZIP-Datei auf kacheln-erzeugen.bat ziehen oder den Pfad als Parameter angeben.
goto :end
:foundZip
set ZIPARG="%ZIP%"

:run
echo Lese "%ZIP%" ...
echo.
python converter\strava_to_tiles.py %ZIPARG% %* --tiles-csv kacheln.csv
if errorlevel 1 (
    echo.
    echo FEHLER beim Erzeugen der Kacheln.
) else (
    echo.
    echo Fertig. Jetzt die App bauen: powershell -ExecutionPolicy Bypass -File build.ps1
)

:end
echo.
pause
