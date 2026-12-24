import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Nationalmannschaften: Wikipedia schreibt sie als FIFA-Kürzel ({{fb|GER}}, {{fb-rt|NED}}).
/// Hier wird daraus der Ländername in der Sprache der App („Deutschland“ bzw. „Germany“).
nonisolated enum Nationalteams {

    /// Ländername zum FIFA-Kürzel – nil, wenn das Kürzel unbekannt ist
    static func name(_ fifaKuerzel: String) -> String? {
        let kuerzel = fifaKuerzel.uppercased().trimmingCharacters(in: .whitespaces)
        if let eigener = eigeneNamen[kuerzel] { return eigener }
        guard let region = fifaZuISO[kuerzel] else { return nil }
        return Locale.current.localizedString(forRegionCode: region)
    }

    /// Ersetzt Nationalteam-Vorlagen im Wikitext durch den Ländernamen:
    /// „{{fb-rt|SVN}}“, „{{fbw|GER}}“, „{{#invoke:flag|fb-rt|MEX}}“ → „Slowenien“, „Deutschland“, „Mexiko“
    static func vorlagenErsetzen(_ text: String) -> String {
        let muster = #"\{\{\s*(?:#invoke:flag\s*\|\s*)?fbw?(?:-rt)?\s*\|\s*([A-Za-z]{3})\s*(?:\|[^{}]*)?\}\}"#
        guard let regex = try? NSRegularExpression(pattern: muster) else { return text }
        var ergebnis = text
        for treffer in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let gesamt = Range(treffer.range, in: ergebnis), let codeBereich = Range(treffer.range(at: 1), in: text) else { continue }
            let code = String(text[codeBereich])
            ergebnis.replaceSubrange(gesamt, with: name(code) ?? code.uppercased())
        }
        return ergebnis
    }

    /// Einheitlicher Ländername, egal aus welcher Quelle („USA“ → „Vereinigte Staaten“, „Germany“ → „Deutschland“).
    /// Unbekannte Namen bleiben, wie sie sind.
    static func vereinheitlicht(_ name: String) -> String {
        let schluessel = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespaces)
        if let region = namenZuRegion[schluessel] { return eigeneNamen[region] ?? Locale.current.localizedString(forRegionCode: region) ?? name }
        return name
    }

    /// Alle bekannten Schreibweisen (deutsch, englisch, Kürzel, Sonderfälle) → ISO-Code bzw. FIFA-Kürzel bei den britischen Verbänden
    private static let namenZuRegion: [String: String] = {
        var liste: [String: String] = [:]
        func eintragen(_ name: String?, _ code: String) {
            guard let name else { return }
            liste[name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)] = code
            // Apple schreibt „Bosnia & Herzegovina“, Wikipedia „Bosnia and Herzegovina“ – beides erkennen
            if name.contains(" & ") {
                liste[name.replacingOccurrences(of: " & ", with: " and ").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)] = code
            }
        }
        for (fifa, iso) in fifaZuISO {
            eintragen(Locale(identifier: "de").localizedString(forRegionCode: iso), iso)
            eintragen(Locale(identifier: "en").localizedString(forRegionCode: iso), iso)
            eintragen(fifa, iso)
        }
        for (fifa, deutsch) in [("ENG", "England"), ("SCO", "Schottland"), ("WAL", "Wales"), ("NIR", "Nordirland"), ("KVX", "Kosovo")] {
            eintragen(deutsch, fifa)
        }
        for (name, code) in ["Scotland": "SCO", "Northern Ireland": "NIR", "USA": "US", "Elfenbeinküste": "CI", "Ivory Coast": "CI",
                             "Bosnien-Herzegowina": "BA", "DR Kongo": "CD", "DR Congo": "CD", "Congo DR": "CD", "Kap Verde": "CV", "Irland": "IE", "Republik Irland": "IE",
                             "Republic of Ireland": "IE", "Südkorea": "KR", "South Korea": "KR", "Nordkorea": "KP", "Türkiye": "TR",
                             "Czech Republic": "CZ", "Tschechische Republik": "CZ", "Curacao": "CW", "Iran": "IR", "Russland": "RU"] {
            eintragen(name, code)
        }
        return liste
    }()

    /// Kennung eines Nationalteams aus seinem Namen („Deutschland“ → „DE“, „England“ → „ENG“) – nil, wenn es keins ist
    static func kennung(_ name: String) -> String? {
        namenZuRegion[name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).trimmingCharacters(in: .whitespaces)]
    }

    /// Dateiname des Verbandslogos im Wappen-Ordner, z. B. „nationalteam-de“
    static func wappenDatei(_ name: String) -> String? {
        kennung(name).map { "nationalteam-" + $0.lowercased() }
    }

    /// Flagge als Emoji (Ersatz, wenn kein Verbandslogo importiert ist)
    static func flagge(_ name: String) -> String? {
        guard let code = kennung(name) else { return nil }
        // Britische Verbände haben eigene Flaggen-Emojis (Wales, Schottland, England).
        // Für Nordirland gibt es keins – Kennung, die Text(flaggenText:) als Bild zeigt. Kosovo hat 🇽🇰 (Code XK).
        let britisch = ["ENG": "🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}",
                        "SCO": "🏴\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}",
                        "WAL": "🏴\u{E0067}\u{E0062}\u{E0077}\u{E006C}\u{E0073}\u{E007F}",
                        "NIR": Laendernamen.nordirlandFlagge,
                        "KVX": "🇽🇰",
                        "KOS": "🇽🇰"]
        if let emoji = britisch[code] { return emoji }
        guard code.count == 2 else { return nil }
        return String(String.UnicodeScalarView(code.unicodeScalars.compactMap { Unicode.Scalar(127_397 + $0.value) }))
    }

    /// Länder ohne eigenen ISO-Code (britische Verbände, Kosovo)
    private static var eigeneNamen: [String: String] {
        [
            "ENG": String(localized: "England"),
            "SCO": String(localized: "Schottland"),
            "WAL": String(localized: "Wales"),
            "NIR": String(localized: "Nordirland"),
            "KVX": String(localized: "Kosovo"),
            "KOS": String(localized: "Kosovo")
        ]
    }

    /// FIFA-Kürzel → ISO-Ländercode (alle FIFA-Mitglieder)
    private static let fifaZuISO: [String: String] = [
        // UEFA
        "ALB": "AL", "AND": "AD", "ARM": "AM", "AUT": "AT", "AZE": "AZ", "BLR": "BY", "BEL": "BE", "BIH": "BA",
        "BUL": "BG", "CRO": "HR", "CYP": "CY", "CZE": "CZ", "DEN": "DK", "EST": "EE", "FRO": "FO", "FIN": "FI",
        "FRA": "FR", "GEO": "GE", "GER": "DE", "GIB": "GI", "GRE": "GR", "HUN": "HU", "ISL": "IS", "ISR": "IL",
        "ITA": "IT", "KAZ": "KZ", "LVA": "LV", "LIE": "LI", "LTU": "LT", "LUX": "LU", "MLT": "MT", "MDA": "MD",
        "MNE": "ME", "NED": "NL", "MKD": "MK", "NOR": "NO", "POL": "PL", "POR": "PT", "IRL": "IE", "ROU": "RO",
        "RUS": "RU", "SMR": "SM", "SRB": "RS", "SVK": "SK", "SVN": "SI", "ESP": "ES", "SWE": "SE", "SUI": "CH",
        "TUR": "TR", "UKR": "UA",
        // CONMEBOL
        "ARG": "AR", "BOL": "BO", "BRA": "BR", "CHI": "CL", "COL": "CO", "ECU": "EC", "PAR": "PY", "PER": "PE",
        "URU": "UY", "VEN": "VE",
        // CONCACAF
        "AIA": "AI", "ATG": "AG", "ARU": "AW", "BAH": "BS", "BRB": "BB", "BLZ": "BZ", "BER": "BM", "VGB": "VG",
        "CAN": "CA", "CAY": "KY", "CRC": "CR", "CUB": "CU", "CUW": "CW", "DMA": "DM", "DOM": "DO", "SLV": "SV",
        "GRN": "GD", "GUA": "GT", "GUY": "GY", "HAI": "HT", "HON": "HN", "JAM": "JM", "MEX": "MX", "MSR": "MS",
        "NCA": "NI", "PAN": "PA", "PUR": "PR", "SKN": "KN", "LCA": "LC", "VIN": "VC", "SUR": "SR", "TRI": "TT",
        "TCA": "TC", "USA": "US", "VIR": "VI", "GLP": "GP", "MTQ": "MQ", "GUF": "GF", "SXM": "SX", "BOE": "BQ",
        // CAF
        "ALG": "DZ", "ANG": "AO", "BEN": "BJ", "BOT": "BW", "BFA": "BF", "BDI": "BI", "CMR": "CM", "CPV": "CV",
        "CTA": "CF", "CHA": "TD", "COM": "KM", "CGO": "CG", "COD": "CD", "CIV": "CI", "DJI": "DJ", "EGY": "EG",
        "EQG": "GQ", "ERI": "ER", "SWZ": "SZ", "ETH": "ET", "GAB": "GA", "GAM": "GM", "GHA": "GH", "GUI": "GN",
        "GNB": "GW", "KEN": "KE", "LES": "LS", "LBR": "LR", "LBY": "LY", "MAD": "MG", "MWI": "MW", "MLI": "ML",
        "MTN": "MR", "MRI": "MU", "MAR": "MA", "MOZ": "MZ", "NAM": "NA", "NIG": "NE", "NGA": "NG", "RWA": "RW",
        "STP": "ST", "SEN": "SN", "SEY": "SC", "SLE": "SL", "SOM": "SO", "RSA": "ZA", "SSD": "SS", "SDN": "SD",
        "TAN": "TZ", "TOG": "TG", "TUN": "TN", "UGA": "UG", "ZAM": "ZM", "ZIM": "ZW",
        // AFC
        "AFG": "AF", "AUS": "AU", "BHR": "BH", "BAN": "BD", "BHU": "BT", "BRU": "BN", "CAM": "KH", "CHN": "CN",
        "TPE": "TW", "GUM": "GU", "HKG": "HK", "IND": "IN", "IDN": "ID", "IRN": "IR", "IRQ": "IQ", "JPN": "JP",
        "JOR": "JO", "PRK": "KP", "KOR": "KR", "KUW": "KW", "KGZ": "KG", "LAO": "LA", "LBN": "LB", "MAC": "MO",
        "MAS": "MY", "MDV": "MV", "MNG": "MN", "MYA": "MM", "NEP": "NP", "OMA": "OM", "PAK": "PK", "PLE": "PS",
        "PHI": "PH", "QAT": "QA", "KSA": "SA", "SGP": "SG", "SRI": "LK", "SYR": "SY", "TJK": "TJ", "THA": "TH",
        "TLS": "TL", "TKM": "TM", "UAE": "AE", "UZB": "UZ", "VIE": "VN", "YEM": "YE",
        // OFC
        "ASA": "AS", "COK": "CK", "FIJ": "FJ", "NCL": "NC", "NZL": "NZ", "PNG": "PG", "SAM": "WS", "SOL": "SB",
        "TAH": "PF", "TGA": "TO", "VAN": "VU"
    ]
}
