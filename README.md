# GroundHoppies – Datenpaket

Dieses Repository erzeugt **zweimal täglich** das Datenpaket der App GroundHoppies: alle Spielpläne,
Ergebnisse, Tabellen und Fakten aus freien Quellen, zusammengefasst in einer ZIP-Datei auf GitHub Pages.

| Datei | Inhalt |
|---|---|
| `daten/datenpaket.zip` | Das Paket für die App |
| `daten/info.json` | Erstellungszeit – die App prüft damit, ob es etwas Neues gibt |
| `daten/bericht.json` | Prüfbericht: je Liga Quelle, Aktualität, Warnungen |
| `bericht.html` | Der Prüfbericht zum Ansehen im Browser |

## Quellen

| Quelle | Wofür |
|---|---|
| OpenLigaDB | 1.–3. Liga, Regionalligen, DFB-Pokal, Europapokale, Frauen, Premier League, Eredivisie |
| FuPa (Kalender je Mannschaft) | Regional- und Oberligen, Landespokale |
| fixturedownload.com | Große europäische Ligen, MLS, A-League, Europapokale |
| football-data.co.uk | Ergebnisse von 34 Ligen (Gegenprobe und Ersatz) |
| football-data.org | Optional mit kostenlosem Schlüssel: 9 große Ligen mit festgelegten Anstoßzeiten |
| fixtur.es (Kalender je Liga) | 38 Ligen ohne andere Quelle (u. a. Tschechien, Kroatien, Ungarn, Serbien, 2. Ligen in PT/NL/PL/TR/BR), Gegenprobe für rund 20 weitere |
| fotball.no (Kalender je Mannschaft) | Norwegen, OBOS-ligaen |
| openfootball | Ersatz (wird kaum noch gepflegt) |
| Wikipedia / Wikidata | Tabellen, Kreuztabellen, Pokale, Vereine, Stadien |
| OpenStreetMap (Nominatim) | Position fehlender Stadien und Spielorte (unter Linux statt Apple Karten) |

Für jede Liga gewinnt die Quelle mit dem **neuesten Ergebnis** (Frischeprüfung); die anderen ergänzen fehlende
Ergebnisse und Spiele. Liefert eine Quelle einmal nichts, bleibt der letzte Stand erhalten.

## Einrichtung (einmalig)

1. **Repository anlegen:** auf github.com → „New repository“ → Name `Hoppies` → **Public** → „Create repository“.
2. **Dateien hochladen:** im Terminal im Ordner `Datenpaket-Generator`:
   ```sh
   git init -b main
   git add .
   git commit -m "Datenpaket-Generator"
   git remote add origin https://github.com/BENUTZERNAME/Hoppies.git
   git push -u origin main
   ```
3. **Pages einschalten:** Repository → *Settings* → *Pages* → bei „Source“ **GitHub Actions** wählen.
4. **Schreibrecht für den Ablauf:** *Settings* → *Actions* → *General* → ganz unten „Workflow permissions“ →
   **Read and write permissions** → *Save*.
5. **Kontakt-Adresse (geheim):** *Settings* → *Secrets and variables* → *Actions* → *New repository secret* →
   Name `DATENPAKET_KONTAKT`, Wert: deine Support-E-Mail-Adresse. Wikipedia verlangt bei automatischen Abrufen
   eine Kontaktmöglichkeit; als Secret steht sie nicht öffentlich im Code.
6. *(Optional)* **football-data.org:** kostenlos registrieren auf football-data.org, den Schlüssel aus der E-Mail unter
   *Settings* → *Secrets and variables* → *Actions* → *New repository secret* als `FOOTBALL_DATA_ORG_KEY` eintragen.
7. **Erster Lauf:** Reiter *Actions* → „Datenpaket“ → *Run workflow*. Läuft auf einem kostenlosen Ubuntu-Rechner;
   beim ersten Mal etwa 20–30 Minuten, danach etwa 10. Schlägt ein Lauf fehl, steht der Grund oben im Lauf als Hinweis.
8. Danach ist das Paket unter `https://BENUTZERNAME.github.io/Hoppies/daten/datenpaket.zip` erreichbar.

## Aktualisieren nach Änderungen an der App

Die Datenleser stammen aus der App. Nach Änderungen dort auf dem Mac:

```sh
./app-dateien-kopieren.sh
git add . && git commit -m "Leser aktualisiert" && git push
```

## Lokal testen

```sh
./erzeugen.sh ausgabe
```

Prüfen, ob der Generator auch unter Linux baut (mit der Swift-Toolchain von swift.org und dem „Static Linux SDK“):

```sh
~/Library/Developer/Toolchains/swift-6.4.4-RELEASE.xctoolchain/usr/bin/swift build --scratch-path .build-linux \
  --swift-sdk swift-6.4.4-RELEASE_static-linux-0.1.0 --triple x86_64-swift-linux-musl
```

Linux-Besonderheiten stehen in `Sources/Datenpaket/Linux/` (Ersatz für Apple Karten und das Entpacken);
das Kopierskript passt die App-Dateien beim Kopieren an (Internet-Modul, Ressourcen).
