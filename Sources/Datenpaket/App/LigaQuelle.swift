import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Eine Saison, z. B. 2026/27. Ab Juli beginnt die neue Saison.
nonisolated struct Saison: Equatable {
    /// Jahr, in dem die Saison beginnt (z. B. 2026)
    let startJahr: Int

    /// Die laufende Saison zum heutigen Datum
    static var aktuell: Saison {
        let kalender = Calendar(identifier: .gregorian)
        let heute = Date.now
        let jahr = kalender.component(.year, from: heute)
        let monat = kalender.component(.month, from: heute)
        return Saison(startJahr: monat >= 7 ? jahr : jahr - 1)
    }

    /// Schreibweise der deutschen Wikipedia, z. B. "2026/27"
    var deutsch: String {
        "\(startJahr)/" + String(format: "%02d", (startJahr + 1) % 100)
    }

    /// Schreibweise der englischen Wikipedia, z. B. "2026–27"
    var englisch: String {
        "\(startJahr)–" + String(format: "%02d", (startJahr + 1) % 100)
    }

    /// Für Ligen, die im Kalenderjahr spielen (z. B. Schweden, Norwegen, Irland):
    /// ab März gilt das laufende Jahr, davor noch das Vorjahr
    static var aktuellesKalenderjahr: Int {
        let kalender = Calendar(identifier: .gregorian)
        let jahr = kalender.component(.year, from: .now)
        return kalender.component(.month, from: .now) >= 3 ? jahr : jahr - 1
    }
}

/// Woher die Vereine einer Liga kommen: eine Saisonseite der Wikipedia
struct LigaQuelle {
    let land: String
    let stufe: Int
    let liga: String
    /// "de" oder "en"
    let wiki: String
    /// Seitentitel mit Platzhalter "{saison}"
    let titelMuster: String
    /// Nur diesen Abschnitt der Seite auslesen (z. B. bei Österreich, wo mehrere Ligen auf einer Seite stehen)
    var abschnitt: String? = nil
    /// Spielt die Liga im Kalenderjahr (Frühjahr bis Herbst)?
    var kalenderjahr: Bool = false

    func titel(fuer saison: Saison) -> String {
        let text = kalenderjahr ? String(Saison.aktuellesKalenderjahr) : (wiki == "en" ? saison.englisch : saison.deutsch)
        // Seitentitel aus der Steuerdatei hat Vorrang (z. B. nach einer Umbenennung der Liga)
        let muster = Fernsteuerung.wikipediaTitel(land + "|" + liga) ?? titelMuster
        return muster.replacingOccurrences(of: "{saison}", with: text)
    }

    /// Alle Ligen, die die App kennt – eingebaute plus zusätzliche aus der Steuerdatei
    static var alle: [LigaQuelle] {
        let zusatz = Fernsteuerung.zusatzLigenCache.map {
            LigaQuelle(land: $0.land, stufe: $0.stufe, liga: $0.liga, wiki: $0.wiki, titelMuster: $0.titelMuster,
                       abschnitt: $0.abschnitt, kalenderjahr: $0.kalenderjahr ?? false)
        }
        return zusatz.isEmpty ? eingebaut : eingebaut + zusatz.filter { z in !eingebaut.contains { $0.land == z.land && $0.liga == z.liga } }
    }

    private static let eingebaut: [LigaQuelle] = deutschland + europa + weitereUEFA + welt

