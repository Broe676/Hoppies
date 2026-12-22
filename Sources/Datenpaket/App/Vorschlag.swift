import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Ein Eintrag in einer Vorschlagsliste, z. B. ein Verein mit Land.
struct Vorschlag: Identifiable, Hashable {
    let name: String
    /// Zusatzinfo, z. B. "Deutschland" oder "Nationalmannschaft"
    let zusatz: String?
    /// Dateiname des Vereinswappens, falls vorhanden
    var wappen: String? = nil

    var id: String { name + "|" + (zusatz ?? "") }
}

/// Lädt die Vorschlagslisten für Mannschaften und Wettbewerbe.
/// Quellen: Wikipedia/Wikidata (Vereinsverzeichnis) und openfootball (weitere Vereine, CC0).
enum Vorschlaege {

    /// Alle Vereine + Nationalmannschaften, alphabetisch sortiert (immer aktuell, siehe `VereinsDaten`)
    static var mannschaften: [Vorschlag] {
        VereinsDaten.shared.mannschaftsVorschlaege
    }

    /// Baut die Vorschlagsliste aus dem Vereinsverzeichnis + weiteren Vereinen + Nationalmannschaften
    static func mannschaften(aus verzeichnis: [Verein]) -> [Vorschlag] {
        (verzeichnisVorschlaege(verzeichnis) + vereine + nationalteams)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Alle aktuellen Wettbewerbe (Ligen, Pokale, Turniere)
    static let wettbewerbe: [Vorschlag] = {
        var namen: [String] = ladeJSON("Wettbewerbe") ?? []
        namen.append(String(localized: "Freundschaftsspiel"))
        return namen
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { Vorschlag(name: $0, zusatz: nil) }
    }()

    // MARK: - Passende Vorschläge zum Heimteam

    /// Landespokal je Land
    private static let pokale: [String: [String]] = [
        "DE": ["DFB-Pokal"], "GB-ENG": ["FA Cup", "EFL Cup"], "ES": ["Copa del Rey"], "IT": ["Coppa Italia"],
        "FR": ["Coupe de France"], "NL": ["KNVB-Pokal"], "PT": ["Taça de Portugal"], "BE": ["Belgischer Pokal"],
        "AT": ["ÖFB-Cup"], "CH": ["Schweizer Cup"], "GB-SCT": ["Scottish Cup", "Scottish League Cup"],
        "TR": ["Türkischer Pokal"], "DK": ["Dänischer Pokal"], "PL": ["Polnischer Pokal"], "CZ": ["Tschechischer Pokal"],
        "GR": ["Griechischer Pokal"]
    ]

    /// Europapokale
    private static let europapokale = ["UEFA Champions League", "UEFA Europa League", "UEFA Conference League"]

    /// Wettbewerbe passend zum Heimteam: erst seine Liga, dann der Pokal des Landes, dann Europapokale
    static func wettbewerbeEmpfohlen(fuer heimteam: String) -> [Vorschlag] {
        var namen: [String] = []
        if let verein = Vereinsverzeichnis.verein(heimteam) {
            if verein.hatLiga { namen.append(verein.liga) }
            namen += pokale[verein.land] ?? [String(localized: "Landespokal")]
            // Unterklassige deutsche Vereine spielen meist im Pokal ihres Landesverbands
            if verein.land == "DE" && verein.stufe >= 3 { namen.append(String(localized: "Landespokal")) }
        }
        namen += europapokale
        // Testspiele gibt es für jeden – immer mit anbieten
        namen.append(String(localized: "Freundschaftsspiel"))
        // Kein Verein (z. B. eine Nationalmannschaft): die Turniere der Nationalteams vorschlagen
        if Vereinsverzeichnis.verein(heimteam) == nil {
            namen += Pokal.nationalteams.map(\.anzeigeName)
        }
        var gesehen = Set<String>()
        return namen.filter { gesehen.insert($0).inserted }.map { Vorschlag(name: $0, zusatz: nil) }
    }

    /// Gastteams passend zum Heimteam: alle anderen Vereine seiner Liga
    static func gastteamsEmpfohlen(fuer heimteam: String) -> [Vorschlag] {
        guard let verein = Vereinsverzeichnis.verein(heimteam), verein.hatLiga else { return [] }
        return Vereinsverzeichnis.alle
            .filter { $0.land == verein.land && $0.liga == verein.liga && $0.name != verein.name }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { Vorschlag(name: $0.name, zusatz: $0.liga, wappen: $0.wappen) }
    }

    // MARK: - Laden

    /// Vereine aus dem Vereinsverzeichnis – mit Liga (und Land, wenn nicht Deutschland) als Zusatz
    private static func verzeichnisVorschlaege(_ verzeichnis: [Verein]) -> [Vorschlag] {
        verzeichnis.map { verein in
            let teile = [verein.hatLiga ? verein.liga : nil, verein.land == "DE" ? nil : verein.landName].compactMap { $0 }
            return Vorschlag(name: verein.name, zusatz: teile.isEmpty ? nil : teile.joined(separator: " · "), wappen: verein.wappen)
        }
    }

    /// Internationale Vereine aus Vereine.json – Format: [["Name", "Ländercode"], ...]
    private static var vereine: [Vorschlag] {
        let eintraege: [[String]] = ladeJSON("Vereine") ?? []
        return eintraege.compactMap { eintrag in
            guard let name = eintrag.first else { return nil }
            let land = eintrag.count > 1 ? landName(fuer: eintrag[1]) : nil
            return Vorschlag(name: name, zusatz: land)
        }
    }

    /// Nationalmannschaften aus der Länderliste des Systems (in Gerätesprache)
    private static var nationalteams: [Vorschlag] {
        let zusatz = String(localized: "Nationalmannschaft")
        // Nur echte Länder mit zweistelligem Code (z. B. "DE"), keine Kontinente
        var namen = Locale.Region.isoRegions
            .map(\.identifier)
            .filter { $0.count == 2 && $0.allSatisfy(\.isLetter) }
            .compactMap { Locale.current.localizedString(forRegionCode: $0) }
        // Im Fußball spielen diese Landesteile mit eigenen Teams
        namen += ["eng", "sco", "wal", "nir"].map { landName(fuer: $0) }
        return Set(namen).map { Vorschlag(name: $0, zusatz: zusatz) }
    }

    /// Wandelt einen Ländercode aus den Daten in einen lesbaren Namen um
    static func landName(fuer code: String) -> String {
        switch code {
        case "eng": String(localized: "England")
        case "sco": String(localized: "Schottland")
        case "wal": String(localized: "Wales")
        case "nir": String(localized: "Nordirland")
        case "kos": Locale.current.localizedString(forRegionCode: "XK") ?? "Kosovo"
        default: Locale.current.localizedString(forRegionCode: code.uppercased()) ?? code.uppercased()
        }
    }

    /// Liest eine JSON-Datei aus der App
    private static func ladeJSON<T: Decodable>(_ name: String) -> T? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json"),
              let daten = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: daten)
    }
}
