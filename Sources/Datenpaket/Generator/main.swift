import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// GroundHoppies-Datenpaket erzeugen
//
// Aufruf:  Datenpaket <Zielordner> [Adresse des bisherigen Pakets]
//
// 1. Das bisher veröffentlichte Paket wird geladen – fällt diesmal eine Quelle aus, bleibt deren letzter Stand erhalten.
// 2. Alle Spielpläne werden aus allen Quellen geholt; die Frischeprüfung wählt je Liga die aktuellste.
// 3. Tabellen, Fakten, Vereinsverzeichnis und Spielorte werden aktualisiert.
// 4. Alles landet im Zielordner (Aufbau wie in der App erwartet), dazu der Prüfbericht „bericht.json“.
// 5. Ist das Ergebnis unplausibel (zu wenige Spielpläne), endet das Programm mit Fehler – GitHub veröffentlicht dann nichts.

let argumente = CommandLine.arguments.dropFirst()
guard let zielPfad = argumente.first else {
    print("Aufruf: Datenpaket <Zielordner> [Adresse des bisherigen Pakets]")
    exit(2)
}
let ziel = URL(fileURLWithPath: zielPfad)
let vorherigesPaket = argumente.dropFirst().first

Datenpaket.erzeugerModus = true
PruefberichtSammler.shared.aktiv = true
let start = Date.now

func melden(_ text: String) {
    let sekunden = Int(Date.now.timeIntervalSince(start))
    print(String(format: "[%02d:%02d] ", sekunden / 60, sekunden % 60) + text)
    fflush(stdout)
}

// 1. Letzten Stand übernehmen
if let adresse = vorherigesPaket, let url = URL(string: adresse) {
    do {
        let (daten, antwort) = try await URLSession.shared.data(from: url)
        if (antwort as? HTTPURLResponse).map({ $0.statusCode == 200 }) ?? true {   // lokale Datei (Test) hat keinen Status
            let erstellt = try Datenpaket.uebernehmen(daten)
            melden("Bisheriges Paket vom \(erstellt.formatted(date: .numeric, time: .shortened)) übernommen")
        } else {
            melden("Noch kein bisheriges Paket vorhanden – Start ohne letzten Stand")
        }
    } catch {
        melden("Bisheriges Paket nicht lesbar (\(error.localizedDescription)) – Start ohne letzten Stand")
    }
}
melden("Start")
VereinsDaten.shared.neuEinlesen()
melden("Vereinsverzeichnis gelesen: \(Vereinsverzeichnis.alle.count) Vereine")
let spielplan = SpielplanDienst.shared
spielplan.gespeicherteLaden()

// 2. Ligen und neue OpenLigaDB-Ligen
await LigenAktualisierung.shared.automatischPruefen()
melden("Ligen geprüft")
// Stadien ohne Position (Wikidata, Wikipedia, OpenStreetMap) – auf GitHub mehr je Lauf als in der App;
// jeder Verein wird pro Saison nur einmal versucht (gemerkt im Zustand zwischen den Läufen)
await StadionErgaenzung.fehlendeErgaenzen(hoechstens: 200)
melden("Stadien ergänzt")
await spielplan.openLigaDBEntdecken()
melden("Ligen und Vereinsverzeichnis geprüft")

// 3. Spielpläne aller Ligen
let ligen = spielplan.verfuegbareLigen
for (nummer, id) in ligen.enumerated() {
    await spielplan.laden(id, erzwingen: true)
    if nummer % 20 == 0 { melden("Spielpläne: \(nummer + 1) von \(ligen.count)") }
}
// Landespokale: Vereine der Regional- und Oberligen, deren Termine nicht von FuPa kommen
let alleLigen = Ligenverzeichnis.laender.flatMap(\.ligen)
for liga in alleLigen where liga.landCode == "DE" && (4...5).contains(liga.stufe) {
    await spielplan.landespokaleNachladen(liga.id)
}
melden("Spielpläne fertig")

// Spielorte kommender Spiele ohne bekanntes Stadion
await Spielort.fehlendeErmitteln(spielplan.alleSpieleMitTermin)

// 4. Tabellen und Fakten aller Ligen und Pokale
for liga in alleLigen { await TabellenDienst.shared.laden(liga) }
melden("Tabellen fertig")
for liga in alleLigen { await FaktenDienst.shared.laden(liga) }
for pokal in Pokal.alle { await FaktenDienst.shared.laden(pokal: pokal) }
melden("Fakten fertig")

// 5. Ablegen und prüfen
do {
    try Datenpaket.ablegen(in: ziel)
    // Ligen ohne jeden Spielplan (nicht einmal einen alten) gehören auch in den Bericht
    for liga in alleLigen where PruefberichtSammler.shared.eintraege[liga.id] == nil {
        PruefberichtSammler.shared.merken(Pruefbericht.eintrag(id: liga.id, ergebnis: nil, vorherigeSpiele: 0))
    }
    let eintraege = PruefberichtSammler.shared.eintraege.values
    var nutzung: [String: Int] = [:]
    for eintrag in eintraege {
        if let quelle = eintrag.quelle { nutzung[quelle, default: 0] += 1 }
        for weitere in eintrag.ergaenzt { nutzung[weitere, default: 0] += 1 }
    }
    let bericht = PruefberichtSammler.shared.bericht(quellen: nutzung.sorted { $0.key < $1.key }.map {
        Pruefbericht.QuellenStand(name: $0.key, erfolge: $0.value, fehlschlaege: 0)
    })
    try Pruefbericht.kodierer.encode(bericht).write(to: ziel.appending(path: Pruefbericht.dateiname))

    let fm = FileManager.default
    let spielplaene = (try? fm.contentsOfDirectory(atPath: ziel.appending(path: "Spielplan").path(percentEncoded: false))) ?? []
    let tabellen = (try? fm.contentsOfDirectory(atPath: ziel.appending(path: "Tabellen").path(percentEncoded: false))) ?? []
    let zaehlen = { (status: Pruefbericht.Status) in bericht.eintraege.filter { $0.status == status }.count }
    melden("Fertig: \(spielplaene.count) Spielpläne, \(tabellen.count) Tabellen – " +
           "\(zaehlen(.ok)) ok, \(zaehlen(.warnung)) Warnungen, \(zaehlen(.fehler)) Fehler, \(zaehlen(.ohneSpielplan)) ohne Spielplan")
    for eintrag in bericht.eintraege where eintrag.status == .fehler || eintrag.status == .warnung {
        melden("  \(eintrag.status == .fehler ? "FEHLER " : "Warnung") \(eintrag.id): \(eintrag.hinweis ?? "")")
    }
    // Plausibel? Sonst nichts veröffentlichen – die Apps behalten das Paket vom letzten Mal
    guard spielplaene.count >= 30, tabellen.count >= 50 else {
        melden("Unplausibel wenige Daten – das Paket wird NICHT veröffentlicht.")
        exit(1)
    }
} catch {
    melden("Ablegen fehlgeschlagen: \(error.localizedDescription)")
    exit(1)
}
exit(0)
