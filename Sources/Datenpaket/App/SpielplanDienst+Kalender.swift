import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Spielpläne aus öffentlichen Kalendern (iCalendar) – wie bei FuPa, nur für Ligen außerhalb Deutschlands.
///
/// • fixtur.es (Agendamakers, Niederlande): ein Kalender je Liga mit allen Spielen und Ergebnissen
///   („Heim - Gast (2-1)“). Die Kalender sind ausdrücklich zum Abonnieren gedacht, die Seite erlaubt automatische Abrufe.
///   Stichprobe Dezember 2026: 581 Ergebnisse aus sechs Ligen, keines wich von den anderen Quellen ab.
/// • Norwegischer Verband (fotball.no): ein Kalender je Mannschaft. Die Liga der Saison wird über die Seite einer
///   bekannten Mannschaft gefunden, dann werden die Kalender aller Mannschaften der Liga gelesen.
///
/// Ein Kalender enthält auch ältere Spielzeiten – übernommen wird nur die laufende (und schon angesetzte spätere Spiele).
extension SpielplanDienst {

    enum KalenderQuelle {
        /// fixtur.es, Kennung der Liga wie „slovenia-prvaliga“
        case fixtures(String)
        /// fotball.no: Name der Liga im Verband (z. B. „OBOS ligaen“) und Mannschaften, über deren Seite sie gefunden wird
        case nff(liga: String, mannschaften: [Int])
    }

    /// Ligen mit Kalender. Bei Ligen mit anderer Hauptquelle dient der Kalender als zweite Quelle für die Frischeprüfung.
    nonisolated static let kalenderLigen: [String: KalenderQuelle] = [
        // Ohne andere Quelle
        "AR|Primera Nacional": .fixtures("argentine-nacional-b"),
        "BR|Série B": .fixtures("serie-b-brazil"),
        "CA|Canadian Premier League": .fixtures("canadian-premier-league"),
        "CL|Liga de Primera": .fixtures("primera-division-de-chile"),
        "CN|League One": .fixtures("china-league-one"),
        "CO|Liga BetPlay": .fixtures("primera-a"),
        "CY|First Division": .fixtures("cyprus-first-division"),
        "CZ|Chance Liga": .fixtures("ceska-liga"),
        "EC|LigaPro Serie A": .fixtures("ecuador-primera-categoria-serie-a"),
        "EE|Meistriliiga": .fixtures("meistriliiga"),
        "EG|Premier League": .fixtures("egyptian-premier-league"),
        "GB-NIR|Premiership": .fixtures("nifl-premiership"),
        "GB-WLS|Cymru Premier": .fixtures("cymru-premier"),
        "GR|Super League 2": .fixtures("super-league-2-greece"),
        "HR|SuperSport HNL": .fixtures("croatia-hnl"),
        "HU|NB I": .fixtures("hungarian-nemzeti-bajnoksag-nb-1"),
        "ID|Super League": .fixtures("indonesia-liga-1"),
        "IL|Ligat ha’Al": .fixtures("israel-ligat-ha-al"),
        "IN|Indian Super League": .fixtures("indian-super-league"),
        "IS|Besta deild": .fixtures("urvalsdeild"),
        "KR|K League 1": .fixtures("south-korea-k-league-1"),
        "MA|Botola Pro": .fixtures("botola-pro"),
        "MX|Liga de Expansión MX": .fixtures("liga-de-expansion-mx"),
        "NL|Keuken Kampioen Divisie": .fixtures("keuken-kampioen-divisie"),
        "PL|I liga": .fixtures("pierwsza-liga"),
        "PT|Liga Portugal 2": .fixtures("liga-portugal-2"),
        "PY|Copa de Primera": .fixtures("paraguay-primera-division"),
        "QA|Stars League": .fixtures("qatar-stars-league"),
        "RS|Superliga": .fixtures("serbia-superliga"),
        "RU|Premjer-Liga": .fixtures("premjer-liga"),
        "SA|Saudi Pro League": .fixtures("saudi-professional-league"),
        "SI|PrvaLiga": .fixtures("slovenia-prvaliga"),
        "SK|Niké liga": .fixtures("slovak-super-liga"),
        "TH|Thai League 1": .fixtures("thai-league-1"),
        "TR|1. Lig": .fixtures("turkiye-tff-1-lig"),
        "UA|Premjer-Liha": .fixtures("ukraine-premjer-liha"),
        "UY|Liga AUF Uruguaya": .fixtures("uruguay-primera-division"),
        "ZA|Betway Premiership": .fixtures("south-african-premier-division"),
        "NO|1. divisjon": .nff(liga: "OBOS ligaen", mannschaften: [107, 15, 120, 205, 259, 171, 184, 5, 63, 269, 270, 161785, 133568, 208313]),
        // Zweite Quelle neben der bisherigen
        "AR|Liga Profesional": .fixtures("primera-division-argentina"),
        "AT|Bundesliga": .fixtures("bundesliga-at"),
        "AU|A-League Men": .fixtures("australia-a-league"),
        "BE|Jupiler Pro League": .fixtures("jupiler-pro-league"),
        "BR|Série A": .fixtures("serie-a-brazil"),
        "CH|Super League": .fixtures("superleague"),
        "CN|Super League": .fixtures("chinese-super-league"),
        "DK|Superliga": .fixtures("danish-superligaen"),
        "ES|LaLiga Hypermotion": .fixtures("segunda-division-a"),
        "FI|Veikkausliiga": .fixtures("veikkausliiga"),
        "GR|Super League": .fixtures("super-league-greece"),
        "IE|Premier Division": .fixtures("irish-premier-division"),
        "JP|J1 League": .fixtures("japan-j1-league"),
        "MX|Liga MX": .fixtures("liga-mx"),
        "NO|Eliteserien": .fixtures("eliteserien"),
        "PL|Ekstraklasa": .fixtures("ekstraklasa"),
        "PT|Primeira Liga": .fixtures("superliga"),
        "RO|Liga I": .fixtures("romania-liga-i"),
        "SE|Allsvenskan": .fixtures("swedish-allsvenskan"),
        "TR|Süper Lig": .fixtures("superlig"),
        "US|Major League Soccer": .fixtures("mls-major-league-soccer")
    ]

