import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Die Datenquellen mit ihren Adressvorlagen.
/// Ändert eine Quelle ihre Adresse, wird sie hier geändert und mit `app-dateien-kopieren.sh` in den
/// GitHub-Generator übernommen – die Apps selbst bekommen ihre Daten aus dem Datenpaket.
nonisolated enum Datenquelle: String, CaseIterable, Sendable {
    case openLigaDB, openfootball, fixtureDownload, fupaLigaseite, fupaKalender, wikipedia

    /// Adressvorlage; Wörter in geschweiften Klammern werden beim Abruf eingesetzt
    var standard: String {
        switch self {
        case .openLigaDB: "https://api.openligadb.de"
        case .openfootball: "https://raw.githubusercontent.com/openfootball/football.json/master/{pfad}.json"
        case .fixtureDownload: "https://fixturedownload.com/feed/json/{kennung}"
        case .fupaLigaseite: "https://www.fupa.net/league/{liga}/standing"
        case .fupaKalender: "https://api.fupa.net/v1/teams/{team}/matches.ics"
        case .wikipedia: "https://{wiki}.wikipedia.org/w/index.php"
        }
    }
}

/// Liefert die Adressen der Datenquellen
nonisolated enum Fernsteuerung {

    /// Adressvorlage einer Quelle
    static func adresse(_ quelle: Datenquelle) -> String {
        quelle.standard
    }

    /// Adresse mit eingesetzten Platzhaltern, z. B. `url(.fupaKalender, ["team": "…"])`
    static func url(_ quelle: Datenquelle, _ werte: [String: String]) -> URL? {
        var text = adresse(quelle)
        for (schluessel, wert) in werte { text = text.replacingOccurrences(of: "{\(schluessel)}", with: wert) }
        return URL(string: text)
    }
}
