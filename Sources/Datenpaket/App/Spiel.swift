import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Ein Spiel aus dem Spielplan (vergangen oder zukünftig)
struct Spiel: Codable, Identifiable, Hashable {
    let id: String
    /// Liga-ID wie in `Liga.id`, z. B. "DE|Bundesliga"
    let ligaID: String
    let ligaName: String
    let anstoss: Date
    /// Namen wie im Vereinsverzeichnis (falls zugeordnet), sonst wie vom Dienst geliefert
    let heim: String
    let gast: String
    let toreHeim: Int?
    let toreGast: Int?
    let beendet: Bool
    let spieltag: Int?
    /// Name der Runde (Pokale), z. B. „Achtelfinale“ – fehlt bei Ligaspielen
    var runde: String? = nil
    /// Spielort laut Quelle, z. B. „Burgwall, 28779 Bremen“ – für Heimteams ohne bekanntes Stadion
    var ort: String? = nil
    /// Entscheidung nach 90 Minuten: „n. V.“ (nach Verlängerung) oder „i. E. 4:3“ (im Elfmeterschießen)
    var entscheidung: String? = nil

    var ergebnis: String? {
        guard let toreHeim, let toreGast else { return nil }
        return "\(toreHeim):\(toreGast)"
    }

    /// Dasselbe Spiel mit anderem Anstoß (z. B. selbst festgelegter Termin)
    func mitAnstoss(_ neu: Date) -> Spiel {
        Spiel(id: id, ligaID: ligaID, ligaName: ligaName, anstoss: neu, heim: heim, gast: gast,
              toreHeim: toreHeim, toreGast: toreGast, beendet: beendet, spieltag: spieltag, runde: runde, ort: ort, entscheidung: entscheidung)
    }

    /// Text für die Entscheidung: nach Verlängerung oder im Elfmeterschießen (nur das Elfmeterschießen selbst)
    nonisolated static func entscheidungText(verlaengerung: Bool, elfmeter: (heim: Int, gast: Int)?) -> String? {
        if let elfmeter { return String(localized: "i. E. \(elfmeter.heim):\(elfmeter.gast)") }
        return verlaengerung ? String(localized: "n. V.") : nil
    }

    /// Ergebnis aus Sicht eines Teams (für die Form)
    func ausgang(fuer team: String) -> Ausgang? {
        guard beendet, let toreHeim, let toreGast else { return nil }
        let eigene = team == heim ? toreHeim : toreGast
        let fremde = team == heim ? toreGast : toreHeim
        if eigene > fremde { return .sieg }
        if eigene < fremde { return .niederlage }
        return .unentschieden
    }

    enum Ausgang: String, Codable {
        case sieg = "S", unentschieden = "U", niederlage = "N"
    }
}
