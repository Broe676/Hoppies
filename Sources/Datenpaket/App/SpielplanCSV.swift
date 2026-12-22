import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Spielpläne selbst pflegen: eine CSV-Datei pro Liga.
/// Spalten: Spieltag; Datum; Uhrzeit; Heim; Gast; Ergebnis
/// – Datum z. B. "14.03.2027" oder "2027-03-14", Uhrzeit z. B. "14:00", Ergebnis z. B. "2:1" (leer = noch nicht gespielt).
enum SpielplanCSV {

    /// Ergebnis eines Imports
    struct Ergebnis {
        var spiele: [Spiel]
        /// Zeilen ohne Datum (z. B. noch nicht ausgefüllte Zeilen der Vorlage)
        var ohneDatum: Int
        /// Zeilen, die nicht gelesen werden konnten (Zeilennummer und Grund)
        var fehlerhaft: [String]
        /// Vereinsnamen, die nicht im Verzeichnis gefunden wurden (werden trotzdem übernommen)
        var unbekannteVereine: [String]
    }

    enum Fehler: LocalizedError {
        case nichtLesbar
        case keineKopfzeile

        var errorDescription: String? {
            switch self {
            case .nichtLesbar: String(localized: "Die Datei konnte nicht gelesen werden.")
            case .keineKopfzeile: String(localized: "In der ersten Zeile fehlen die Spalten „Heim“ und „Gast“. Nimm am besten die Vorlage aus der App.")
            }
        }
    }

    // MARK: - Vorlage

    /// Erstellt eine Datei zum Ausfüllen: Gibt es schon Spiele, werden diese eingetragen (zum Weiterbearbeiten),
    /// sonst alle Paarungen der Liga (Hin- und Rückspiel) mit leerem Datum, Uhrzeit und Ergebnis
    static func vorlage(fuer liga: Liga, vorhandene: [Spiel] = []) throws -> URL {
        var zeilen = ["Spieltag;Datum;Uhrzeit;Heim;Gast;Ergebnis"]
        if vorhandene.isEmpty {
            let vereine = liga.vereine.map(\.name)
            for heim in vereine {
                for gast in vereine where gast != heim {
                    zeilen.append(";;;\(feld(heim));\(feld(gast));")
                }
            }
        } else {
            let formatierer = DateFormatter()
            formatierer.locale = Locale(identifier: "de_DE")
            formatierer.timeZone = TimeZone(identifier: "Europe/Berlin")
            for spiel in vorhandene {
                formatierer.dateFormat = "dd.MM.yyyy"
                let tag = formatierer.string(from: spiel.anstoss)
                formatierer.dateFormat = "HH:mm"
                let zeit = formatierer.string(from: spiel.anstoss)
                let ergebnis = spiel.toreHeim.flatMap { h in spiel.toreGast.map { "\(h):\($0)" } } ?? ""
                zeilen.append("\(spiel.spieltag.map(String.init) ?? "");\(tag);\(zeit);\(feld(spiel.heim));\(feld(spiel.gast));\(ergebnis)")
            }
        }
        let name = liga.name.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Spielplan \(name).csv")
        // Das unsichtbare Zeichen am Anfang (BOM) sorgt dafür, dass Excel Umlaute richtig anzeigt
        try Data(("\u{FEFF}" + zeilen.joined(separator: "\r\n") + "\r\n").utf8).write(to: url, options: .atomic)
        return url
    }

    /// Setzt ein Feld in Anführungszeichen, falls es ein Trennzeichen enthält
    private static func feld(_ text: String) -> String {
        text.contains(";") || text.contains("\"") ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
    }

    // MARK: - Einlesen

    static func einlesen(_ url: URL, liga: Liga) throws -> Ergebnis {
        let zugriff = url.startAccessingSecurityScopedResource()
        defer { if zugriff { url.stopAccessingSecurityScopedResource() } }
        guard let daten = try? Data(contentsOf: url) else { throw Fehler.nichtLesbar }
        return try einlesen(text(daten), liga: liga)
    }

