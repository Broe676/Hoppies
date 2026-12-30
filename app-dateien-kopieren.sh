#!/bin/zsh
# Kopiert die Datenleser der App (Spielpläne, Tabellen, Fakten, Vereine) in das Generator-Paket.
# Nur diese Dateien landen im öffentlichen Daten-Repository – Ansichten, Besuche, Statistik usw. bleiben privat.
#
# Aufruf (auf dem Mac, im Ordner Datenpaket-Generator):  ./app-dateien-kopieren.sh
set -e
cd "$(dirname "$0")"
APP="../GroundHoppies"
ZIEL="Sources/Datenpaket/App"
RES="Sources/Datenpaket/Ressourcen"

DATEIEN=(
  AppKennung Datenpaket Fernsteuerung FuPa Hintergrund Kreuztabelle Liga LigaFakten LigaQuelle
  LigaTabelle Ligaphase LigaphaseKorrektur LigenAktualisierung NamensAbgleich Nationalteams Pokal
  Quellenwaechter Spiel SpielplanCSV SpielplanDienst "SpielplanDienst+FixtureDownload"
  "SpielplanDienst+OpenLigaDB" "SpielplanDienst+Openfootball" "SpielplanDienst+FootballDataCoUk"
  "SpielplanDienst+FootballDataOrg" "SpielplanDienst+Kalender" Frischepruefung Systemmeldungen Turnier Verein VereinsDaten
  Vereinsverzeichnis WikipediaPokal WikipediaSpeicher ZipLeser ZipSchreiber Pruefbericht Vorschlag StadionErgaenzung Spielort
)

rm -rf "$ZIEL" "$RES"
mkdir -p "$ZIEL" "$RES"
for d in "${DATEIEN[@]}"; do
  cp "$APP/Models/$d.swift" "$ZIEL/"
done
# Kontakt-Adresse nicht öffentlich ins Repository: im Generator kommt sie aus dem GitHub-Secret DATENPAKET_KONTAKT
sed -i '' -E 's/static let kontakt = ".*"/static let kontakt = ProcessInfo.processInfo.environment["DATENPAKET_KONTAKT"] ?? ""/' "$ZIEL/AppKennung.swift"
if grep -qE "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}" "$ZIEL/AppKennung.swift"; then echo "FEHLER: E-Mail-Adresse noch in AppKennung.swift"; exit 1; fi

# Für Linux (GitHub-Rechner mit Ubuntu) anpassen – auf dem Mac ändert sich dadurch nichts:
#  • Internet-Abrufe (URLSession) liegen unter Linux im Modul FoundationNetworking
#  • Apple Karten gibt es unter Linux nicht – dort springt der Ersatz in Sources/Datenpaket/Linux ein (OpenStreetMap)
#  • Eingebaute Dateien kommen aus dem Ressourcen-Bündel des Programms (Bundle.module) statt aus der App
for f in "$ZIEL"/*.swift; do
  perl -0pi -e 's/^import Foundation\n/import Foundation\n#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif\n/m;
                s/^import (MapKit|CoreLocation)\n/#if canImport($1)\nimport $1\n#endif\n/mg;
                s/Bundle\.main\.urls\(forResourcesWithExtension: ("[^"]+"), subdirectory: nil\)/GeneratorRessourcen.urls(endung: $1)/g;
                s/Bundle\.main\.url\(/Bundle.module.url(/g' "$f"
done
cp "$APP/Resources/Vereinsverzeichnis.json" "$RES/"
cp "$APP/Resources/Spielplaene/"*.csv "$RES/" 2>/dev/null || true
# Support-Webseite und Steuerdatei (werden mit dem Paket auf GitHub Pages veröffentlicht)
if [ -d "../webseite" ]; then
  rm -rf webseite
  cp -R ../webseite webseite
fi
echo "Kopiert: ${#DATEIEN[@]} Dateien nach $ZIEL, Ressourcen nach $RES, Webseite nach webseite/"