    private static let deutschland: [LigaQuelle] = [
        LigaQuelle(land: "DE", stufe: 1, liga: "Bundesliga", wiki: "de", titelMuster: "Fußball-Bundesliga {saison}"),
        LigaQuelle(land: "DE", stufe: 2, liga: "2. Bundesliga", wiki: "de", titelMuster: "2. Fußball-Bundesliga {saison}"),
        LigaQuelle(land: "DE", stufe: 3, liga: "3. Liga", wiki: "de", titelMuster: "3. Fußball-Liga {saison}"),
        LigaQuelle(land: "DE", stufe: 4, liga: "Regionalliga Nord", wiki: "de", titelMuster: "Fußball-Regionalliga Nord {saison}"),
        LigaQuelle(land: "DE", stufe: 4, liga: "Regionalliga Nordost", wiki: "de", titelMuster: "Fußball-Regionalliga Nordost {saison}"),
        LigaQuelle(land: "DE", stufe: 4, liga: "Regionalliga West", wiki: "de", titelMuster: "Fußball-Regionalliga West {saison}"),
        LigaQuelle(land: "DE", stufe: 4, liga: "Regionalliga Südwest", wiki: "de", titelMuster: "Fußball-Regionalliga Südwest {saison}"),
        LigaQuelle(land: "DE", stufe: 4, liga: "Regionalliga Bayern", wiki: "de", titelMuster: "Fußball-Regionalliga Bayern {saison}"),
        LigaQuelle(land: "DE", stufe: 5, liga: "Oberliga Niedersachsen", wiki: "de", titelMuster: "Fußball-Oberliga Niedersachsen {saison}"),
        LigaQuelle(land: "DE", stufe: 5, liga: "Oberliga Hamburg", wiki: "de", titelMuster: "Fußball-Oberliga Hamburg {saison}"),
        LigaQuelle(land: "DE", stufe: 5, liga: "Oberliga Schleswig-Holstein", wiki: "de", titelMuster: "Fußball-Oberliga Schleswig-Holstein {saison}"),
        LigaQuelle(land: "DE", stufe: 5, liga: "Bremen-Liga", wiki: "de", titelMuster: "Fußball-Bremen-Liga {saison}"),
        LigaQuelle(land: "DE", stufe: 5, liga: "NOFV-Oberliga", wiki: "de", titelMuster: "Fußball-Oberliga Nordost {saison}"),
        LigaQuelle(land: "DE", stufe: 5, liga: "Oberliga Westfalen", wiki: "de", titelMuster: "Fußball-Oberliga Westfalen {saison}"),
        LigaQuelle(land: "DE", stufe: 5, liga: "Oberliga Niederrhein", wiki: "de", titelMuster: "Fußball-Oberliga Niederrhein {saison}"),
        LigaQuelle(land: "DE", stufe: 5, liga: "Mittelrheinliga", wiki: "de", titelMuster: "Fußball-Mittelrheinliga {saison}"),
        LigaQuelle(land: "DE", stufe: 5, liga: "Oberliga Rheinland-Pfalz/Saar", wiki: "de", titelMuster: "Fußball-Oberliga Rheinland-Pfalz/Saar {saison}"),
        LigaQuelle(land: "DE", stufe: 5, liga: "Hessenliga", wiki: "de", titelMuster: "Fußball-Hessenliga {saison}"),
        LigaQuelle(land: "DE", stufe: 5, liga: "Oberliga Baden-Württemberg", wiki: "de", titelMuster: "Fußball-Oberliga Baden-Württemberg {saison}"),
        LigaQuelle(land: "DE", stufe: 5, liga: "Bayernliga", wiki: "de", titelMuster: "Fußball-Bayernliga {saison}")
    ]