    /// Text einer CSV-Datei – Excel speichert manchmal nicht als UTF-8, dann Windows-Zeichensatz versuchen
    static func text(_ daten: Data) throws -> String {
        guard var text = String(data: daten, encoding: .utf8) ?? String(data: daten, encoding: .windowsCP1252) else { throw Fehler.nichtLesbar }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        return text
    }

    static func einlesen(_ text: String, liga: Liga) throws -> Ergebnis {
        let zeilen = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let kopf = zeilen.first else { throw Fehler.keineKopfzeile }
        let trenner = trennzeichen(kopf)
        let spalten = zerlegen(kopf, trenner).map { $0.lowercased().trimmingCharacters(in: .whitespaces) }

        func index(_ namen: [String]) -> Int? { spalten.firstIndex { namen.contains($0) } }
        guard let iHeim = index(["heim", "heimteam", "heimmannschaft", "home"]),
              let iGast = index(["gast", "gastteam", "gastmannschaft", "auswärts", "away"]) else { throw Fehler.keineKopfzeile }
        let iSpieltag = index(["spieltag", "runde", "matchday", "round"])
        let iDatum = index(["datum", "date", "tag"])
        let iZeit = index(["uhrzeit", "zeit", "anstoß", "anstoss", "time", "kickoff"])
        let iErgebnis = index(["ergebnis", "result", "score"])

        let kandidaten = SpielplanDienst.kandidaten(fuer: liga.id)
        let bekannt = Set(Vereinsverzeichnis.alle.map(\.name))
        var ergebnis = Ergebnis(spiele: [], ohneDatum: 0, fehlerhaft: [], unbekannteVereine: [])
        var unbekannt = Set<String>()

        for (nummer, zeile) in zeilen.enumerated().dropFirst() {
            let felder = zerlegen(zeile, trenner)
            func wert(_ i: Int?) -> String {
                guard let i, i < felder.count else { return "" }
                return felder[i].trimmingCharacters(in: .whitespaces)
            }
            let heimRoh = wert(iHeim), gastRoh = wert(iGast)
            guard !heimRoh.isEmpty, !gastRoh.isEmpty else { continue }
            let datumText = wert(iDatum)
            guard !datumText.isEmpty else { ergebnis.ohneDatum += 1; continue }
            guard let anstoss = datum(datumText, uhrzeit: wert(iZeit)) else {
                ergebnis.fehlerhaft.append(String(localized: "Zeile \(nummer + 1): Datum „\(datumText)“ nicht erkannt"))
                continue
            }
            var toreHeim: Int?, toreGast: Int?
            let ergebnisText = wert(iErgebnis)
            if !ergebnisText.isEmpty {
                let teile = ergebnisText.components(separatedBy: CharacterSet(charactersIn: ":-–"))
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                if teile.count == 2, let h = Int(teile[0]), let g = Int(teile[1]) {
                    toreHeim = h; toreGast = g
                } else {
                    ergebnis.fehlerhaft.append(String(localized: "Zeile \(nummer + 1): Ergebnis „\(ergebnisText)“ nicht erkannt"))
                }
            }
            // Namen wie im Vereinsverzeichnis, damit Wappen, Form und Merkliste passen
            let heim = SpielplanDienst.name(heimRoh, kandidaten)
            let gast = SpielplanDienst.name(gastRoh, kandidaten)
            for (roh, name) in [(heimRoh, heim), (gastRoh, gast)] where !bekannt.contains(name) { unbekannt.insert(roh) }

            ergebnis.spiele.append(Spiel(
                id: "csv-\(liga.id)-\(heim)-\(gast)-\(Int(anstoss.timeIntervalSince1970))",
                ligaID: liga.id, ligaName: liga.name, anstoss: anstoss, heim: heim, gast: gast,
                toreHeim: toreHeim, toreGast: toreGast, beendet: toreHeim != nil,
                spieltag: Int(wert(iSpieltag).filter(\.isNumber))))
        }
        ergebnis.unbekannteVereine = unbekannt.sorted()
        ergebnis.spiele.sort { $0.anstoss < $1.anstoss }
        return ergebnis
    }

