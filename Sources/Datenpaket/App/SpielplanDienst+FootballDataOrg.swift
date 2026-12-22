import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// football-data.org: kostenloser Zugang (mit Schlüssel) für 12 große Wettbewerbe – komplette Spielpläne
/// mit dem Hinweis, ob die Anstoßzeit schon festgelegt ist.
/// Wird nur im GitHub-Generator genutzt: Der Schlüssel liegt dort als geheime Einstellung (FOOTBALL_DATA_ORG_KEY),
/// nie in der App.
extension SpielplanDienst {
    nonisolated static let footballDataOrgLigen: [String: String] = [
        "DE|Bundesliga": "BL1", "GB-ENG|Premier League": "PL", "GB-ENG|Championship": "ELC", "ES|LaLiga": "PD",
        "IT|Serie A": "SA", "FR|Ligue 1": "FL1", "NL|Eredivisie": "DED", "PT|Primeira Liga": "PPL",
        "BR|Série A": "BSA"
        // Champions League bewusst nicht: dort fehlen die Rundennamen der Ligaphase, die die Tabelle braucht
    ]

    nonisolated static var footballDataOrgSchluessel: String? {
        let wert = ProcessInfo.processInfo.environment["FOOTBALL_DATA_ORG_KEY"]?.trimmingCharacters(in: .whitespaces)
        return wert?.isEmpty == false ? wert : nil
    }

    private nonisolated struct FDOAntwort: Decodable {
        struct Team: Decodable { let name: String?; let shortName: String? }
        struct Tore: Decodable { let home: Int?; let away: Int? }
        struct Stand: Decodable { let fullTime: Tore?; let duration: String? }
        struct Match: Decodable {
            let utcDate: String
            let status: String
            let matchday: Int?
            let stage: String?
            let homeTeam: Team
            let awayTeam: Team
            let score: Stand?
        }
        let matches: [Match]
    }

    /// Zeitpunkt des letzten Abrufs – kostenlos sind höchstens 10 Abrufe pro Minute
    @MainActor private static var fdoLetzterAbruf: Date?

    static func ladeFootballDataOrg(_ ligaID: String, ligaName: String, kandidaten: [Verein]) async -> [Spiel] {
        guard let schluessel = footballDataOrgSchluessel,
              let kuerzel = footballDataOrgLigen[ligaID],
              let url = URL(string: "https://api.football-data.org/v4/competitions/\(kuerzel)/matches?season=\(Saison.aktuell.startJahr)")
        else { return [] }
        if let zuletzt = fdoLetzterAbruf {
            let warten = 7 - Date.now.timeIntervalSince(zuletzt)
            if warten > 0 { try? await Task.sleep(for: .seconds(warten)) }
        }
        fdoLetzterAbruf = .now
        var anfrage = URLRequest(url: url, timeoutInterval: 60)
        anfrage.setValue(schluessel, forHTTPHeaderField: "X-Auth-Token")
        guard let (daten, antwort) = try? await URLSession.shared.data(for: anfrage),
              (antwort as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return await Hintergrund.ausfuehren {
            guard let liste = try? JSONDecoder().decode(FDOAntwort.self, from: daten) else { return [] }
            // Alle Namen auf einmal zuordnen (Schutz vor Doppel-Zuordnungen)
            let namen = namenZuordnen(Set(liste.matches.flatMap { [$0.homeTeam.name, $0.awayTeam.name].compactMap { $0 } }), kandidaten)
            return liste.matches.compactMap { m -> Spiel? in
                // Abgesagte Spiele und Platzhalter ohne Teams weglassen
                guard !["CANCELLED", "AWARDED"].contains(m.status), let datum = datumAusISO(m.utcDate),
                      let heimRoh = m.homeTeam.name, let gastRoh = m.awayTeam.name else { return nil }
                let heim = namen[heimRoh] ?? heimRoh, gast = namen[gastRoh] ?? gastRoh
                let fertig = m.status == "FINISHED"
                return Spiel(id: "fdo-\(ligaID)-\(heim)-\(gast)", ligaID: ligaID, ligaName: ligaName, anstoss: datum,
                             heim: heim, gast: gast,
                             toreHeim: fertig ? m.score?.fullTime?.home : nil, toreGast: fertig ? m.score?.fullTime?.away : nil,
                             beendet: fertig, spieltag: m.matchday)
            }
        }
    }
}
