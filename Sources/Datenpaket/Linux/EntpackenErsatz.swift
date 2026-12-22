#if os(Linux)
import Foundation
import CZlib

// Unter Linux kennt Foundation kein `NSData.decompressed(using:)`. Der ZIP-Leser der App braucht es, um das
// bisherige Datenpaket zu entpacken – hier übernimmt zlib (rohes „Deflate“ ohne Kopf, wie Apples `.zlib`).
extension NSData {
    enum CompressionAlgorithm { case zlib }

    struct EntpackFehler: Error {}

    func decompressed(using algorithmus: CompressionAlgorithm) throws -> NSData {
        let eingabe = Data(referencing: self)
        var strom = z_stream()
        guard inflateInit2_(&strom, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw EntpackFehler() }
        defer { inflateEnd(&strom) }

        var ausgabe = Data()
        let blockgroesse = 64 * 1024
        var puffer = [UInt8](repeating: 0, count: blockgroesse)
        var ergebnis: Int32 = Z_OK
        try eingabe.withUnsafeBytes { (roh: UnsafeRawBufferPointer) in
            guard let basis = roh.bindMemory(to: Bytef.self).baseAddress else { return }
            strom.next_in = UnsafeMutablePointer(mutating: basis)
            strom.avail_in = uInt(eingabe.count)
            repeat {
                try puffer.withUnsafeMutableBufferPointer { ziel in
                    strom.next_out = ziel.baseAddress
                    strom.avail_out = uInt(blockgroesse)
                    ergebnis = inflate(&strom, Z_NO_FLUSH)
                    guard ergebnis == Z_OK || ergebnis == Z_STREAM_END else { throw EntpackFehler() }
                    ausgabe.append(ziel.baseAddress!, count: blockgroesse - Int(strom.avail_out))
                }
            } while ergebnis != Z_STREAM_END && (strom.avail_in > 0 || strom.avail_out == 0)
        }
        guard ergebnis == Z_STREAM_END else { throw EntpackFehler() }
        return ausgabe as NSData
    }
}
#endif
