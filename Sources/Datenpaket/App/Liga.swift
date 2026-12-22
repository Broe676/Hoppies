import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Eine Liga mit ihren Vereinen, z. B. "Regionalliga West"
struct Liga: Identifiable, Hashable {
    let name: String
    /// Spielklasse: 1 = höchste Liga des Landes
    let stufe: Int
    let landCode: String
    let vereine: [Verein]

    var id: String { landCode + "|" + name }
}

/// Ein Land mit all seinen Ligen
struct LigaLand: Identifiable, Hashable {
    /// Ländercode, z. B. "DE"
    let code: String
    let ligen: [Liga]

    var id: String { code }

    /// Ländername in der Sprache des Geräts, z. B. "Deutschland"
    var name: String {
        Laendernamen.name(fuer: code)
    }

    /// Flaggen-Emoji, z. B. 🇩🇪
    var flagge: String {
        Laendernamen.flagge(fuer: code)
    }

    var anzahlVereine: Int {
        ligen.reduce(0) { $0 + $1.vereine.count }
    }

    /// Alle vorhandenen Spielklassen, von oben nach unten
    var stufen: [Int] {
        Array(Set(ligen.map(\.stufe))).sorted()
    }

    /// Ligen einer Spielklasse, alphabetisch
    func ligen(stufe: Int) -> [Liga] {
        ligen.filter { $0.stufe == stufe }
    }
}

/// Stellt alle Länder mit ihren Ligen zusammen – automatisch aus dem Vereinsverzeichnis.
enum Ligenverzeichnis {

    /// Alle Länder (immer aktuell, siehe `VereinsDaten`)
    static var laender: [LigaLand] {
        VereinsDaten.shared.laender
    }

    /// Baut die Länderliste: Deutschland zuerst, danach alphabetisch.
    /// Vereine ohne aktuelle Liga (z. B. Absteiger) werden nicht angezeigt.
    static func laender(aus vereine: [Verein]) -> [LigaLand] {
        Dictionary(grouping: vereine.filter(\.hatLiga), by: \.land)
            .map { code, vereine in land(code, aus: vereine) }
            .sorted { erstes, zweites in
                if erstes.code == "DE" { return true }
                if zweites.code == "DE" { return false }
                return erstes.name.localizedStandardCompare(zweites.name) == .orderedAscending
            }
    }

    /// Gruppiert Vereine nach Liga und sortiert alles
    private static func land(_ code: String, aus vereine: [Verein]) -> LigaLand {
        let gruppen = Dictionary(grouping: vereine, by: \.liga)
        let ligen = gruppen.map { name, vereine in
            Liga(
                name: name,
                stufe: vereine.first?.stufe ?? 99,
                landCode: code,
                vereine: vereine.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            )
        }
        .sorted { ($0.stufe, $0.name) < ($1.stufe, $1.name) }
        return LigaLand(code: code, ligen: ligen)
    }
}

/// Kontinente für die Ligen-Übersicht.
/// Eingeteilt nach Erdteilen – Länder, die im Fußball zur UEFA gehören (z. B. Türkei, Israel, Kasachstan),
/// stehen bei Europa. Australien steht bei Ozeanien.
enum Kontinent: String, CaseIterable, Identifiable, Hashable {
    case europa, asien, afrika, nordamerika, suedamerika, ozeanien

    var id: String { rawValue }

    var name: String {
        switch self {
        case .europa: String(localized: "Europa")
        case .asien: String(localized: "Asien")
        case .afrika: String(localized: "Afrika")
        case .nordamerika: String(localized: "Nord- & Mittelamerika")
        case .suedamerika: String(localized: "Südamerika")
        case .ozeanien: String(localized: "Ozeanien")
        }
    }

    /// Passendes Weltkugel-Symbol
    var symbol: String {
        switch self {
        case .europa, .afrika: "globe.europe.africa.fill"
        case .asien, .ozeanien: "globe.asia.australia.fill"
        case .nordamerika, .suedamerika: "globe.americas.fill"
        }
    }

    /// Zu welchem Kontinent gehört ein Land? Alles, was hier nicht steht, ist Europa.
    static func fuer(_ landCode: String) -> Kontinent {
        zuordnung[landCode] ?? .europa
    }

    private static let zuordnung: [String: Kontinent] = {
        var liste: [String: Kontinent] = [:]
        let asien = "AE AF BD BH BN BT CN HK ID IN IQ IR JO JP KG KH KP KR KW LA LB LK MM MN MO MV MY NP OM PH PK PS QA SA SG SY TH TJ TL TM TW UZ VN YE"
        let afrika = "AO BF BI BJ BW CD CF CG CI CM CV DJ DZ EG ER ET GA GH GM GN GQ GW KE KM LR LS LY MA MG ML MR MU MW MZ NA NE NG RW SC SD SL SN SO SS ST SZ TD TG TN TZ UG ZA ZM ZW"
        let nordamerika = "AG AI AW BB BM BS BZ CA CR CU CW DM DO GD GT HN HT JM KN KY LC MS MX NI PA PR SV TC TT US VC VG VI"
        let suedamerika = "AR BO BR CL CO EC GF GY PE PY SR UY VE"
        let ozeanien = "AS AU CK FJ NC NZ PF PG SB TO VU WS"
        for (codes, kontinent) in [(asien, Kontinent.asien), (afrika, .afrika), (nordamerika, .nordamerika), (suedamerika, .suedamerika), (ozeanien, .ozeanien)] {
            for code in codes.split(separator: " ") { liste[String(code)] = kontinent }
        }
        return liste
    }()
}

extension LigaLand {
    var kontinent: Kontinent { .fuer(code) }
}
