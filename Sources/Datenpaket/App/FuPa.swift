import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Termine und Ergebnisse von FuPa.net für deutsche Ligen ab der 3. Liga (Regional- und Oberligen).
///
/// So läuft es (FuPa erlaubt Programmen nur die Kalenderdateien der Schnittstelle, die Ligaseiten sind frei lesbar):
/// 1. Die Adresse der Liga wird aus ihrem Namen gebildet („Oberliga Rheinland-Pfalz/Saar“ → `oberliga-rheinland-pfalz-saar`).
///    Unter Einstellungen → FuPa lassen sich die Kennung je Liga und die Adressvorlagen ändern, falls FuPa etwas umstellt.
/// 2. Die Tabellenseite der Liga nennt die Mannschaften der aktuellen Saison (z. B. `tus-bersenbrueck-m1-2026-27`).
///    Sie wird einmal pro Woche gelesen – so kommen Links für die neue Saison und neue Vereine automatisch dazu.
/// 3. Je Mannschaft wird der Kalender geladen (`…/matches.ics`); übernommen werden nur Ligaspiele („17. Spieltag: …“).
enum FuPa {

    /// Gilt für deutsche Ligen ab der 3. Liga
    static func unterstuetzt(_ ligaID: String) -> Bool {
        guard ligaID.hasPrefix("DE|"), let liga = liga(ligaID) else { return false }
        return liga.stufe >= 3
    }

    private static func liga(_ ligaID: String) -> Liga? {
        Ligenverzeichnis.laender.first { $0.code == "DE" }?.ligen.first { $0.id == ligaID }
    }

