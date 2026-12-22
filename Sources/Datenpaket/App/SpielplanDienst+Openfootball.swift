import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// openfootball (GitHub): freie Spielpläne der 1./2. Ligen vieler Länder
extension SpielplanDienst {
    // MARK: - openfootball

    /// Länderkürzel bei openfootball (sonst der Ländercode in Kleinbuchstaben)
    static let openfootballLaender: [String: String] = ["GB-ENG": "en", "GB-SCT": "sco", "GB-WLS": "wal", "GB-NIR": "nir"]

    /// Pfad der openfootball-Datei einer Liga, z. B. „2026-27/de.1“ – nur, wenn die Liga die einzige ihrer Spielklasse im Land ist
    static func openfootballPfad(fuer ligaID: String) -> String? {
        let teile = ligaID.components(separatedBy: "|")
        guard let landCode = teile.first,
              let land = Ligenverzeichnis.laender.first(where: { $0.code == landCode }),
              let liga = land.ligen.first(where: { $0.id == ligaID }),
              land.ligen.filter({ $0.stufe == liga.stufe }).count == 1 else { return nil }
        let kuerzel = openfootballLaender[landCode] ?? landCode.lowercased()
        let kalenderjahr = TabellenDienst.quelle(fuer: liga)?.0.kalenderjahr ?? false
        let saison = Saison.aktuell
        let ordner = kalenderjahr ? String(Saison.aktuellesKalenderjahr) : "\(saison.startJahr)-" + String(format: "%02d", (saison.startJahr + 1) % 100)
        return "\(ordner)/\(kuerzel).\(liga.stufe)"
    }

    /// Pfad, falls die Datei nicht kürzlich als fehlend erkannt wurde
    func openfootballVerfuegbar(_ ligaID: String) -> String? {
        guard let pfad = Self.openfootballPfad(fuer: ligaID) else { return nil }
        if let geprueft = openfootballFehlt[pfad], Date.now.timeIntervalSince(geprueft) < 7 * 24 * 60 * 60 { return nil }
        return pfad
    }

    func openfootballFehltMerken(_ pfad: String) {
        openfootballFehlt[pfad] = .now
        UserDefaults.standard.set(openfootballFehlt, forKey: "openfootballFehlt")
    }

    nonisolated struct OFAntwort: Decodable {
        struct Match: Decodable {
            /// Ergebnis – entweder {"ft": [2, 1], "ht": …} oder kurz [2, 1]
            struct Stand: Decodable {
                let ft: [Int]?
                private enum Schluessel: String, CodingKey { case ft }
                init(from decoder: Decoder) throws {
                    if let kurz = try? decoder.singleValueContainer().decode([Int].self) {
                        ft = kurz
                    } else {
                        ft = try decoder.container(keyedBy: Schluessel.self).decodeIfPresent([Int].self, forKey: .ft)
                    }
                }
            }
            let round: String?
            let date: String
            let time: String?
            let team1: String
            let team2: String
            let score: Stand?
        }
        let matches: [Match]

        private enum Schluessel: String, CodingKey { case matches }
        nonisolated struct Leer: Decodable {}

        /// Liest Spiel für Spiel – ein ungewöhnlicher Eintrag verwirft nicht die ganze Datei
        init(from decoder: Decoder) throws {
            var liste = try decoder.container(keyedBy: Schluessel.self).nestedUnkeyedContainer(forKey: .matches)
            var ergebnis: [Match] = []
            while !liste.isAtEnd {
                if let spiel = try? liste.decode(Match.self) { ergebnis.append(spiel) } else { _ = try? liste.decode(Leer.self) }
            }
            matches = ergebnis
        }
    }

    /// Zeitzone für die Anstoßzeiten (openfootball gibt Ortszeit an)
    nonisolated static func zeitzone(_ landCode: String) -> TimeZone {
        let zonen = ["GB-ENG": "Europe/London", "GB-SCT": "Europe/London", "GB-WLS": "Europe/London", "GB-NIR": "Europe/London",
                     "PT": "Europe/Lisbon", "IE": "Europe/Dublin", "TR": "Europe/Istanbul", "GR": "Europe/Athens",
                     "BR": "America/Sao_Paulo", "FI": "Europe/Helsinki", "RO": "Europe/Bucharest", "BG": "Europe/Sofia", "UA": "Europe/Kyiv"]
        return TimeZone(identifier: zonen[landCode] ?? "Europe/Berlin") ?? .current
    }


    /// Lädt eine openfootball-Datei. Gibt es sie nicht, wird das eine Woche lang gemerkt (leere Liste).
    func ladeOpenfootball(_ pfad: String, ligaID: String, ligaName: String, kandidaten: [Verein]) async -> [Spiel] {
        guard let url = Fernsteuerung.url(.openfootball, ["pfad": pfad]) else { return [] }
        var anfrage = URLRequest(url: url, timeoutInterval: 30)
        anfrage.setValue(AppKennung.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (daten, antwort) = try? await URLSession.shared.data(for: anfrage) else { return [] }
        guard (antwort as? HTTPURLResponse)?.statusCode == 200 else {
            if (antwort as? HTTPURLResponse)?.statusCode == 404 { openfootballFehltMerken(pfad) }
            return []
        }
        // Auswerten im Hintergrund
        return await Hintergrund.ausfuehren {
            Self.openfootballAuswerten(daten, ligaID: ligaID, ligaName: ligaName, kandidaten: kandidaten)
        }
    }

    /// Wandelt eine openfootball-Datei in Spiele der App um
    nonisolated private static func openfootballAuswerten(_ daten: Data, ligaID: String, ligaName: String, kandidaten: [Verein]) -> [Spiel] {
        guard let inhalt = try? JSONDecoder().decode(OFAntwort.self, from: daten) else { return [] }
        let formatierer = DateFormatter()
        formatierer.locale = Locale(identifier: "en_US_POSIX")
        formatierer.timeZone = Self.zeitzone(ligaID.components(separatedBy: "|").first ?? "")
        formatierer.dateFormat = "yyyy-MM-dd HH:mm"
        return inhalt.matches.compactMap { m in
            // Ohne Uhrzeit: 15:00 Uhr Ortszeit
            let zeit = String((m.time ?? "15:00").prefix(5))
            guard let anstoss = formatierer.date(from: "\(m.date) \(zeit)") else { return nil }
            let heim = Self.name(m.team1, kandidaten), gast = Self.name(m.team2, kandidaten)
            let tore = m.score?.ft
            let spieltag = m.round.flatMap { Int($0.filter(\.isNumber)) }
            return Spiel(id: "of-\(ligaID)-\(heim)-\(gast)", ligaID: ligaID, ligaName: ligaName, anstoss: anstoss,
                         heim: heim, gast: gast,
                         toreHeim: tore?.count == 2 ? tore?[0] : nil, toreGast: tore?.count == 2 ? tore?[1] : nil,
                         beendet: tore?.count == 2, spieltag: spieltag)
        }
    }
}
