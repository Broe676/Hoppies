#!/bin/bash
# Erzeugt das Datenpaket: baut das Programm, startet den kompletten Abgleich und packt die ZIP.
#
#   ./erzeugen.sh <Ausgabeordner> [Adresse des bisherigen Pakets]
#
# Ergebnis im Ausgabeordner:
#   datenpaket.zip  – das Paket für die App
#   info.json       – Version und Erstellungszeit (die App prüft damit schnell, ob es etwas Neues gibt)
#   bericht.json    – Prüfbericht (auch in der ZIP)
set -e
cd "$(dirname "$0")"
AUSGABE="${1:?Ausgabeordner fehlt}"
VORHER="${2:-}"
AUSGABE="$(mkdir -p "$AUSGABE" && cd "$AUSGABE" && pwd)"

swift build -c release
BIN="$(swift build -c release --show-bin-path)"
# Eingebaute Dateien (Vereinsverzeichnis, CSV-Spielpläne) liegen im Ressourcen-Bündel neben dem Programm

# Eigenes Benutzerverzeichnis „zustand/“: Einstellungen und Zwischenspeicher des Programms landen nicht in den
# echten Ordnern dieses Rechners. GitHub bewahrt den Ordner zwischen den Läufen auf – so werden einmalige Arbeiten
# (Ligen-Prüfung einmal pro Woche, Stadionsuche je Verein einmal pro Saison) nicht bei jedem Lauf wiederholt.
ZUSTAND="$(pwd)/zustand"
mkdir -p "$ZUSTAND"
ARBEIT="$(mktemp -d)"
INHALT="$ARBEIT/paket"
# Mac: CFFIXED_USER_HOME, Linux: HOME (dort liegen Einstellungen unter ~/.config, Zwischenspeicher unter ~/.cache)
CFFIXED_USER_HOME="$ZUSTAND" HOME="$ZUSTAND" "$BIN/Datenpaket" "$INHALT" $VORHER

rm -f "$AUSGABE/datenpaket.zip"
(cd "$INHALT" && zip -r -9 -q "$AUSGABE/datenpaket.zip" .)
cp "$INHALT/info.json" "$INHALT/bericht.json" "$AUSGABE/"
rm -rf "$ARBEIT"
ls -la "$AUSGABE"