    // MARK: - Sammel-Import (mehrere CSV-Dateien oder eine ZIP-Datei)

    /// Rückmeldung je erkannter Liga bzw. je Datei, die nicht zugeordnet werden konnte
    struct Bericht: Identifiable {
        let id = UUID()
        let titel: String
        let text: String
        let erfolgreich: Bool
    }

    /// Liest alle Dateien ein, erkennt die Ligen und speichert die Spielpläne.
    /// Liga-Erkennung: Spalte „Liga“ → Dateiname → Vereinsnamen in der Datei.
    static func sammelImport(_ urls: [URL]) -> [Bericht] {
        var dateien: [(name: String, daten: Data)] = []
        var berichte: [Bericht] = []
        for url in urls {
            let zugriff = url.startAccessingSecurityScopedResource()
            defer { if zugriff { url.stopAccessingSecurityScopedResource() } }
            guard let daten = try? Data(contentsOf: url) else {
                berichte.append(Bericht(titel: url.lastPathComponent, text: Fehler.nichtLesbar.localizedDescription, erfolgreich: false))
                continue
            }
            if url.pathExtension.lowercased() == "zip" {
                do {
                    for eintrag in try ZipLeser.eintraege(aus: daten) where ["csv", "txt"].contains((eintrag.name as NSString).pathExtension.lowercased()) {
                        dateien.append(((eintrag.name as NSString).lastPathComponent, eintrag.daten))
                    }
                } catch {
                    berichte.append(Bericht(titel: url.lastPathComponent, text: error.localizedDescription, erfolgreich: false))
                }
            } else {
                dateien.append((url.lastPathComponent, daten))
            }
        }

        // Alle Zeilen nach Liga sortieren (eine Datei kann mehrere Ligen enthalten, wenn es die Spalte „Liga“ gibt)
        var nachLiga: [String: (liga: Liga, texte: [String])] = [:]
        for datei in dateien {
            guard let text = try? text(datei.daten) else {
                berichte.append(Bericht(titel: datei.name, text: Fehler.nichtLesbar.localizedDescription, erfolgreich: false))
                continue
            }
            for (ligaName, teil) in nachLigaSpalte(text) {
                let liga = ligaName.flatMap(liga(fuerName:)) ?? liga(fuerName: datei.name) ?? liga(fuerVereineIn: teil)
                guard let liga else {
                    berichte.append(Bericht(titel: ligaName ?? datei.name, text: String(localized: "Liga nicht erkannt. Benenne die Datei nach der Liga (z. B. „Oberliga Westfalen.csv“) oder füge die Spalte „Liga“ hinzu."), erfolgreich: false))
                    continue
                }
                nachLiga[liga.id, default: (liga, [])].texte.append(teil)
            }
        }

        for (_, eintrag) in nachLiga.sorted(by: { $0.value.liga.name < $1.value.liga.name }) {
            var spiele: [Spiel] = []
            var ohneDatum = 0
            var fehlerhaft = 0
            for teil in eintrag.texte {
                if let ergebnis = try? einlesen(teil, liga: eintrag.liga) {
                    spiele += ergebnis.spiele
                    ohneDatum += ergebnis.ohneDatum
                    fehlerhaft += ergebnis.fehlerhaft.count
                }
            }
            // Doppelte Paarungen (z. B. aus zwei Dateien): die letzte gilt
            var eindeutig: [String: Spiel] = [:]
            for spiel in spiele { eindeutig[spiel.heim + "|" + spiel.gast] = spiel }
            guard !eindeutig.isEmpty else {
                berichte.append(Bericht(titel: eintrag.liga.name, text: String(localized: "Kein Spiel mit Datum gefunden."), erfolgreich: false))
                continue
            }
            let vonWikipedia = SpielplanDienst.shared.eigenenSpielplanSpeichern(Array(eindeutig.values), ligaID: eintrag.liga.id)
            var text = String(localized: "\(eindeutig.count) Spiele mit Datum übernommen.")
            if vonWikipedia > 0 { text += " " + String(localized: "\(vonWikipedia) Ergebnisse aus der Kreuztabelle ergänzt.") }
            if ohneDatum > 0 { text += " " + String(localized: "\(ohneDatum) ohne Datum.") }
            if fehlerhaft > 0 { text += " " + String(localized: "\(fehlerhaft) Zeilen nicht lesbar.") }
            berichte.append(Bericht(titel: eintrag.liga.name, text: text, erfolgreich: true))
        }
        return berichte
    }