    /// FuPa-Adresse einer Liga aus ihrem Namen
    nonisolated static func ligaKennung(_ name: String) -> String {
        var text = name.lowercased()
        for (alt, neu) in [("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("ß", "ss")] { text = text.replacingOccurrences(of: alt, with: neu) }
        let teile = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return teile.joined(separator: "-")
    }

    // MARK: - Anpassbare Adressen (Einstellungen → FuPa), falls FuPa etwas umstellt

    /// Vorlage der Ligaseite mit den Mannschaften; „{liga}“ wird durch die Kennung der Liga ersetzt.
    /// Kommt aus der Fernsteuerung (Einstellungen → Datenquellen bzw. Steuerdatei)
    static var ligaseiteVorlage: String { Fernsteuerung.adresse(.fupaLigaseite) }

    /// Vorlage des Kalenders einer Mannschaft; „{team}“ wird durch die Kennung der Mannschaft ersetzt
    static var kalenderVorlage: String { Fernsteuerung.adresse(.fupaKalender) }

    /// Selbst eingetragene Kennungen je Liga (Liga-ID → Kennung)
    private static var eigeneKennungen: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "fupaEigeneKennung") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "fupaEigeneKennung") }
    }

    /// Kennung, die für eine Liga verwendet wird – selbst eingetragen oder aus dem Namen gebildet
    static func kennung(fuer ligaID: String) -> String {
        eigeneKennungen[ligaID] ?? ligaKennung(ligaID.components(separatedBy: "|").last ?? "")
    }

    static func hatEigeneKennung(_ ligaID: String) -> Bool { eigeneKennungen[ligaID] != nil }

    /// Kennung selbst festlegen – auch ein ganzer Link wie „https://www.fupa.net/league/oberliga-hamburg“ geht.
    /// `nil` oder leer: wieder aus dem Liganamen bilden
    static func kennungSetzen(_ eingabe: String?, fuer ligaID: String) {
        var text = (eingabe ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let bereich = text.range(of: "/league/") {
            text = String(text[bereich.upperBound...]).components(separatedBy: CharacterSet(charactersIn: "/?#")).first ?? ""
        }
        var alle = eigeneKennungen
        alle[ligaID] = text.isEmpty || text == ligaKennung(ligaID.components(separatedBy: "|").last ?? "") ? nil : text
        eigeneKennungen = alle
    }

    /// Adresse der Ligaseite – zum Ansehen in Safari
    static func ligaAdresse(_ ligaID: String) -> URL? {
        URL(string: ligaseiteVorlage.replacingOccurrences(of: "{liga}", with: kennung(fuer: ligaID)))
    }

    /// Prüft eine Kennung: Wie viele Mannschaften stehen auf der Ligaseite? (für „Prüfen“ in den Einstellungen)
    static func pruefen(_ ligaID: String) async -> Result<Int, Error> {
        do {
            let teams = try await mannschaften(kennung(fuer: ligaID), ligaID: ligaID, frisch: true)
            return .success(teams.count)
        } catch {
            return .failure(error)
        }
    }

    enum Fehler: LocalizedError {
        case ligaNichtGefunden(String)
        case keineMannschaften(String)
        var errorDescription: String? {
            switch self {
            case .ligaNichtGefunden(let kennung): String(localized: "Die Liga wurde bei FuPa nicht gefunden (Adresse „\(kennung)“).")
            case .keineMannschaften(let kennung): String(localized: "Auf der FuPa-Seite „\(kennung)“ wurden keine Mannschaften gefunden.")
            }
        }
    }

    // MARK: - Laden

    /// Alle Ligaspiele der aktuellen Saison
    static func spiele(ligaID: String, kandidaten: [Verein]) async throws -> [Spiel] {
        try await spieleUndPokale(ligaID: ligaID, kandidaten: kandidaten).spiele
    }

    /// Ligaspiele und – als Beifang aus denselben Kalendern – Pokalspiele (Landespokale), ohne zusätzliche Abrufe
    static func spieleUndPokale(ligaID: String, kandidaten: [Verein]) async throws -> (spiele: [Spiel], pokale: [Spiel]) {
        let name = ligaID.components(separatedBy: "|").last ?? ""
        let aktiv = Self.kennung(fuer: ligaID)
        let standard = ligaKennung(name)
        let teams = try await mannschaften(aktiv, ligaID: ligaID)
        // Jedes Spiel steht in den Kalendern beider Mannschaften (mit unterschiedlicher Kennung) – nur einmal übernehmen
        var nachPaarung: [String: Spiel] = [:]
        var pokalSpiele: [String: Spiel] = [:]
        // Pokalgegner: zuerst die Vereine der Liga, dann alle deutschen Vereine (Kopie für die Hintergrund-Auswertung)
        let pokalKandidaten = kandidaten + Vereinsverzeichnis.alle.filter { $0.land == "DE" }
        for team in teams {
            try Task.checkCancellation()
            guard let url = URL(string: kalenderVorlage.replacingOccurrences(of: "{team}", with: team)),
                  let text = await laden(url).flatMap({ String(data: $0, encoding: .utf8) }) else { continue }
            // Kalender im Hintergrund auswerten
            let (ligaspiele, pokalspiele) = await Hintergrund.ausfuehren {
                (auslesen(text, ligaID: ligaID, ligaName: name, kennungen: [aktiv, standard], kandidaten: kandidaten),
                 pokalAuslesen(text, kandidaten: pokalKandidaten))
            }
            for spiel in ligaspiele {
                let schluessel = spiel.heim + "|" + spiel.gast
                // Ein Eintrag mit Ergebnis ist aktueller als einer ohne
                if let vorhanden = nachPaarung[schluessel], vorhanden.beendet, !spiel.beendet { continue }
                nachPaarung[schluessel] = spiel
            }
            for spiel in pokalspiele {
                let schluessel = spiel.ligaID + "|" + spiel.heim + "|" + spiel.gast
                if let vorhanden = pokalSpiele[schluessel], vorhanden.beendet, !spiel.beendet { continue }
                pokalSpiele[schluessel] = spiel
            }
            // Kurze Pause – FuPa nicht mit vielen Anfragen auf einmal belasten
            try? await Task.sleep(for: .milliseconds(400))
        }
        return (nachPaarung.values.sorted { $0.anstoss < $1.anstoss }, pokalSpiele.values.sorted { $0.anstoss < $1.anstoss })
    }

    /// Mannschaften der Liga (Kennungen mit Saison) – eine Woche gemerkt
    private static func mannschaften(_ kennung: String, ligaID: String, frisch: Bool = false) async throws -> [String] {
        let schluessel = "fupaTeams-" + kennung
        if !frisch, let gespeichert = UserDefaults.standard.dictionary(forKey: schluessel),
           let datum = gespeichert["datum"] as? Date, let teams = gespeichert["teams"] as? [String],
           Date.now.timeIntervalSince(datum) < 7 * 24 * 60 * 60, !teams.isEmpty {
            return teams
        }
        guard let url = URL(string: ligaseiteVorlage.replacingOccurrences(of: "{liga}", with: kennung)) else { throw Fehler.ligaNichtGefunden(kennung) }
        var anfrage = URLRequest(url: url, timeoutInterval: 30)
        anfrage.setValue(AppKennung.userAgent, forHTTPHeaderField: "User-Agent")
        let (daten, antwort) = try await URLSession.shared.data(for: anfrage)
        guard (antwort as? HTTPURLResponse)?.statusCode == 200, let html = String(data: daten, encoding: .utf8) else {
            throw Fehler.ligaNichtGefunden(kennung)
        }
        // Links wie „/team/tus-bersenbrueck-m1-2026-27“ – nur Mannschaften mit Saisonangabe
        let teams = Array(Set(LigenAktualisierung.treffer(#"/team/([a-z0-9-]+-\d{4}-\d{2})"#, in: html).compactMap(\.first))).sorted()
        guard !teams.isEmpty else { throw Fehler.keineMannschaften(kennung) }
        // Logos der Mannschaften stehen auf derselben Seite – fehlende einmalig laden (mit Erlaubnis von FuPa)
        let logos = LigenAktualisierung.treffer(#""name":\{"full":"([^"]+)"[^{}]*\}[^{}]{0,400}?"image":\{"path":"(https://image\.fupa\.net/(?:club|team)/[A-Za-z0-9]+/)""#, in: html)
        Task { await logosLaden(logos.compactMap { $0.count == 2 ? (name: $0[0], pfad: $0[1]) : nil }) }
        UserDefaults.standard.set(["datum": Date.now, "teams": teams], forKey: schluessel)
        return teams
    }

    /// Lädt Logos von Mannschaften, die noch keins haben (256×256 Pixel, nacheinander mit kurzer Pause)
    private static func logosLaden(_ logos: [(name: String, pfad: String)]) async {
        #if DATENPAKET_GENERATOR
        // Im GitHub-Generator gibt es keine Wappen – Logos lädt jede App selbst
        return
        #else
        guard Fernsteuerung.aktiv("fupa") else { return }
        var geladen: [(name: String, daten: Data)] = []
        var gesehen = Set<String>()
        for logo in logos where gesehen.insert(logo.name).inserted {
            // Vereine mit Wappen aus dem Verzeichnis oder mit eigenem Wappen brauchen kein FuPa-Logo
            guard !WappenSpeicher.shared.hatFuPaLogo(logo.name), Vereinsverzeichnis.verein(logo.name)?.wappen == nil,
                  !WappenSpeicher.shared.hatEigenes(fuerVerein: logo.name),
                  let url = URL(string: logo.pfad + "256x256.png"), let daten = await laden(url) else { continue }
            geladen.append((logo.name, daten))
            try? await Task.sleep(for: .milliseconds(300))
        }
        WappenSpeicher.shared.fupaLogosSpeichern(geladen)
        #endif
    }

    private static func laden(_ url: URL) async -> Data? {
        var anfrage = URLRequest(url: url, timeoutInterval: 30)
        anfrage.setValue(AppKennung.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (daten, antwort) = try? await URLSession.shared.data(for: anfrage),
              (antwort as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return daten
    }

    // MARK: - Torjäger

    struct Torjaeger {
        let name: String
        let verein: String
        let tore: Int
        let vorlagen: Int
    }

    /// Torjäger der Liga von der FuPa-Seite „Torschützen“ (erste 25 mit Toren und Vorlagen)
    static func torjaeger(ligaID: String, kandidaten: [Verein]) async -> [Torjaeger]? {
        let vorlage = ligaseiteVorlage.replacingOccurrences(of: "/standing", with: "/scorers")
        guard let url = URL(string: vorlage.replacingOccurrences(of: "{liga}", with: kennung(fuer: ligaID))),
              let daten = await laden(url), let html = String(data: daten, encoding: .utf8),
              let liste = jsonListe(nach: "\"scorers\":", in: html) else { return nil }
        return liste.compactMap { eintrag -> Torjaeger? in
            guard let spieler = eintrag["player"] as? [String: Any],
                  let statistik = eintrag["statistics"] as? [String: Any],
                  let tore = statistik["goals"] as? Int else { return nil }
            let name = [spieler["firstName"] as? String, spieler["lastName"] as? String].compactMap { $0 }.joined(separator: " ")
            let team = ((eintrag["team"] as? [String: Any])?["name"] as? [String: Any])?["full"] as? String ?? ""
            return Torjaeger(name: name, verein: vereinsname(team, kandidaten: kandidaten), tore: tore,
                             vorlagen: statistik["assists"] as? Int ?? 0)
        }
    }

    /// Liest eine JSON-Liste aus der Seite, die direkt nach `marke` beginnt (z. B. `"scorers":[ … ]`)
    private static func jsonListe(nach marke: String, in text: String) -> [[String: Any]]? {
        guard let start = text.range(of: marke + "[") else { return nil }
        var tiefe = 0
        var inText = false, maskiert = false
        var ende = text.endIndex
        var index = text.index(before: start.upperBound)
        while index < text.endIndex {
            let zeichen = text[index]
            if inText {
                if maskiert { maskiert = false } else if zeichen == "\\" { maskiert = true } else if zeichen == "\"" { inText = false }
            } else if zeichen == "\"" {
                inText = true
            } else if zeichen == "[" {
                tiefe += 1
            } else if zeichen == "]" {
                tiefe -= 1
                if tiefe == 0 { ende = text.index(after: index); break }
            }
            index = text.index(after: index)
        }
        let teil = text[text.index(before: start.upperBound)..<ende]
        return (try? JSONSerialization.jsonObject(with: Data(teil.utf8))) as? [[String: Any]]
    }

    // MARK: - Kalender auslesen

    /// Liest die Ligaspiele aus einer Kalenderdatei (iCalendar)
    /// `kennungen`: Ligaspiele werden übernommen, wenn der Liganame im Kalender zu einer dieser Kennungen passt
    nonisolated static func auslesen(_ roh: String, ligaID: String, ligaName: String, kennungen: Set<String>, kandidaten: [Verein]) -> [Spiel] {
        // Lange Zeilen sind umbrochen (Fortsetzung beginnt mit einem Leerzeichen)
        let text = roh.replacingOccurrences(of: "\r\n ", with: "").replacingOccurrences(of: "\n ", with: "").replacingOccurrences(of: "\r", with: "")
        return text.components(separatedBy: "BEGIN:VEVENT").dropFirst().compactMap { block -> Spiel? in
            func feld(_ name: String) -> String? {
                LigenAktualisierung.treffer("(?m)^" + name + "[^:\\n]*:(.*)$", in: block).first?.first
            }
            // Nur Ligaspiele dieser Liga: „17. Spieltag: Oberliga Niedersachsen\; …“
            guard let beschreibung = feld("DESCRIPTION"),
                  let teile = LigenAktualisierung.treffer(#"^(\d+)\. Spieltag: ([^\;]+)"#, in: beschreibung).first, teile.count == 2,
                  kennungen.contains(ligaKennung(teile[1])),
                  let uid = feld("UID"), let summary = feld("SUMMARY"), let beginn = feld("DTSTART"),
                  let anstoss = datum(beginn), anstoss > Date(timeIntervalSince1970: 86_400 * 365) else { return nil }
            // „⚽️ Heim - Gast 3:2“ (ohne Ergebnis: „⚽️ Heim - Gast“ oder „… :“)
            let ohneBall = summary.replacingOccurrences(of: "⚽️", with: "").replacingOccurrences(of: "⚽", with: "").trimmingCharacters(in: .whitespaces)
            guard let paar = LigenAktualisierung.treffer(#"^(.+?) - (.+?)(?:\s+(\d+):(\d+))?\s*:?\s*$"#, in: ohneBall).first, paar.count >= 2 else { return nil }
            let heim = vereinsname(paar[0], kandidaten: kandidaten)
            let gast = vereinsname(paar[1], kandidaten: kandidaten)
            let toreHeim = paar.count > 3 ? Int(paar[2]) : nil
            let toreGast = paar.count > 3 ? Int(paar[3]) : nil
            return Spiel(id: "fupa-" + uid, ligaID: ligaID, ligaName: ligaName, anstoss: anstoss, heim: heim, gast: gast,
                         toreHeim: toreHeim, toreGast: toreGast, beendet: toreHeim != nil && toreGast != nil,
                         spieltag: Int(teile[0]), ort: ort(feld("LOCATION")))
        }
    }

    /// Name wie in der App – zuerst über den Namensabgleich, sonst über ein markantes Wort,
    /// das genau ein Verein der Liga enthält (z. B. „Eisbachtal“ in „Eisbachtaler Sportfreunde“)
    nonisolated private static func vereinsname(_ fupaName: String, kandidaten: [Verein]) -> String {
        if let verein = NamensAbgleich.verein(fuer: fupaName, aus: kandidaten) { return verein.name }
        let markant = NamensAbgleich.woerter(fupaName).filter { $0.count >= 5 && $0 != "sportfreunde" }
        let passende = kandidaten.filter { verein in
            let woerter = ([verein.name] + (verein.aliase ?? [])).flatMap(NamensAbgleich.woerter)
            return markant.contains { m in woerter.contains { $0.hasPrefix(m) || m.hasPrefix($0) && $0.count >= 5 } }
        }
        return passende.count == 1 ? passende[0].name : fupaName
    }

    /// `kandidaten`: Vereine der Liga, danach alle deutschen Vereine.
    /// Pokalgegner kommen oft aus unteren Ligen (nicht im Verzeichnis): nur bei eindeutig gleichem Namen zuordnen –
    /// sonst bleibt der FuPa-Name. Mannschaftszusätze („II“, „U23“) müssen ebenfalls übereinstimmen.
    nonisolated static func pokalName(_ fupaName: String, kandidaten: [Verein]) -> String {
        let name = fupaName.trimmingCharacters(in: .whitespaces)
        func zusatz(_ text: String) -> String? {
            LigenAktualisierung.treffer(#"(?i)\s(II|III|IV|U ?\d{2})\s*$"#, in: text).first?.first?.uppercased().replacingOccurrences(of: " ", with: "")
        }
        let gesucht = NamensAbgleich.woerter(name)
        guard !gesucht.isEmpty else { return name }
        for verein in kandidaten {
            for kandidat in [verein.name] + (verein.aliase ?? []) where NamensAbgleich.woerter(kandidat) == gesucht && zusatz(kandidat) == zusatz(name) {
                return verein.name
            }
        }
        return name
    }

    /// Nur die Pokale der 21 Landesverbände – keine Kreispokale, Vorbereitungsturniere oder den DFB-Pokal
    /// (der kommt vollständig von OpenLigaDB)
    nonisolated static func istLandespokal(_ name: String) -> Bool {
        let n = name.lowercased()
        if ["kreis", "wochen", "turnier", "dfb-pokal", "hallen", "jugend", "frauen", "a-junior", "b-junior", "u19", "u17"].contains(where: n.contains) { return false }
        let verbaende = ["totopokal", "verbandspokal", "niedersachsenpokal", "hessenpokal", "westfalenpokal", "toto-pokal", "bayernpokal", "bayern-pokal",
                         "wfv-pokal", "württemberg", "badischer", "bfv-", "sbfv", "südbad", "rheinlandpokal", "südwestpokal",
                         "saarlandpokal", "mittelrheinpokal", "niederrheinpokal", "bremer", "hamburger pokal", "oddset",
                         "schleswig-holstein", "sh-pokal", "landespokal", "berliner", "pilsner", "sachsenpokal",
                         "sachsen-anhalt", "thüringer", "mecklenburg", "brandenburg"]
        return verbaende.contains(where: n.contains)
    }

    /// Pokalspiele aus einem Kalender: „Turnierspiel: Niedersachsenpokal (Amateure)\; …“.
    /// Kennung wie bei Ligen: „DE|Niedersachsenpokal (Amateure)“. Der DFB-Pokal kommt vollständig von OpenLigaDB.
    nonisolated static func pokalAuslesen(_ roh: String, kandidaten: [Verein]) -> [Spiel] {
        let text = roh.replacingOccurrences(of: "\r\n ", with: "").replacingOccurrences(of: "\n ", with: "").replacingOccurrences(of: "\r", with: "")
        return text.components(separatedBy: "BEGIN:VEVENT").dropFirst().compactMap { block -> Spiel? in
            func feld(_ name: String) -> String? {
                LigenAktualisierung.treffer("(?m)^" + name + "[^:\\n]*:(.*)$", in: block).first?.first
            }
            guard let beschreibung = feld("DESCRIPTION"),
                  let teile = LigenAktualisierung.treffer(#"^[^:\\]+: ([^\;\\]*[Pp]okal[^\;\\]*)"#, in: beschreibung).first,
                  // „Bayerischer Totopokal - Qualifikation“ gehört zum „Bayerischer Totopokal“
                  let wettbewerb = teile.first?.components(separatedBy: " - ").first?.trimmingCharacters(in: .whitespaces), !wettbewerb.isEmpty,
                  istLandespokal(wettbewerb),
                  let summary = feld("SUMMARY"), let beginn = feld("DTSTART"),
                  let anstoss = datum(beginn), anstoss > Date(timeIntervalSince1970: 86_400 * 365) else { return nil }
            let ohneBall = summary.replacingOccurrences(of: "⚽️", with: "").replacingOccurrences(of: "⚽", with: "").trimmingCharacters(in: .whitespaces)
            guard let paar = LigenAktualisierung.treffer(#"^(.+?) - (.+?)(?:\s+(\d+):(\d+))?\s*:?\s*$"#, in: ohneBall).first, paar.count >= 2 else { return nil }
            let toreHeim = paar.count > 3 ? Int(paar[2]) : nil
            let toreGast = paar.count > 3 ? Int(paar[3]) : nil
            let ligaID = "DE|" + wettbewerb
            return Spiel(id: "fupa-pokal-" + (feld("UID") ?? UUID().uuidString), ligaID: ligaID, ligaName: wettbewerb, anstoss: anstoss,
                         heim: pokalName(paar[0], kandidaten: kandidaten), gast: pokalName(paar[1], kandidaten: kandidaten),
                         toreHeim: toreHeim, toreGast: toreGast, beendet: toreHeim != nil && toreGast != nil, spieltag: nil, ort: ort(feld("LOCATION")))
        }
    }

    /// Spielort aus dem Kalender: „Burgwall\, 28779 Bremen“ → „Burgwall, 28779 Bremen“
    nonisolated private static func ort(_ roh: String?) -> String? {
        guard let roh else { return nil }
        let text = roh.replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";").trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    /// „20260807T193000“ (deutsche Zeit) oder „20260807T173000Z“ (Weltzeit)
    nonisolated private static func datum(_ text: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        if text.hasSuffix("Z") {
            format.timeZone = TimeZone(identifier: "UTC")
            format.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        } else {
            format.timeZone = TimeZone(identifier: "Europe/Berlin")
            format.dateFormat = text.contains("T") ? "yyyyMMdd'T'HHmmss" : "yyyyMMdd"
        }
        return format.date(from: text.trimmingCharacters(in: .whitespaces))
    }
}
