import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// fixturedownload.com: JSON-Feeds für einige Ligen ohne andere freie Quelle
/// (nur private, nicht-kommerzielle Nutzung – vor einer Store-Veröffentlichung Erlaubnis einholen)
extension SpielplanDienst {
    nonisolated struct FDSpiel: Decodable {
        let RoundNumber: Int?
        let DateUtc: String
        let Location: String?
        let HomeTeam: String
        let AwayTeam: String
        let HomeTeamScore: Int?
        let AwayTeamScore: Int?
    }

    /// Kompletter Spielplan von fixturedownload.com (Datum in UTC, Spielort, Ergebnis)
    static func ladeFixtureDownload(_ kennung: String, ligaID: String, ligaName: String, kandidaten: [Verein]) async -> [Spiel] {
        guard let url = Fernsteuerung.url(.fixtureDownload, ["kennung": kennung]),
              let daten = try? await abrufen(url) else { return [] }
        // Auswerten im Hintergrund
        return await Hintergrund.ausfuehren {
            fixtureDownloadAuswerten(daten, ligaID: ligaID, ligaName: ligaName, kandidaten: kandidaten)
        }
    }

    /// Wandelt den fixturedownload-Feed in Spiele der App um
    nonisolated private static func fixtureDownloadAuswerten(_ daten: Data, ligaID: String, ligaName: String, kandidaten: [Verein]) -> [Spiel] {
        guard let liste = try? JSONDecoder().decode([FDSpiel].self, from: daten) else { return [] }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss'Z'"
        // Platzhalter künftiger Runden („To be announced“) weglassen
        return liste.compactMap { m in
            guard let anstoss = format.date(from: m.DateUtc), !m.HomeTeam.lowercased().hasPrefix("to be") else { return nil }
            let heim = name(m.HomeTeam, kandidaten), gast = name(m.AwayTeam, kandidaten)
            let fertig = m.HomeTeamScore != nil && m.AwayTeamScore != nil
            return Spiel(id: "fd-\(ligaID)-\(heim)-\(gast)", ligaID: ligaID, ligaName: ligaName, anstoss: anstoss,
                         heim: heim, gast: gast, toreHeim: m.HomeTeamScore, toreGast: m.AwayTeamScore,
                         beendet: fertig, spieltag: m.RoundNumber, ort: m.Location)
        }
    }
}