    /// Anzeigename der Kalender-Quelle einer Liga
    nonisolated static func kalenderQuellenName(_ ligaID: String) -> String? {
        switch kalenderLigen[ligaID] {
        case .fixtures: "fixtur.es"
        case .nff: "fotball.no"
        case nil: nil
        }
    }

    /// Wann zuletzt ein Kalender abgerufen wurde – zwischen zwei Abrufen bei derselben Seite eine Sekunde Pause
    @MainActor private static var kalenderLetzterAbruf: Date?

    static func ladeKalender(_ ligaID: String, ligaName: String, kandidaten: [Verein]) async -> [Spiel] {
        guard let quelle = kalenderLigen[ligaID] else { return [] }
        let ab = kalenderSaisonbeginn(ligaID)
        let zone = zeitzone(ligaID.components(separatedBy: "|").first ?? "")
        switch quelle {
        case .fixtures(let kennung):
            guard let url = URL(string: "https://ics.fixtur.es/v2/league/\(kennung).ics"),
                  let text = await kalenderLaden(url) else { return [] }
            return await Hintergrund.ausfuehren {
                kalenderAuslesen([text], ligaID: ligaID, ligaName: ligaName, ab: ab, zone: zone, kandidaten: kandidaten, nurLiga: nil)
            }
        case .nff(let liga, let mannschaften):
            guard let turnier = await nffTurnier(liga, mannschaften: mannschaften),
                  let seite = URL(string: "https://www.fotball.no/fotballdata/turnering/terminliste/?fiksId=\(turnier)"),
                  let html = await kalenderLaden(seite) else { return [] }
            let teams = Array(Set(LigenAktualisierung.treffer(#"lag/hjem/\?fiksId=(\d+)"#, in: html).compactMap(\.first))).sorted()
            var texte: [String] = []
            for team in teams {
                guard let url = URL(string: "https://www.fotball.no/footballapi/Calendar/GetCalendar?teamId=\(team)"),
                      let text = await kalenderLaden(url) else { continue }
                texte.append(text)
            }
            let alle = texte
            return await Hintergrund.ausfuehren {
                kalenderAuslesen(alle, ligaID: ligaID, ligaName: ligaName, ab: ab, zone: zone, kandidaten: kandidaten, nurLiga: liga)
            }
        }
    }

    /// Kennung der Liga beim norwegischen Verband in dieser Saison – steht auf der Seite jeder ihrer Mannschaften
    private static func nffTurnier(_ liga: String, mannschaften: [Int]) async -> String? {
        for team in mannschaften {
            guard let url = URL(string: "https://www.fotball.no/fotballdata/lag/hjem/?fiksId=\(team)"),
                  let html = await kalenderLaden(url) else { continue }
            let links = LigenAktualisierung.treffer(#"turnering/[a-z]+/\?fiksId=(\d+)[^>]*>\s*([^<]{3,80}?)\s*<"#, in: html)
            if let treffer = links.first(where: { $0.count == 2 && $0[1].compare(liga, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
                return treffer[0]
            }
        }
        return nil
    }

    private static func kalenderLaden(_ url: URL) async -> String? {
        if let zuletzt = kalenderLetzterAbruf {
            let warten = 1 - Date.now.timeIntervalSince(zuletzt)
            if warten > 0 { try? await Task.sleep(for: .seconds(warten)) }
        }
        kalenderLetzterAbruf = .now
        var anfrage = URLRequest(url: url, timeoutInterval: 60)
        anfrage.setValue(AppKennung.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (daten, antwort) = try? await URLSession.shared.data(for: anfrage),
              (antwort as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return String(data: daten, encoding: .utf8)
    }

    /// Beginn der laufenden Spielzeit: 1. Januar (Ligen im Kalenderjahr) bzw. 1. Juli
    private static func kalenderSaisonbeginn(_ ligaID: String) -> Date {
        let kalenderjahr = Ligenverzeichnis.laender.flatMap(\.ligen).first { $0.id == ligaID }
            .flatMap { TabellenDienst.quelle(fuer: $0)?.0.kalenderjahr } ?? false
        let jahr = kalenderjahr ? Saison.aktuellesKalenderjahr : Saison.aktuell.startJahr
        var teile = DateComponents(year: jahr, month: kalenderjahr ? 1 : 7, day: 1)
        teile.timeZone = TimeZone(identifier: "UTC")
        return Calendar(identifier: .gregorian).date(from: teile) ?? .distantPast
    }

    /// Liest die Spiele aus Kalenderdateien.
    /// `nurLiga`: nur Einträge, deren Beschreibung mit diesem Liganamen beginnt (Mannschaftskalender enthalten auch Pokal- und Testspiele)
    nonisolated static func kalenderAuslesen(_ texte: [String], ligaID: String, ligaName: String, ab: Date, zone: TimeZone,
                                            kandidaten: [Verein], nurLiga: String?) -> [Spiel] {
        struct Roh { let uid: String; let anstoss: Date; let heim: String; let gast: String; let tore: (Int, Int)?; let runde: Int?; let ort: String? }
        var gesehen: Set<String> = []
        var rohe: [Roh] = []
        for roh in texte {
            // Lange Zeilen sind umbrochen (Fortsetzung beginnt mit einem Leerzeichen)
            let text = roh.replacingOccurrences(of: "\r\n ", with: "").replacingOccurrences(of: "\n ", with: "").replacingOccurrences(of: "\r", with: "")
            for block in text.components(separatedBy: "BEGIN:VEVENT").dropFirst() {
                /// Zusätze vor dem Doppelpunkt (z. B. „;TZID=Europe/Oslo“) und Wert eines Feldes
                func feld(_ name: String) -> (zusatz: String, wert: String)? {
                    guard let teile = LigenAktualisierung.treffer("(?m)^" + name + "([^:\\n]*):(.*)$", in: block).first,
                          teile.count == 2 else { return nil }
                    return (teile[0], teile[1].trimmingCharacters(in: .whitespaces))
                }
                guard let uid = feld("UID")?.wert, let summary = feld("SUMMARY")?.wert,
                      let beginn = feld("DTSTART"), let anstoss = kalenderDatum(beginn.wert, zusatz: beginn.zusatz, zone: zone),
                      anstoss >= ab else { continue }
                // Abgesagte, verlegte oder unterbrochene Spiele („⚠️ Postponed: …“) weglassen – der neue Termin kommt eigens
                // (Das Warnzeichen kommt mit oder ohne Bildzeichen-Zusatz – darum auf das Zeichen selbst prüfen)
                if summary.unicodeScalars.first == "\u{26A0}" { continue }
                // Show-Spiele wie „MLS All-Stars - Liga MX All-Stars“
                if summary.localizedCaseInsensitiveContains("All-Star") { continue }
                var runde: Int?
                if let nurLiga {
                    let beschreibung = feld("DESCRIPTION")?.wert ?? ""
                    guard beschreibung.lowercased().hasPrefix(nurLiga.lowercased()) else { continue }
                    runde = LigenAktualisierung.treffer(#"\((?:runde|round) (\d+)\)"#, in: beschreibung).first?.first.flatMap { Int($0) }
                }
                // „Heim - Gast (2-1)“ (fixtur.es) oder „Heim - Gast“
                guard let paar = LigenAktualisierung.treffer(#"^(.+?) - (.+?)(?:\s+\((\d+)-(\d+)\))?\s*$"#, in: summary).first,
                      paar.count >= 2 else { continue }
                let heim = kalenderName(paar[0]), gast = kalenderName(paar[1])
                // Mannschaftskalender: jedes Spiel steht in beiden Kalendern
                let schluessel = "\(heim)|\(gast)|\(Int(anstoss.timeIntervalSince1970 / 86_400))"
                guard gesehen.insert(schluessel).inserted else { continue }
                let tore = paar.count >= 4 ? Int(paar[2]).flatMap { h in Int(paar[3]).map { (h, $0) } } : nil
                let ort = feld("LOCATION")?.wert.replacingOccurrences(of: "\\,", with: ",")
                rohe.append(Roh(uid: uid, anstoss: anstoss, heim: heim, gast: gast, tore: tore, runde: runde,
                                ort: ort?.isEmpty == false ? ort : nil))
            }
        }
        // Alle Namen auf einmal zuordnen (Schutz vor Doppel-Zuordnungen)
        let namen = namenZuordnen(Set(rohe.flatMap { [$0.heim, $0.gast] }), kandidaten)
        return rohe.map { r in
            Spiel(id: "ics-" + r.uid, ligaID: ligaID, ligaName: ligaName, anstoss: r.anstoss,
                  heim: namen[r.heim] ?? r.heim, gast: namen[r.gast] ?? r.gast,
                  toreHeim: r.tore?.0, toreGast: r.tore?.1, beendet: r.tore != nil, spieltag: r.runde, ort: r.ort)
        }
    }

    /// Namen aus dem Kalender vereinheitlichen:
    /// • norwegische Kalender hängen die Mannschaft an: „Sogndal Menn Senior A“ / „Eidsvold TF Menn Senior 1“ → „Sogndal“ / „Eidsvold TF“
    /// • fixtur.es kürzt israelische Vereine ab: „H. Haifa“ → „Hapoel Haifa“, „M. Tel Aviv“ → „Maccabi Tel Aviv“
    nonisolated private static func kalenderName(_ name: String) -> String {
        var text = name.replacingOccurrences(of: "\\,", with: ",")
            .replacingOccurrences(of: #"\s+Menn(\s+Senior\s+[A-Z0-9])?$"#, with: "", options: .regularExpression)
        if text.hasPrefix("H. ") { text = "Hapoel " + text.dropFirst(3) }
        if text.hasPrefix("M. ") { text = "Maccabi " + text.dropFirst(3) }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// „20260808T181500Z“ (Weltzeit), „20270404T150000“ mit Zusatz „;TZID=Europe/Oslo“ (Ortszeit) oder nur das Datum.
    /// Ohne Uhrzeit (nur Datum oder 00:00 Weltzeit) gilt 15:00 Uhr Ortszeit.
    nonisolated static func kalenderDatum(_ wert: String, zusatz: String, zone: TimeZone) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        if wert.count == 8 || wert.hasSuffix("T000000Z") {
            format.timeZone = zone
            format.dateFormat = "yyyyMMddHHmm"
            return format.date(from: String(wert.prefix(8)) + "1500")
        }
        if wert.hasSuffix("Z") {
            format.timeZone = TimeZone(identifier: "UTC")
            format.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        } else {
            let tzid = LigenAktualisierung.treffer(#"TZID=([^:;]+)"#, in: zusatz).first?.first
            format.timeZone = tzid.flatMap { TimeZone(identifier: $0) } ?? zone
            format.dateFormat = "yyyyMMdd'T'HHmmss"
        }
        return format.date(from: wert)
    }
}
