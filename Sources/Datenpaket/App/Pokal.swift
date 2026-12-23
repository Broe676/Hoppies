import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Ein Pokalwettbewerb (DFB-Pokal, Champions League …).
/// Die Kennung ist wie bei Ligen aufgebaut („DE|DFB-Pokal“, „EU|Champions League“), damit Spielplan,
/// Partie-Seite, „Spiele in der Nähe“ und der nächtliche Datenabgleich die Pokale genauso behandeln wie Ligen.
struct Pokal: Identifiable, Hashable {
    /// z. B. „DE|DFB-Pokal“ – „EU“ steht für die Europapokale
    let id: String
    let name: String
    let landCode: String
    /// Kürzel bei OpenLigaDB (Saison wird angehängt)
    let kuerzel: String
    let symbol: String
    /// Titelmuster der englischen Wikipedia-Saisonseite (Phase 3), z. B. „{saison} FA Cup“
    var wikiMuster: String? = nil
    /// Weitere Wikipedia-Seiten desselben Wettbewerbs (z. B. Gruppenphase und K.-o.-Phase auf eigenen Seiten)
    var weitereSeiten: [String] = []
    /// Frauenligen ohne Spielplan: Tabelle aus dieser englischen Wikipedia-Seite (z. B. „{saison} Women's Super League“)
    var tabellenSeite: String? = nil