    // MARK: - Mit der App gelieferte Spielpläne

    /// Übernimmt die mitgelieferten CSV-Spielpläne (Ordner „Spielplaene“) – jede Datei nur einmal
    /// und nur für Ligen, für die noch kein eigener Spielplan importiert wurde.
    static func mitgelieferteUebernehmen() {
        let dateien = GeneratorRessourcen.urls(endung: "csv") ?? []
        var erledigt = Set(UserDefaults.standard.stringArray(forKey: "mitgelieferteSpielplaene") ?? [])
        for url in dateien where !erledigt.contains(url.lastPathComponent) {
            guard let liga = liga(fuerName: url.lastPathComponent) else { continue }
            if !SpielplanDienst.shared.hatEigenenSpielplan(liga.id) {
                _ = sammelImport([url])
            }
            erledigt.insert(url.lastPathComponent)
        }
        UserDefaults.standard.set(Array(erledigt), forKey: "mitgelieferteSpielplaene")
    }

    /// Teilt einen CSV-Text nach der Spalte „Liga“ auf (ohne diese Spalte: ein Teil ohne Liganamen)
    private static func nachLigaSpalte(_ text: String) -> [(String?, String)] {
        let zeilen = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let kopf = zeilen.first else { return [] }
        let trenner = trennzeichen(kopf)
        let spalten = zerlegen(kopf, trenner).map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        guard let iLiga = spalten.firstIndex(where: { ["liga", "league", "wettbewerb"].contains($0) }) else { return [(nil, text)] }
        var gruppen: [String: [String]] = [:]
        var reihenfolge: [String] = []
        for zeile in zeilen.dropFirst() {
            let felder = zerlegen(zeile, trenner)
            let name = iLiga < felder.count ? felder[iLiga].trimmingCharacters(in: .whitespaces) : ""
            if gruppen[name] == nil { reihenfolge.append(name) }
            gruppen[name, default: []].append(zeile)
        }
        return reihenfolge.map { name in (name.isEmpty ? nil : name, ([kopf] + (gruppen[name] ?? [])).joined(separator: "\n")) }
    }

