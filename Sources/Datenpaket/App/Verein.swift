import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CoreLocation)
import CoreLocation
#endif

/// Ein Verein aus dem mitgelieferten Vereinsverzeichnis
/// (Deutschland bis zur Oberliga, alle übrigen Länder mit zuverlässigen Daten jeweils die obersten 1–2 Ligen).
/// Diese Daten sind fest in der App enthalten und werden nicht verändert –
/// deshalb ist das ein einfaches Struct und kein SwiftData-Model.
struct Verein: Codable, Identifiable, Hashable {
    let name: String
    /// z. B. "Regionalliga West" oder "Premier League"
    let liga: String
    /// Spielklasse: 1 = höchste Liga des Landes
    let stufe: Int
    /// Ländercode, z. B. "DE", "ES" oder "GB-ENG" für England
    let land: String
    let stadt: String?
    /// Bundesland (nur bei deutschen Vereinen)
    let bundesland: String?
    let gruendung: Int?
    let stadion: VereinsStadion?
    /// Dateiname des Wappens in der App (ohne Endung), falls vorhanden
    let wappen: String?
    /// Eindeutiger Schlüssel aus Wikipedia-Artikel und Tabellenname, z. B. "de:SV Meppen|SV Meppen II".
    /// Damit erkennt die automatische Aktualisierung einen Verein in der neuen Saison wieder.
    var schluessel: String? = nil
    /// Weitere Namen (andere Sprachen, offizielle Namen) – für den Abgleich mit Spielplan-Diensten
    var aliase: [String]? = nil
    /// Vereinsfarben, z. B. „rot-weiß“ (von FuPa, nur deutsche Vereine)
    var farben: String? = nil
    /// Internetseite des Vereins (von FuPa)
    var webseite: String? = nil

    var id: String { land + "|" + name }

    /// Saison, für die die Ligazugehörigkeit gilt (wird automatisch aktualisiert)
    static var saison: String { VereinsDaten.shared.saison }

    /// Ist der Verein im Verzeichnis enthalten – oder nur ein selbst eingetipptes Team?
    var istImVerzeichnis: Bool { !land.isEmpty }

    /// Spielt der Verein aktuell in einer der erfassten Ligen?
    /// (Absteiger aus der untersten erfassten Liga bleiben mit ihren Infos erhalten, aber ohne Liga.)
    var hatLiga: Bool { !liga.isEmpty }

    /// Derselbe Verein mit neuer Liga (für die automatische Aktualisierung)
    func mitLiga(_ neueLiga: String, stufe neueStufe: Int, name neuerName: String? = nil, schluessel neuerSchluessel: String? = nil) -> Verein {
        Verein(name: neuerName ?? name, liga: neueLiga, stufe: neueStufe, land: land, stadt: stadt,
               bundesland: bundesland, gruendung: gruendung, stadion: stadion, wappen: wappen,
               schluessel: neuerSchluessel ?? schluessel, aliase: aliase, farben: farben, webseite: webseite)
    }

    /// Derselbe Verein mit anderem Heimstadion (z. B. selbst festgelegt)
    func mitStadion(_ neuesStadion: VereinsStadion?, stadt neueStadt: String? = nil) -> Verein {
        Verein(name: name, liga: liga, stufe: stufe, land: land, stadt: neueStadt ?? stadt,
               bundesland: bundesland, gruendung: gruendung, stadion: neuesStadion, wappen: wappen,
               schluessel: schluessel, aliase: aliase, farben: farben, webseite: webseite)
    }

    /// Platzhalter für Teams, die nicht im Verzeichnis stehen (z. B. selbst eingetippt)
    static func eigenes(_ name: String) -> Verein {
        Verein(name: name, liga: "", stufe: 0, land: "", stadt: nil, bundesland: nil, gruendung: nil, stadion: nil, wappen: nil)
    }

    /// Ländername in der Sprache des Geräts
    var landName: String {
        Laendernamen.name(fuer: land)
    }
}

/// Das Heimstadion eines Vereins
struct VereinsStadion: Codable, Hashable {
    let name: String
    let kapazitaet: Int?
    /// Die Position ist nicht bei jedem Stadion bekannt
    let breitengrad: Double?
    let laengengrad: Double?

    var koordinate: CLLocationCoordinate2D? {
        guard let breitengrad, let laengengrad else { return nil }
        return CLLocationCoordinate2D(latitude: breitengrad, longitude: laengengrad)
    }
}

/// Ländernamen und Flaggen – inklusive England und Schottland,
/// die im Fußball eigene Verbände haben
enum Laendernamen {
    static func name(fuer code: String) -> String {
        switch code {
        case "GB-ENG": String(localized: "England")
        case "GB-SCT": String(localized: "Schottland")
        case "GB-WLS": String(localized: "Wales")
        case "GB-NIR": String(localized: "Nordirland")
        case "XK": Locale.current.localizedString(forRegionCode: "XK") ?? String(localized: "Kosovo")
        case "": ""
        default: Locale.current.localizedString(forRegionCode: code) ?? code
        }
    }

    /// Nordirland hat kein Flaggen-Emoji: Unicode-Folge „gbnir“ als Kennung – in der App zeigt Text(flaggenText:) dafür ein Bild
    nonisolated static let nordirlandFlagge = "\u{1F3F4}\u{E0067}\u{E0062}\u{E006E}\u{E0069}\u{E0072}\u{E007F}"

    static func flagge(fuer code: String) -> String {
        switch code {
        case "GB-ENG": return "\u{1F3F4}\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}"
        case "GB-SCT": return "\u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}"
        case "GB-WLS": return "\u{1F3F4}\u{E0067}\u{E0062}\u{E0077}\u{E006C}\u{E0073}\u{E007F}"
        // Für Nordirland gibt es kein Flaggen-Emoji – Kennung, die Text(flaggenText:) als Bild zeigt
        case "GB-NIR": return nordirlandFlagge
        default:
            // "DE" → 🇩🇪 (zwei "Regional-Buchstaben" ergeben eine Flagge)
            return code.uppercased().unicodeScalars
                .compactMap { UnicodeScalar(127397 + $0.value) }
                .map(String.init)
                .joined()
        }
    }
}