    /// OpenLigaDB-Kürzel der laufenden Saison. Steht eine Jahreszahl im Kürzel („uel2026“),
    /// wird sie jede Saison automatisch angepasst („uel2027“) – kein Update nötig.
    var aktuellesKuerzel: String? {
        guard !kuerzel.isEmpty else { return nil }
        // Fest vorgegebene Saison („wm26/2026“) bleibt, wie sie ist
        if kuerzel.contains("/") { return kuerzel }
        guard let jahr = kuerzel.range(of: #"\d{4}$"#, options: .regularExpression) else { return kuerzel }
        return kuerzel[..<jahr.lowerBound] + String(Saison.aktuell.startJahr)
    }

    /// Phase 1: alle Pokale mit vollständigem Spielplan bei OpenLigaDB
    static let alle: [Pokal] = [
        Pokal(id: "DE|DFB-Pokal", name: "DFB-Pokal", landCode: "DE", kuerzel: "dfb", symbol: "trophy.fill"),
        Pokal(id: "EU|Champions League", name: "Champions League", landCode: "EU", kuerzel: "ucl", symbol: "star.circle.fill"),
        Pokal(id: "EU|Europa League", name: "Europa League", landCode: "EU", kuerzel: "uel2026", symbol: "star.circle"),
        Pokal(id: "EU|Conference League", name: "Conference League", landCode: "EU", kuerzel: "uecl2026", symbol: "star"),
        // Phase 3: nationale Pokale großer Länder Europas (englische Wikipedia)
        Pokal(id: "GB-ENG|FA Cup", name: "FA Cup", landCode: "GB-ENG", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} FA Cup"),
        Pokal(id: "ES|Copa del Rey", name: "Copa del Rey", landCode: "ES", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} Copa del Rey"),
        Pokal(id: "IT|Coppa Italia", name: "Coppa Italia", landCode: "IT", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} Coppa Italia"),
        Pokal(id: "FR|Coupe de France", name: "Coupe de France", landCode: "FR", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} Coupe de France"),
        Pokal(id: "NL|KNVB-Beker", name: "KNVB-Beker", landCode: "NL", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} KNVB Cup"),
        Pokal(id: "AT|ÖFB-Cup", name: "ÖFB-Cup", landCode: "AT", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} Austrian Cup"),
        Pokal(id: "CH|Schweizer Cup", name: "Schweizer Cup", landCode: "CH", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} Swiss Cup"),
        Pokal(id: "BE|Belgischer Pokal", name: "Belgischer Pokal", landCode: "BE", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} Belgian Cup"),
        Pokal(id: "GB-SCT|Scottish Cup", name: "Scottish Cup", landCode: "GB-SCT", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} Scottish Cup"),
        Pokal(id: "TR|Türkischer Pokal", name: "Türkischer Pokal", landCode: "TR", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} Turkish Cup"),
        // Phase 4: weitere Länder (englische Wikipedia, Vorlage „Football box“) – {jahr} bei Pokalen im Kalenderjahr
        Pokal(id: "GR|Griechischer Pokal", name: "Griechischer Pokal", landCode: "GR", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} Greek Football Cup"),
        Pokal(id: "PL|Polnischer Pokal", name: "Polnischer Pokal", landCode: "PL", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} Polish Cup"),
        Pokal(id: "NO|Norwegischer Pokal", name: "Norwegischer Pokal", landCode: "NO", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{jahr} Norwegian Football Cup"),
        Pokal(id: "UA|Ukrainischer Pokal", name: "Ukrainischer Pokal", landCode: "UA", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} Ukrainian Cup"),
        Pokal(id: "RO|Cupa României", name: "Cupa României", landCode: "RO", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} Cupa României"),
        Pokal(id: "HU|Magyar Kupa", name: "Magyar Kupa", landCode: "HU", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} Magyar Kupa"),
        Pokal(id: "IE|FAI Cup", name: "FAI Cup", landCode: "IE", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{jahr} FAI Cup"),
        Pokal(id: "US|U.S. Open Cup", name: "U.S. Open Cup", landCode: "US", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{jahr} U.S. Open Cup"),
        Pokal(id: "BR|Copa do Brasil", name: "Copa do Brasil", landCode: "BR", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{jahr} Copa do Brasil"),
        Pokal(id: "AR|Copa Argentina", name: "Copa Argentina", landCode: "AR", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{jahr} Copa Argentina"),
        Pokal(id: "JP|Emperor's Cup", name: "Emperor's Cup", landCode: "JP", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{jahr} Emperor's Cup"),
        Pokal(id: "SI|Slowenischer Pokal", name: "Slowenischer Pokal", landCode: "SI", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} Slovenian Football Cup"),
        Pokal(id: "BG|Bulgarischer Pokal", name: "Bulgarischer Pokal", landCode: "BG", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} Bulgarian Cup"),
        Pokal(id: "RU|Russischer Pokal", name: "Russischer Pokal", landCode: "RU", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{saison} Russian Cup"),
        Pokal(id: "FI|Finnischer Pokal", name: "Finnischer Pokal", landCode: "FI", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{jahr} Finnish Cup"),
        Pokal(id: "AU|Australia Cup", name: "Australia Cup", landCode: "AU", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{jahr} Australia Cup"),
        Pokal(id: "CL|Copa Chile", name: "Copa Chile", landCode: "CL", kuerzel: "", symbol: "trophy.fill", wikiMuster: "{jahr} Copa Chile")
    ] + nationalteams + frauen

    /// Frauenfußball (Kennung „W|…“): eigene Wettbewerbe, die Teams heißen wie bei der Quelle („… Frauen“) –
    /// sie werden nie mit den Männermannschaften gleichen Namens zusammengelegt
    static let frauen: [Pokal] = [
        Pokal(id: "W|Frauen-Bundesliga", name: "Frauen-Bundesliga", landCode: "W", kuerzel: "ffb1", symbol: "soccerball"),
        Pokal(id: "W|DFB-Pokal Frauen", name: "DFB-Pokal Frauen", landCode: "W", kuerzel: "dfbf", symbol: "trophy.fill"),
        Pokal(id: "W|Women's Champions League", name: "Women's Champions League", landCode: "W", kuerzel: "WCL", symbol: "star.circle.fill"),
        Pokal(id: "W|Women's Super League", name: "Women's Super League", landCode: "W", kuerzel: "", symbol: "soccerball",
              tabellenSeite: "{saison} Women's Super League"),
        Pokal(id: "W|Liga F", name: "Liga F", landCode: "W", kuerzel: "", symbol: "soccerball", tabellenSeite: "{saison} Liga F"),
        Pokal(id: "W|Serie A Femminile", name: "Serie A Femminile", landCode: "W", kuerzel: "", symbol: "soccerball",
              tabellenSeite: "{saison} Serie A (women)"),
        Pokal(id: "W|Première Ligue", name: "Première Ligue", landCode: "W", kuerzel: "", symbol: "soccerball",
              tabellenSeite: "{saison} Première Ligue")
    ]

    /// Frauenfußball-Wettbewerb
    var istFrauen: Bool { landCode == "W" }

    /// Wettbewerb mit Tabelle aus den Spieltagen (Europapokale, Frauenligen mit Spielplan)
    /// (der DFB-Pokal der Frauen ist ein reiner K.-o.-Wettbewerb und hat keine Tabelle)
    var hatSpieltagsTabelle: Bool { istEuropapokal || (istFrauen && !kuerzel.isEmpty && id != "W|DFB-Pokal Frauen") }

    /// Turniere der Nationalmannschaften (Kennung „INT|…“). WM und EM zeigen automatisch die kommende Ausgabe
    /// (mit Qualifikation), sobald es dazu Spiele gibt – sonst die letzte (siehe `Turnier`).
    static let nationalteams: [Pokal] = [
        Pokal(id: "INT|WM", name: "WM", landCode: "INT", kuerzel: "", symbol: "globe"),
        Pokal(id: "INT|EM", name: "EM", landCode: "INT", kuerzel: "", symbol: "globe.europe.africa"),
        Pokal(id: "INT|Nations League A", name: "Nations League A", landCode: "INT", kuerzel: "", symbol: "flag.2.crossed",
              wikiMuster: "{saison} UEFA Nations League A",
              weitereSeiten: ["{jahr2} UEFA Nations League Finals", "{saison} UEFA Nations League promotion/relegation play-offs"]),
        Pokal(id: "INT|Nations League B", name: "Nations League B", landCode: "INT", kuerzel: "", symbol: "flag.2.crossed", wikiMuster: "{saison} UEFA Nations League B",
              weitereSeiten: ["{saison} UEFA Nations League promotion/relegation play-offs"]),
        Pokal(id: "INT|Nations League C", name: "Nations League C", landCode: "INT", kuerzel: "", symbol: "flag.2.crossed", wikiMuster: "{saison} UEFA Nations League C",
              weitereSeiten: ["{saison} UEFA Nations League promotion/relegation play-offs"]),
        Pokal(id: "INT|Nations League D", name: "Nations League D", landCode: "INT", kuerzel: "", symbol: "flag.2.crossed", wikiMuster: "{saison} UEFA Nations League D")
    ]

    /// Turnier von Nationalmannschaften (WM, EM, Nations League …)
    var istNationalteams: Bool { landCode == "INT" }

    /// Name mit Jahr bei WM und EM („WM 2026“), sonst der normale Name
    var anzeigeName: String { Turnier.fuer(id)?.anzeigeName ?? name }

    /// Wikipedia-Datenmodul mit den Torjägern (WM, EM, Nations League) – bei der Nations League nur die eigene Liga
    var torjaegerModul: (titel: String, gruppe: String?)? {
        if let turnier = Turnier.fuer(id) {
            return ("Module:Goalscorers/data/" + (turnier == .wm ? "\(turnier.jahr) FIFA World Cup" : "UEFA Euro \(turnier.jahr)"), nil)
        }
        if istNationsLeague, let liga = id.last {
            return (WikipediaPokal.titel("Module:Goalscorers/data/{saison} UEFA Nations League"), String(liga))
        }
        return nil
    }

    /// Nations League: die Gruppen bekommen eigene Reiter
    var istNationsLeague: Bool { id.hasPrefix("INT|Nations League") }

    private static let nachID = Dictionary(uniqueKeysWithValues: alle.map { ($0.id, $0) })

    // MARK: - Landespokale (Phase 2, aus den FuPa-Kalendern)

    private static let schluesselLandespokale = "landespokale"

    /// Landespokale, die in den FuPa-Kalendern gefunden wurden (z. B. „Niedersachsenpokal (Amateure)“)
    static var landespokale: [Pokal] {
        (UserDefaults.standard.stringArray(forKey: schluesselLandespokale) ?? []).sorted().map {
            Pokal(id: "DE|" + $0, name: $0, landCode: "DE", kuerzel: "", symbol: "trophy")
        }
    }

    /// Neu gefundenen Landespokal merken
    static func landespokalMerken(_ name: String) {
        var namen = UserDefaults.standard.stringArray(forKey: schluesselLandespokale) ?? []
        guard !namen.contains(name) else { return }
        namen.append(name)
        UserDefaults.standard.set(namen, forKey: schluesselLandespokale)
    }

    /// Alle Pokale: feste (OpenLigaDB) und gefundene Landespokale
    static var alleMitLandespokalen: [Pokal] { alle + landespokale }

    static func mitID(_ id: String) -> Pokal? { nachID[id] ?? landespokale.first { $0.id == id } }

    /// Pokale eines Landes – DFB-Pokal zuerst, dann die Landespokale
    static func pokale(land: String) -> [Pokal] { alleMitLandespokalen.filter { $0.landCode == land } }

    /// Champions League, Europa League, Conference League
    static var europapokale: [Pokal] { pokale(land: "EU") }

    /// Europapokal mit Ligaphase (Tabelle) und K.-o.-Phase
    var istEuropapokal: Bool { landCode == "EU" }

    // MARK: - Fakten (Wikipedia)

    /// Hauptartikel für den Steckbrief: deutsche Wikipedia für Europapokale und DFB-Pokal, sonst englische
    private static let hauptartikel: [String: (wiki: String, titel: String)] = [
        "EU|Champions League": ("de", "UEFA Champions League"),
        "EU|Europa League": ("de", "UEFA Europa League"),
        "EU|Conference League": ("de", "UEFA Conference League"),
        "DE|DFB-Pokal": ("de", "DFB-Pokal"),
        "GB-ENG|FA Cup": ("en", "FA Cup"), "ES|Copa del Rey": ("en", "Copa del Rey"),
        "IT|Coppa Italia": ("en", "Coppa Italia"), "FR|Coupe de France": ("en", "Coupe de France"),
        "NL|KNVB-Beker": ("en", "KNVB Cup"), "AT|ÖFB-Cup": ("en", "Austrian Cup"),
        "CH|Schweizer Cup": ("en", "Swiss Cup"), "BE|Belgischer Pokal": ("en", "Belgian Cup"),
        "GB-SCT|Scottish Cup": ("en", "Scottish Cup"), "TR|Türkischer Pokal": ("en", "Turkish Cup"),
        "GR|Griechischer Pokal": ("en", "Greek Football Cup"), "PL|Polnischer Pokal": ("en", "Polish Cup"),
        "NO|Norwegischer Pokal": ("en", "Norwegian Football Cup"), "UA|Ukrainischer Pokal": ("en", "Ukrainian Cup"),
        "RO|Cupa României": ("en", "Cupa României"), "HU|Magyar Kupa": ("en", "Magyar Kupa"),
        "IE|FAI Cup": ("en", "FAI Cup"), "US|U.S. Open Cup": ("en", "U.S. Open Cup"),
        "BR|Copa do Brasil": ("en", "Copa do Brasil"), "AR|Copa Argentina": ("en", "Copa Argentina"),
        "JP|Emperor's Cup": ("en", "Emperor's Cup"), "SI|Slowenischer Pokal": ("en", "Slovenian Football Cup"),
        "BG|Bulgarischer Pokal": ("en", "Bulgarian Cup"), "RU|Russischer Pokal": ("en", "Russian Cup"),
        "FI|Finnischer Pokal": ("en", "Finnish Cup"), "AU|Australia Cup": ("en", "Australia Cup"),
        "CL|Copa Chile": ("en", "Copa Chile"),
        "INT|WM": ("en", "FIFA World Cup"), "INT|EM": ("en", "UEFA European Championship"),
        "INT|Nations League A": ("en", "UEFA Nations League"), "INT|Nations League B": ("en", "UEFA Nations League"),
        "INT|Nations League C": ("en", "UEFA Nations League"), "INT|Nations League D": ("en", "UEFA Nations League"),
        "W|Frauen-Bundesliga": ("de", "Frauen-Bundesliga"), "W|DFB-Pokal Frauen": ("de", "DFB-Pokal der Frauen"), "W|Women's Champions League": ("en", "UEFA Women's Champions League"),
        "W|Women's Super League": ("en", "Women's Super League"), "W|Liga F": ("en", "Liga F"),
        "W|Serie A Femminile": ("en", "Serie A (women's football)"), "W|Première Ligue": ("en", "Première Ligue")
    ]

    /// Artikel mit dem Steckbrief (Titelträger, Rekordsieger …) – nil bei Landespokalen
    var faktenArtikel: (wiki: String, titel: String)? { Self.hauptartikel[id] }

    /// Artikel der laufenden Saison (für die Torjäger), z. B. „UEFA Champions League 2026/27“
    var saisonArtikel: (wiki: String, titel: String)? {
        guard let haupt = faktenArtikel else { return nil }
        if haupt.wiki == "de" { return ("de", "\(haupt.titel) \(Saison.aktuell.deutsch)") }
        // WM/EM: Seite der gezeigten Ausgabe (Torschützen)
        if let turnier = Turnier.fuer(id) {
            return ("en", turnier == .wm ? "\(turnier.jahr) FIFA World Cup" : "UEFA Euro \(turnier.jahr)")
        }
        return (wikiMuster ?? tabellenSeite).map { ("en", WikipediaPokal.titel($0)) }
    }
}