    private static let europa: [LigaQuelle] = [
        LigaQuelle(land: "GB-ENG", stufe: 1, liga: "Premier League", wiki: "de", titelMuster: "Premier League {saison}"),
        LigaQuelle(land: "GB-ENG", stufe: 2, liga: "Championship", wiki: "de", titelMuster: "EFL Championship {saison}"),
        LigaQuelle(land: "GB-ENG", stufe: 3, liga: "League One", wiki: "de", titelMuster: "EFL League One {saison}"),
        LigaQuelle(land: "GB-ENG", stufe: 4, liga: "League Two", wiki: "de", titelMuster: "EFL League Two {saison}"),
        LigaQuelle(land: "ES", stufe: 1, liga: "LaLiga", wiki: "de", titelMuster: "Primera División {saison}"),
        LigaQuelle(land: "ES", stufe: 2, liga: "LaLiga Hypermotion", wiki: "de", titelMuster: "Segunda División {saison}"),
        LigaQuelle(land: "IT", stufe: 1, liga: "Serie A", wiki: "de", titelMuster: "Serie A {saison}"),
        LigaQuelle(land: "IT", stufe: 2, liga: "Serie B", wiki: "de", titelMuster: "Serie B {saison}"),
        LigaQuelle(land: "FR", stufe: 1, liga: "Ligue 1", wiki: "de", titelMuster: "Ligue 1 {saison}"),
        LigaQuelle(land: "FR", stufe: 2, liga: "Ligue 2", wiki: "de", titelMuster: "Ligue 2 {saison}"),
        LigaQuelle(land: "NL", stufe: 1, liga: "Eredivisie", wiki: "de", titelMuster: "Eredivisie {saison}"),
        LigaQuelle(land: "NL", stufe: 2, liga: "Keuken Kampioen Divisie", wiki: "de", titelMuster: "Eerste Divisie {saison}"),
        LigaQuelle(land: "PT", stufe: 1, liga: "Primeira Liga", wiki: "de", titelMuster: "Primeira Liga {saison}"),
        LigaQuelle(land: "PT", stufe: 2, liga: "Liga Portugal 2", wiki: "de", titelMuster: "Liga Portugal 2 {saison}"),
        LigaQuelle(land: "BE", stufe: 1, liga: "Jupiler Pro League", wiki: "de", titelMuster: "Division 1A {saison}"),
        LigaQuelle(land: "BE", stufe: 2, liga: "Challenger Pro League", wiki: "de", titelMuster: "Division 1B {saison}"),
        LigaQuelle(land: "AT", stufe: 1, liga: "Bundesliga", wiki: "de", titelMuster: "Österreichische Fußballmeisterschaft {saison}", abschnitt: "Erste Leistungsstufe"),
        LigaQuelle(land: "AT", stufe: 2, liga: "2. Liga", wiki: "de", titelMuster: "Österreichische Fußballmeisterschaft {saison}", abschnitt: "Zweite Leistungsstufe"),
        LigaQuelle(land: "CH", stufe: 1, liga: "Super League", wiki: "de", titelMuster: "Super League {saison} (Schweiz)"),
        LigaQuelle(land: "CH", stufe: 2, liga: "Challenge League", wiki: "de", titelMuster: "Challenge League {saison}"),
        LigaQuelle(land: "GB-SCT", stufe: 1, liga: "Premiership", wiki: "de", titelMuster: "Scottish Premiership {saison}"),
        LigaQuelle(land: "GB-SCT", stufe: 2, liga: "Championship", wiki: "de", titelMuster: "Scottish Championship {saison}"),
        LigaQuelle(land: "TR", stufe: 1, liga: "Süper Lig", wiki: "de", titelMuster: "Süper Lig {saison}"),
        LigaQuelle(land: "TR", stufe: 2, liga: "1. Lig", wiki: "de", titelMuster: "TFF 1. Lig {saison}"),
        LigaQuelle(land: "DK", stufe: 1, liga: "Superliga", wiki: "de", titelMuster: "Dänische Superliga {saison}"),
        LigaQuelle(land: "DK", stufe: 2, liga: "1. Division", wiki: "de", titelMuster: "Dänische 1. Division {saison}"),
        LigaQuelle(land: "PL", stufe: 1, liga: "Ekstraklasa", wiki: "de", titelMuster: "Ekstraklasa {saison}"),
        LigaQuelle(land: "PL", stufe: 2, liga: "I liga", wiki: "de", titelMuster: "1. Liga {saison} (Polen)"),
        LigaQuelle(land: "CZ", stufe: 1, liga: "Chance Liga", wiki: "de", titelMuster: "Chance Liga {saison}"),
        LigaQuelle(land: "CZ", stufe: 2, liga: "Národní liga", wiki: "en", titelMuster: "{saison} Czech National Football League"),
        LigaQuelle(land: "GR", stufe: 1, liga: "Super League", wiki: "de", titelMuster: "Super League {saison} (Griechenland)"),
        LigaQuelle(land: "GR", stufe: 2, liga: "Super League 2", wiki: "en", titelMuster: "{saison} Super League Greece 2")
    ]