    /// Liga über ihren Namen finden – auch in Dateinamen wie „DE_Oberliga Westfalen.csv“ oder „Fußball-Hessenliga 2026-27.csv“.
    /// Der längste passende Name gewinnt („Regionalliga Nordost“ statt „Regionalliga Nord“).
    static func liga(fuerName text: String) -> Liga? {
        func einfach(_ s: String) -> String {
            s.lowercased()
                .replacingOccurrences(of: ".csv", with: "").replacingOccurrences(of: ".txt", with: "")
                .replacingOccurrences(of: "fußball-", with: "")
                .replacingOccurrences(of: #"[_|/\-]"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        var gesucht = " " + einfach(text) + " "
        // Ländercode am Anfang („AT_Bundesliga…“, „AT|Bundesliga“) schränkt auf dieses Land ein
        var laender = Ligenverzeichnis.laender
        if let land = laender.filter({ gesucht.hasPrefix(" " + einfach($0.code) + " ") }).max(by: { $0.code.count < $1.code.count }) {
            laender = [land]
            gesucht = " " + gesucht.dropFirst(einfach(land.code).count + 1).trimmingCharacters(in: .whitespaces) + " "
        }
        return laender.flatMap(\.ligen)
            .filter { gesucht.contains(" " + einfach($0.name) + " ") }
            .max { einfach($0.name).count < einfach($1.name).count }
    }

    /// Liga über die Vereinsnamen in der Datei finden (mindestens 60 % der Teams müssen zur Liga passen)
    private static func liga(fuerVereineIn text: String) -> Liga? {
        let zeilen = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let kopf = zeilen.first else { return nil }
        let trenner = trennzeichen(kopf)
        let spalten = zerlegen(kopf, trenner).map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        guard let iHeim = spalten.firstIndex(where: { ["heim", "heimteam", "heimmannschaft", "home"].contains($0) }),
              let iGast = spalten.firstIndex(where: { ["gast", "gastteam", "gastmannschaft", "auswärts", "away"].contains($0) }) else { return nil }
        var teams = Set<String>()
        for zeile in zeilen.dropFirst() {
            let felder = zerlegen(zeile, trenner)
            for i in [iHeim, iGast] where i < felder.count { teams.insert(felder[i].trimmingCharacters(in: .whitespaces)) }
        }
        teams.remove("")
        guard teams.count >= 4 else { return nil }
        var beste: (liga: Liga, anteil: Double)?
        for liga in Ligenverzeichnis.laender.flatMap(\.ligen) where liga.vereine.count >= 4 {
            let treffer = teams.filter { team in
                liga.vereine.contains { $0.name.localizedCaseInsensitiveCompare(team) == .orderedSame } || NamensAbgleich.verein(fuer: team, aus: liga.vereine) != nil
            }.count
            let anteil = Double(treffer) / Double(teams.count)
            if anteil > (beste?.anteil ?? 0) { beste = (liga, anteil) }
        }
        return (beste?.anteil ?? 0) >= 0.6 ? beste?.liga : nil
    }

    // MARK: - Hilfsfunktionen

    /// Semikolon (deutsches Excel), Komma oder Tabulator – je nachdem, was in der Kopfzeile steht
    private static func trennzeichen(_ kopf: String) -> Character {
        let kandidaten: [Character] = [";", "\t", ","]
        return kandidaten.max { a, b in kopf.filter { $0 == a }.count < kopf.filter { $0 == b }.count } ?? ";"
    }

    /// Zerlegt eine CSV-Zeile (Felder dürfen in Anführungszeichen stehen)
    private static func zerlegen(_ zeile: String, _ trenner: Character) -> [String] {
        var felder: [String] = [], aktuell = "", inAnfuehrung = false
        var zeichen = Array(zeile)[...]
        while let z = zeichen.popFirst() {
            if z == "\"" {
                if inAnfuehrung, zeichen.first == "\"" { aktuell.append("\""); zeichen = zeichen.dropFirst() }
                else { inAnfuehrung.toggle() }
            } else if z == trenner && !inAnfuehrung {
                felder.append(aktuell); aktuell = ""
            } else {
                aktuell.append(z)
            }
        }
        felder.append(aktuell)
        return felder
    }

    /// Datum (und Uhrzeit) in deutscher Zeit – ohne Uhrzeit gilt 15:00 Uhr
    private static func datum(_ text: String, uhrzeit: String) -> Date? {
        let formatierer = DateFormatter()
        formatierer.locale = Locale(identifier: "de_DE")
        formatierer.timeZone = TimeZone(identifier: "Europe/Berlin")
        let zeit = uhrzeit.isEmpty ? "15:00" : uhrzeit.replacingOccurrences(of: ".", with: ":").replacingOccurrences(of: " Uhr", with: "")
        // Zweistellige Jahreszahl ("15.8.26") als 2026 lesen
        var tag = text
        let teile = text.components(separatedBy: CharacterSet(charactersIn: "./"))
        if teile.count == 3, let jahr = teile.last, jahr.count == 2 { tag = String(text.dropLast(2)) + "20" + jahr }
        for format in ["d.M.yyyy HH:mm", "yyyy-MM-dd HH:mm", "d.M.yyyy H:mm", "yyyy-MM-dd H:mm", "d/M/yyyy HH:mm"] {
            formatierer.dateFormat = format
            if let d = formatierer.date(from: "\(tag) \(zeit)") { return d }
        }
        return nil
    }
}