    /// Weitere UEFA-Länder (englische Wikipedia). Ligen im Kalenderjahr (z. B. Schweden) sind markiert.
    private static let weitereUEFA: [LigaQuelle] = [
        LigaQuelle(land: "AL", stufe: 1, liga: "Kategoria Superiore", wiki: "en", titelMuster: "{saison} Kategoria Superiore"),
        LigaQuelle(land: "AL", stufe: 2, liga: "Kategoria e Parë", wiki: "en", titelMuster: "{saison} Kategoria e Parë"),
        LigaQuelle(land: "AD", stufe: 1, liga: "Primera Divisió", wiki: "en", titelMuster: "{saison} Primera Divisió"),
        LigaQuelle(land: "AD", stufe: 2, liga: "Segona Divisió", wiki: "en", titelMuster: "{saison} Segona Divisió"),
        LigaQuelle(land: "AM", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Armenian Premier League"),
        LigaQuelle(land: "AM", stufe: 2, liga: "First League", wiki: "en", titelMuster: "{saison} Armenian First League"),
        LigaQuelle(land: "AZ", stufe: 1, liga: "Premyer Liqa", wiki: "en", titelMuster: "{saison} Azerbaijan Premier League"),
        LigaQuelle(land: "AZ", stufe: 2, liga: "Birinci Divizion", wiki: "en", titelMuster: "{saison} Azerbaijan First League"),
        LigaQuelle(land: "BY", stufe: 1, liga: "Wyschejschaja Liha", wiki: "en", titelMuster: "{saison} Belarusian Premier League", kalenderjahr: true),
        LigaQuelle(land: "BY", stufe: 2, liga: "Perschaja Liha", wiki: "en", titelMuster: "{saison} Belarusian First League", kalenderjahr: true),
        LigaQuelle(land: "BA", stufe: 1, liga: "Premijer liga", wiki: "en", titelMuster: "{saison} Premier League of Bosnia and Herzegovina"),
        LigaQuelle(land: "BA", stufe: 2, liga: "Prva liga FBiH", wiki: "en", titelMuster: "{saison} First League of the Federation of Bosnia and Herzegovina"),
        LigaQuelle(land: "BG", stufe: 1, liga: "Parva Liga", wiki: "en", titelMuster: "{saison} First Professional Football League (Bulgaria)"),
        LigaQuelle(land: "BG", stufe: 2, liga: "Vtora Liga", wiki: "en", titelMuster: "{saison} Second Professional Football League (Bulgaria)"),
        LigaQuelle(land: "HR", stufe: 1, liga: "SuperSport HNL", wiki: "en", titelMuster: "{saison} Croatian Football League"),
        LigaQuelle(land: "HR", stufe: 2, liga: "Prva NL", wiki: "en", titelMuster: "{saison} First Football League (Croatia)"),
        LigaQuelle(land: "CY", stufe: 1, liga: "First Division", wiki: "en", titelMuster: "{saison} Cypriot First Division"),
        LigaQuelle(land: "CY", stufe: 2, liga: "Second Division", wiki: "en", titelMuster: "{saison} Cypriot Second Division"),
        LigaQuelle(land: "EE", stufe: 1, liga: "Meistriliiga", wiki: "en", titelMuster: "{saison} Meistriliiga", kalenderjahr: true),
        LigaQuelle(land: "EE", stufe: 2, liga: "Esiliiga", wiki: "en", titelMuster: "{saison} Esiliiga", kalenderjahr: true),
        LigaQuelle(land: "FO", stufe: 1, liga: "Betri deildin", wiki: "en", titelMuster: "{saison} Faroe Islands Premier League", kalenderjahr: true),
        LigaQuelle(land: "FO", stufe: 2, liga: "1. deild", wiki: "en", titelMuster: "{saison} 1. deild", kalenderjahr: true),
        LigaQuelle(land: "FI", stufe: 1, liga: "Veikkausliiga", wiki: "en", titelMuster: "{saison} Veikkausliiga", kalenderjahr: true),
        LigaQuelle(land: "FI", stufe: 2, liga: "Ykkösliiga", wiki: "en", titelMuster: "{saison} Ykkösliiga", kalenderjahr: true),
        LigaQuelle(land: "GE", stufe: 1, liga: "Erovnuli Liga", wiki: "en", titelMuster: "{saison} Erovnuli Liga", kalenderjahr: true),
        LigaQuelle(land: "GE", stufe: 2, liga: "Erovnuli Liga 2", wiki: "en", titelMuster: "{saison} Erovnuli Liga 2", kalenderjahr: true),
        LigaQuelle(land: "GI", stufe: 1, liga: "Gibraltar Football League", wiki: "en", titelMuster: "{saison} Gibraltar Football League"),
        LigaQuelle(land: "HU", stufe: 1, liga: "NB I", wiki: "en", titelMuster: "{saison} Nemzeti Bajnokság I"),
        LigaQuelle(land: "HU", stufe: 2, liga: "NB II", wiki: "en", titelMuster: "{saison} Nemzeti Bajnokság II"),
        LigaQuelle(land: "IS", stufe: 1, liga: "Besta deild", wiki: "en", titelMuster: "{saison} Besta deild karla", kalenderjahr: true),
        LigaQuelle(land: "IS", stufe: 2, liga: "1. deild", wiki: "en", titelMuster: "{saison} 1. deild karla", kalenderjahr: true),
        LigaQuelle(land: "IL", stufe: 1, liga: "Ligat ha’Al", wiki: "en", titelMuster: "{saison} Israeli Premier League"),
        LigaQuelle(land: "IL", stufe: 2, liga: "Liga Leumit", wiki: "en", titelMuster: "{saison} Liga Leumit"),
        LigaQuelle(land: "KZ", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Kazakhstan Premier League", kalenderjahr: true),
        LigaQuelle(land: "KZ", stufe: 2, liga: "First Division", wiki: "en", titelMuster: "{saison} Kazakhstan First Division", kalenderjahr: true),
        LigaQuelle(land: "XK", stufe: 1, liga: "Superliga", wiki: "en", titelMuster: "{saison} Football Superleague of Kosovo"),
        LigaQuelle(land: "XK", stufe: 2, liga: "Liga e Parë", wiki: "en", titelMuster: "{saison} First Football League of Kosovo"),
        LigaQuelle(land: "LV", stufe: 1, liga: "Virslīga", wiki: "en", titelMuster: "{saison} Latvian Higher League", kalenderjahr: true),
        LigaQuelle(land: "LV", stufe: 2, liga: "1. līga", wiki: "en", titelMuster: "{saison} Future League", kalenderjahr: true),
        LigaQuelle(land: "LT", stufe: 1, liga: "Toplyga", wiki: "en", titelMuster: "{saison} Toplyga", kalenderjahr: true),
        LigaQuelle(land: "LT", stufe: 2, liga: "I Lyga", wiki: "en", titelMuster: "{saison} I Lyga", kalenderjahr: true),
        LigaQuelle(land: "LU", stufe: 1, liga: "BGL Ligue", wiki: "en", titelMuster: "{saison} Luxembourg National Division"),
        LigaQuelle(land: "LU", stufe: 2, liga: "Ehrenpromotion", wiki: "en", titelMuster: "{saison} Luxembourg Division of Honour"),
        LigaQuelle(land: "MT", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Maltese Premier League"),
        LigaQuelle(land: "MT", stufe: 2, liga: "Challenge League", wiki: "en", titelMuster: "{saison} Maltese Challenge League"),
        LigaQuelle(land: "MD", stufe: 1, liga: "Liga", wiki: "en", titelMuster: "{saison} Moldovan Liga"),
        LigaQuelle(land: "MD", stufe: 2, liga: "Liga 1", wiki: "en", titelMuster: "{saison} Moldovan Liga 1"),
        LigaQuelle(land: "ME", stufe: 1, liga: "Prva CFL", wiki: "en", titelMuster: "{saison} Montenegrin First League"),
        LigaQuelle(land: "ME", stufe: 2, liga: "Druga CFL", wiki: "en", titelMuster: "{saison} Montenegrin Second League"),
        LigaQuelle(land: "MK", stufe: 1, liga: "Prva Liga", wiki: "en", titelMuster: "{saison} Macedonian First Football League"),
        LigaQuelle(land: "MK", stufe: 2, liga: "Vtora Liga", wiki: "en", titelMuster: "{saison} Macedonian Second Football League"),
        LigaQuelle(land: "GB-NIR", stufe: 1, liga: "Premiership", wiki: "en", titelMuster: "{saison} NIFL Premiership"),
        LigaQuelle(land: "GB-NIR", stufe: 2, liga: "Championship", wiki: "en", titelMuster: "{saison} NIFL Championship"),
        LigaQuelle(land: "NO", stufe: 1, liga: "Eliteserien", wiki: "en", titelMuster: "{saison} Eliteserien", kalenderjahr: true),
        LigaQuelle(land: "NO", stufe: 2, liga: "1. divisjon", wiki: "en", titelMuster: "{saison} Norwegian First Division", kalenderjahr: true),
        LigaQuelle(land: "IE", stufe: 1, liga: "Premier Division", wiki: "en", titelMuster: "{saison} League of Ireland Premier Division", kalenderjahr: true),
        LigaQuelle(land: "IE", stufe: 2, liga: "First Division", wiki: "en", titelMuster: "{saison} League of Ireland First Division", kalenderjahr: true),
        LigaQuelle(land: "RO", stufe: 1, liga: "Liga I", wiki: "en", titelMuster: "{saison} Liga I"),
        LigaQuelle(land: "RO", stufe: 2, liga: "Liga II", wiki: "en", titelMuster: "{saison} Liga II"),
        LigaQuelle(land: "RU", stufe: 1, liga: "Premjer-Liga", wiki: "en", titelMuster: "{saison} Russian Premier League"),
        LigaQuelle(land: "RU", stufe: 2, liga: "Perwaja Liga", wiki: "en", titelMuster: "{saison} Russian First League"),
        LigaQuelle(land: "SM", stufe: 1, liga: "Campionato Sammarinese", wiki: "en", titelMuster: "{saison} Campionato Sammarinese di Calcio"),
        LigaQuelle(land: "RS", stufe: 1, liga: "Superliga", wiki: "en", titelMuster: "{saison} Serbian SuperLiga"),
        LigaQuelle(land: "RS", stufe: 2, liga: "Prva liga", wiki: "en", titelMuster: "{saison} Serbian First League"),
        LigaQuelle(land: "SK", stufe: 1, liga: "Niké liga", wiki: "en", titelMuster: "{saison} Slovak First Football League"),
        LigaQuelle(land: "SK", stufe: 2, liga: "2. liga", wiki: "en", titelMuster: "{saison} 2. Liga (Slovakia)"),
        LigaQuelle(land: "SI", stufe: 1, liga: "PrvaLiga", wiki: "en", titelMuster: "{saison} Slovenian PrvaLiga"),
        LigaQuelle(land: "SI", stufe: 2, liga: "2. SNL", wiki: "en", titelMuster: "{saison} Slovenian Second League"),
        LigaQuelle(land: "SE", stufe: 1, liga: "Allsvenskan", wiki: "en", titelMuster: "{saison} Allsvenskan", kalenderjahr: true),
        LigaQuelle(land: "SE", stufe: 2, liga: "Superettan", wiki: "en", titelMuster: "{saison} Superettan", kalenderjahr: true),
        LigaQuelle(land: "UA", stufe: 1, liga: "Premjer-Liha", wiki: "en", titelMuster: "{saison} Ukrainian Premier League"),
        LigaQuelle(land: "UA", stufe: 2, liga: "Perscha Liha", wiki: "en", titelMuster: "{saison} Ukrainian First League"),
        LigaQuelle(land: "GB-WLS", stufe: 1, liga: "Cymru Premier", wiki: "en", titelMuster: "{saison} Cymru Premier"),
        LigaQuelle(land: "GB-WLS", stufe: 2, liga: "Cymru North", wiki: "en", titelMuster: "{saison} Cymru North"),
        LigaQuelle(land: "GB-WLS", stufe: 2, liga: "Cymru South", wiki: "en", titelMuster: "{saison} Cymru South")
    ]

    /// 1. und 2. Ligen außerhalb Europas (englische Wikipedia).
    /// Viele davon spielen im Kalenderjahr (z. B. Brasilien, Argentinien, USA).
    private static let welt: [LigaQuelle] = [
        LigaQuelle(land: "AR", stufe: 1, liga: "Liga Profesional", wiki: "en", titelMuster: "{saison} AFA Liga Profesional de Fútbol", kalenderjahr: true),
        LigaQuelle(land: "AR", stufe: 2, liga: "Primera Nacional", wiki: "en", titelMuster: "{saison} Primera Nacional", kalenderjahr: true),
        LigaQuelle(land: "BO", stufe: 1, liga: "División Profesional", wiki: "en", titelMuster: "{saison} FBF División Profesional", kalenderjahr: true),
        LigaQuelle(land: "BR", stufe: 1, liga: "Série A", wiki: "en", titelMuster: "{saison} Campeonato Brasileiro Série A", kalenderjahr: true),
        LigaQuelle(land: "BR", stufe: 2, liga: "Série B", wiki: "en", titelMuster: "{saison} Campeonato Brasileiro Série B", kalenderjahr: true),
        LigaQuelle(land: "CL", stufe: 1, liga: "Liga de Primera", wiki: "en", titelMuster: "{saison} Liga de Primera", kalenderjahr: true),
        LigaQuelle(land: "CL", stufe: 2, liga: "Liga de Ascenso", wiki: "en", titelMuster: "{saison} Liga de Ascenso", kalenderjahr: true),
        LigaQuelle(land: "CO", stufe: 1, liga: "Liga BetPlay", wiki: "en", titelMuster: "{saison} Liga DIMAYOR", kalenderjahr: true),
        LigaQuelle(land: "CO", stufe: 2, liga: "Torneo BetPlay", wiki: "en", titelMuster: "{saison} Torneo DIMAYOR", kalenderjahr: true),
        LigaQuelle(land: "EC", stufe: 1, liga: "LigaPro Serie A", wiki: "en", titelMuster: "{saison} LigaPro Serie A", kalenderjahr: true),
        LigaQuelle(land: "PY", stufe: 1, liga: "Copa de Primera", wiki: "en", titelMuster: "{saison} Copa de Primera", kalenderjahr: true),
        LigaQuelle(land: "PY", stufe: 2, liga: "División Intermedia", wiki: "en", titelMuster: "{saison} APF División Intermedia", kalenderjahr: true),
        LigaQuelle(land: "PE", stufe: 1, liga: "Liga 1", wiki: "en", titelMuster: "{saison} Liga 1 (Peru)", kalenderjahr: true),
        LigaQuelle(land: "PE", stufe: 2, liga: "Liga 2", wiki: "en", titelMuster: "{saison} Liga 2 (Peru)", kalenderjahr: true),
        LigaQuelle(land: "UY", stufe: 1, liga: "Liga AUF Uruguaya", wiki: "en", titelMuster: "{saison} Liga AUF Uruguaya", kalenderjahr: true),
        LigaQuelle(land: "UY", stufe: 2, liga: "Segunda División", wiki: "en", titelMuster: "{saison} Uruguayan Segunda División season", kalenderjahr: true),
        LigaQuelle(land: "VE", stufe: 1, liga: "Liga FUTVE", wiki: "en", titelMuster: "{saison} Liga FUTVE", kalenderjahr: true),
        LigaQuelle(land: "US", stufe: 1, liga: "Major League Soccer", wiki: "en", titelMuster: "Template:{saison} Major League Soccer season table", kalenderjahr: true),
        LigaQuelle(land: "CA", stufe: 1, liga: "Canadian Premier League", wiki: "en", titelMuster: "{saison} Canadian Premier League season", kalenderjahr: true),
        LigaQuelle(land: "MX", stufe: 1, liga: "Liga MX", wiki: "en", titelMuster: "{saison} Liga MX season#Torneo Apertura"),
        LigaQuelle(land: "MX", stufe: 2, liga: "Liga de Expansión MX", wiki: "en", titelMuster: "{saison} Liga de Expansión MX season#Torneo Apertura"),
        LigaQuelle(land: "SV", stufe: 1, liga: "Primera División", wiki: "en", titelMuster: "{saison} Primera División de El Salvador"),
        LigaQuelle(land: "NI", stufe: 1, liga: "Liga Primera", wiki: "en", titelMuster: "{saison} Liga Primera"),
        LigaQuelle(land: "JM", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Jamaica Premier League"),
        LigaQuelle(land: "JP", stufe: 1, liga: "J1 League", wiki: "en", titelMuster: "{saison} J1 League"),
        LigaQuelle(land: "JP", stufe: 2, liga: "J2 League", wiki: "en", titelMuster: "{saison} J2 League"),
        LigaQuelle(land: "KR", stufe: 1, liga: "K League 1", wiki: "en", titelMuster: "{saison} K League 1", kalenderjahr: true),
        LigaQuelle(land: "KR", stufe: 2, liga: "K League 2", wiki: "en", titelMuster: "{saison} K League 2", kalenderjahr: true),
        LigaQuelle(land: "CN", stufe: 1, liga: "Super League", wiki: "en", titelMuster: "{saison} Chinese Super League", kalenderjahr: true),
        LigaQuelle(land: "CN", stufe: 2, liga: "League One", wiki: "en", titelMuster: "{saison} China League One", kalenderjahr: true),
        LigaQuelle(land: "AU", stufe: 1, liga: "A-League Men", wiki: "en", titelMuster: "Template:{saison} A-League Men table"),
        LigaQuelle(land: "SA", stufe: 1, liga: "Saudi Pro League", wiki: "en", titelMuster: "{saison} Saudi Pro League"),
        LigaQuelle(land: "AE", stufe: 1, liga: "UAE Pro League", wiki: "en", titelMuster: "{saison} UAE Pro League"),
        LigaQuelle(land: "QA", stufe: 1, liga: "Stars League", wiki: "en", titelMuster: "{saison} Qatar Stars League"),
        LigaQuelle(land: "IR", stufe: 1, liga: "Persian Gulf Pro League", wiki: "en", titelMuster: "{saison} Persian Gulf Pro League"),
        LigaQuelle(land: "IR", stufe: 2, liga: "Azadegan League", wiki: "en", titelMuster: "{saison} Azadegan League"),
        LigaQuelle(land: "IQ", stufe: 1, liga: "Stars League", wiki: "en", titelMuster: "{saison} Iraq Stars League"),
        LigaQuelle(land: "IQ", stufe: 2, liga: "Premier Division", wiki: "en", titelMuster: "{saison} Iraqi Premier Division League"),
        LigaQuelle(land: "KW", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Kuwaiti Premier League"),
        LigaQuelle(land: "JO", stufe: 1, liga: "Pro League", wiki: "en", titelMuster: "{saison} Jordanian Pro League"),
        LigaQuelle(land: "JO", stufe: 2, liga: "First Division", wiki: "en", titelMuster: "{saison} Jordanian First Division League", kalenderjahr: true),
        LigaQuelle(land: "SY", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Syrian Premier League"),
        LigaQuelle(land: "LB", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Lebanese Premier League"),
        LigaQuelle(land: "IN", stufe: 1, liga: "Indian Super League", wiki: "en", titelMuster: "{saison} Indian Super League"),
        LigaQuelle(land: "IN", stufe: 2, liga: "Indian Football League", wiki: "en", titelMuster: "{saison} Indian Football League"),
        LigaQuelle(land: "TH", stufe: 1, liga: "Thai League 1", wiki: "en", titelMuster: "{saison} Thai League 1"),
        LigaQuelle(land: "TH", stufe: 2, liga: "Thai League 2", wiki: "en", titelMuster: "{saison} Thai League 2"),
        LigaQuelle(land: "VN", stufe: 1, liga: "V.League 1", wiki: "en", titelMuster: "{saison} V.League 1"),
        LigaQuelle(land: "VN", stufe: 2, liga: "V.League 2", wiki: "en", titelMuster: "{saison} V.League 2"),
        LigaQuelle(land: "ID", stufe: 1, liga: "Super League", wiki: "en", titelMuster: "{saison} Super League (Indonesia)"),
        LigaQuelle(land: "ID", stufe: 2, liga: "Championship", wiki: "en", titelMuster: "{saison} Championship (Indonesia)"),
        LigaQuelle(land: "MY", stufe: 1, liga: "Super League", wiki: "en", titelMuster: "{saison} Malaysia Super League"),
        LigaQuelle(land: "MY", stufe: 2, liga: "A1 Semi-Pro League", wiki: "en", titelMuster: "{saison} Malaysia A1 Semi-Pro League"),
        LigaQuelle(land: "SG", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Singapore Premier League"),
        LigaQuelle(land: "PH", stufe: 1, liga: "Football League", wiki: "en", titelMuster: "{saison} Philippines Football League"),
        LigaQuelle(land: "KH", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Cambodian Premier League"),
        LigaQuelle(land: "HK", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Hong Kong Premier League"),
        LigaQuelle(land: "HK", stufe: 2, liga: "First Division", wiki: "en", titelMuster: "{saison} Hong Kong First Division League"),
        LigaQuelle(land: "TW", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Taiwan Football Premier League"),
        LigaQuelle(land: "UZ", stufe: 1, liga: "Super League", wiki: "en", titelMuster: "{saison} Uzbekistan Super League", kalenderjahr: true),
        LigaQuelle(land: "UZ", stufe: 2, liga: "Pro League", wiki: "en", titelMuster: "{saison} Uzbekistan Pro League", kalenderjahr: true),
        LigaQuelle(land: "TJ", stufe: 1, liga: "Higher League", wiki: "en", titelMuster: "{saison} Tajikistan Higher League", kalenderjahr: true),
        LigaQuelle(land: "KG", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Kyrgyz Premier League", kalenderjahr: true),
        LigaQuelle(land: "TM", stufe: 1, liga: "Ýokary Liga", wiki: "en", titelMuster: "{saison} Ýokary Liga", kalenderjahr: true),
        LigaQuelle(land: "BD", stufe: 1, liga: "Football League", wiki: "en", titelMuster: "{saison} Bangladesh Football League"),
        LigaQuelle(land: "MV", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Dhivehi Premier League"),
        LigaQuelle(land: "EG", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Egyptian Premier League"),
        LigaQuelle(land: "MA", stufe: 1, liga: "Botola Pro", wiki: "en", titelMuster: "{saison} Botola Pro"),
        LigaQuelle(land: "MA", stufe: 2, liga: "Botola 2", wiki: "en", titelMuster: "{saison} Botola Pro 2"),
        LigaQuelle(land: "DZ", stufe: 1, liga: "Ligue 1", wiki: "en", titelMuster: "{saison} Algerian Ligue Professionnelle 1"),
        LigaQuelle(land: "DZ", stufe: 2, liga: "Ligue 2", wiki: "en", titelMuster: "{saison} Algerian League 2"),
        LigaQuelle(land: "TN", stufe: 1, liga: "Ligue 1", wiki: "en", titelMuster: "{saison} Tunisian Ligue Professionnelle 1"),
        LigaQuelle(land: "TN", stufe: 2, liga: "Ligue 2", wiki: "en", titelMuster: "{saison} Tunisian Ligue Professionnelle 2"),
        LigaQuelle(land: "ZA", stufe: 1, liga: "Betway Premiership", wiki: "en", titelMuster: "{saison} South African Premiership"),
        LigaQuelle(land: "ZA", stufe: 2, liga: "Motsepe Foundation Championship", wiki: "en", titelMuster: "{saison} National First Division"),
        LigaQuelle(land: "NG", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Nigeria Premier Football League"),
        LigaQuelle(land: "GH", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Ghana Premier League"),
        LigaQuelle(land: "UG", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Uganda Premier League"),
        LigaQuelle(land: "ZM", stufe: 1, liga: "Super League", wiki: "en", titelMuster: "{saison} Zambian Transition League", kalenderjahr: true),
        LigaQuelle(land: "ZW", stufe: 1, liga: "Premier Soccer League", wiki: "en", titelMuster: "{saison} Zimbabwe Premier Soccer League", kalenderjahr: true),
        LigaQuelle(land: "NZ", stufe: 1, liga: "National League", wiki: "en", titelMuster: "{saison} New Zealand National League", kalenderjahr: true),
        LigaQuelle(land: "FJ", stufe: 1, liga: "Premier League", wiki: "en", titelMuster: "{saison} Fiji Premier League", kalenderjahr: true),
        LigaQuelle(land: "PF", stufe: 1, liga: "Ligue 1", wiki: "en", titelMuster: "{saison} Tahiti Ligue 1")
    ]
}
