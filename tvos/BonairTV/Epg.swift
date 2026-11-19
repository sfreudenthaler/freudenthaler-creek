import Foundation
import SQLite3

// Port of Epg.kt: XMLTV guide parsed with XMLParser and cached in SQLite (in Caches, which tvOS may purge).

/// [start] and [end] are epoch ms, with [Epg.offsetMs] already applied.
nonisolated struct Programme: Equatable, Sendable {
    let epgId: String
    let start: Int64
    let end: Int64
    let title: String
    let description: String
}

private nonisolated let hourMs: Int64 = 3_600_000
private nonisolated let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// XMLTV guide cached in SQLite. A writer connection (refresh, clear) and a reader connection in WAL mode,
/// so the grid never sees a half-replaced table while a refresh runs.
nonisolated final class Epg: @unchecked Sendable {
    /// Added to start and end on read. Comes from the settings EPG offset.
    var offsetMs: Int64 = 0

    private let writer: OpaquePointer?
    private let reader: OpaquePointer?
    private let writeLock = NSLock()

    init(path: URL) {
        writer = Epg.open(path)
        // ponytail: it's a cache, so no migrations. Change the file name when the schema changes.
        Epg.exec(writer, """
            PRAGMA journal_mode=WAL;
            CREATE TABLE IF NOT EXISTS programme(epg_id TEXT, start INTEGER, stop INTEGER, title TEXT, descr TEXT);
            CREATE INDEX IF NOT EXISTS programme_epg_start ON programme(epg_id, start);
            CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value INTEGER);
            """)
        reader = Epg.open(path)
    }

    deinit {
        sqlite3_close_v2(reader)
        sqlite3_close_v2(writer)
    }

    /// Downloads XMLTV from [url] and keeps programmes for [epgIds] that overlap [now-2h, now+36h].
    /// Replaces the stored data in one transaction. Runs off the main actor and throws XtreamError on failure.
    func refresh(url: URL, session: URLSession, epgIds: Set<String>) async throws {
        // Nothing to match (or channels not loaded yet): don't wipe a good guide for nothing.
        if epgIds.isEmpty { return }
        let now = nowMs()
        // Panels generate xmltv.php slowly, so allow a longer timeout for this call only.
        let data = try await fetch(session, url, timeout: 120)
        // ponytail: the whole guide is held in memory (tens of MB). Stream through a Compression InputFilter if feeds get huge.
        var found: [Programme] = []
        try parseXmltv(prepareXmltv(try gunzipIfNeeded(data)), epgIds: epgIds, from: now - 2 * hourMs, to: now + 36 * hourMs) {
            found.append($0)
        }
        try Task.checkCancellation() // a cancelled refresh keeps the old guide
        try replaceAll(found)
    }

    /// Replaces every programme and stamps the refresh time, in one transaction.
    func replaceAll(_ ps: [Programme]) throws {
        writeLock.lock()
        defer { writeLock.unlock() }
        guard Epg.exec(writer, "BEGIN IMMEDIATE; DELETE FROM programme;") else { throw saveError() }
        var stmt: OpaquePointer?
        var ok = sqlite3_prepare_v2(writer, "INSERT INTO programme VALUES (?,?,?,?,?)", -1, &stmt, nil) == SQLITE_OK
        for p in ps where ok {
            sqlite3_bind_text(stmt, 1, p.epgId, -1, SQLITE_TRANSIENT)
            sqlite3_bind_int64(stmt, 2, p.start)
            sqlite3_bind_int64(stmt, 3, p.end)
            sqlite3_bind_text(stmt, 4, p.title, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 5, p.description, -1, SQLITE_TRANSIENT)
            ok = sqlite3_step(stmt) == SQLITE_DONE
            sqlite3_reset(stmt)
        }
        sqlite3_finalize(stmt)
        ok = ok && Epg.exec(writer, "INSERT OR REPLACE INTO meta VALUES('last_refresh', \(max(nowMs(), 1)));")
        guard ok, Epg.exec(writer, "COMMIT;") else {
            Epg.exec(writer, "ROLLBACK;")
            throw saveError()
        }
    }

    /// Epoch ms of the last successful refresh, or 0 if there has never been one (or the cache was purged).
    func lastRefresh() -> Int64 {
        var out: Int64 = 0
        query("SELECT value FROM meta WHERE key = 'last_refresh'", []) { out = sqlite3_column_int64($0, 0) }
        return out
    }

    /// Programmes overlapping [from, to) for [epgIds], with each list sorted by start.
    func programmes(_ epgIds: some Collection<String>, from: Int64, to: Int64) -> [String: [Programme]] {
        var out: [String: [Programme]] = [:]
        let ids = Array(Set(epgIds))
        // Stored times are raw: shift the window into stored time, then shift results back.
        let off = offsetMs
        for i in stride(from: 0, to: ids.count, by: 500) { // stay under SQLite's bound-args limit
            let chunk = Array(ids[i..<min(i + 500, ids.count)])
            let marks = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let sql = "SELECT epg_id, start, stop, title, descr FROM programme " +
                "WHERE epg_id IN (\(marks)) AND start < ? AND stop > ? ORDER BY start"
            query(sql, chunk.map { .text($0) } + [.int(to - off), .int(from - off)]) { s in
                let p = Epg.row(s, off)
                out[p.epgId, default: []].append(p)
            }
        }
        return out
    }

    /// Programmes still to finish whose title or description contains [query], case-insensitive (ASCII).
    /// Title matches come first, then soonest. Needs 2+ characters.
    func search(_ query: String, now: Int64, limit: Int = 100) -> [Programme] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.count < 2 { return [] }
        let like = "%\(escapeLike(q))%"
        // ponytail: LIKE '%q%' scans the whole table (fine for ~100k rows behind a debounce). Switch to FTS5 if it lags.
        let sql = "SELECT epg_id, start, stop, title, descr FROM programme " +
            "WHERE stop > ? AND (title LIKE ? ESCAPE '\\' OR descr LIKE ? ESCAPE '\\') " +
            "ORDER BY CASE WHEN title LIKE ? ESCAPE '\\' THEN 0 ELSE 1 END, start LIMIT \(limit)"
        var out: [Programme] = []
        let off = offsetMs
        self.query(sql, [.int(now - off), .text(like), .text(like), .text(like)]) { out.append(Epg.row($0, off)) }
        return out
    }

    func clear() {
        writeLock.lock()
        defer { writeLock.unlock() }
        Epg.exec(writer, "DELETE FROM programme; DELETE FROM meta;")
    }

    // MARK: SQLite plumbing

    private enum Arg { case text(String), int(Int64) }

    private func query(_ sql: String, _ args: [Arg], row: (OpaquePointer) -> Void) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(reader, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        for (i, a) in args.enumerated() {
            switch a {
            case .text(let s): sqlite3_bind_text(stmt, Int32(i + 1), s, -1, SQLITE_TRANSIENT)
            case .int(let n): sqlite3_bind_int64(stmt, Int32(i + 1), n)
            }
        }
        while sqlite3_step(stmt) == SQLITE_ROW { row(stmt) }
    }

    private static func row(_ s: OpaquePointer, _ off: Int64) -> Programme {
        Programme(
            epgId: text(s, 0),
            start: sqlite3_column_int64(s, 1) + off,
            end: sqlite3_column_int64(s, 2) + off,
            title: text(s, 3),
            description: text(s, 4)
        )
    }

    private static func text(_ s: OpaquePointer, _ col: Int32) -> String {
        sqlite3_column_text(s, col).map { String(cString: $0) } ?? ""
    }

    private static func open(_ path: URL) -> OpaquePointer? {
        var db: OpaquePointer?
        sqlite3_open_v2(path.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        sqlite3_busy_timeout(db, 5_000)
        return db
    }

    @discardableResult
    private static func exec(_ db: OpaquePointer?, _ sql: String) -> Bool {
        sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    private func saveError() -> XtreamError {
        XtreamError("Couldn't save the guide (SQLite \(sqlite3_errcode(writer)))")
    }
}

/// Escapes LIKE wildcards so a typed "%" or "_" matches literally (used with ESCAPE '\').
nonisolated func escapeLike(_ s: String) -> String {
    s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
}

/// Parses "yyyyMMddHHmmss +HHMM" into epoch ms. A missing offset means UTC. nil when malformed.
nonisolated func parseXmltvTime(_ s: String) -> Int64? {
    let b = Array(s.trimmingCharacters(in: .whitespaces).utf8)
    guard b.count >= 14 else { return nil }
    func n(_ from: Int, _ to: Int) -> Int? { Int(String(decoding: b[from..<to], as: UTF8.self)) }
    guard let y = n(0, 4), let mo = n(4, 6), let d = n(6, 8), let h = n(8, 10), let mi = n(10, 12), let se = n(12, 14),
          (1...12).contains(mo), (1...31).contains(d), h < 24, mi < 60, se < 61
    else { return nil }
    var offset = 0
    let rest = String(decoding: b[14...], as: UTF8.self).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ":", with: "")
    if !rest.isEmpty {
        guard rest.count == 5, let sign = rest.first, sign == "+" || sign == "-",
              let oh = Int(rest.dropFirst().prefix(2)), let om = Int(rest.suffix(2))
        else { return nil }
        offset = (oh * 3600 + om * 60) * (sign == "-" ? -1 : 1)
    }
    // days_from_civil (Howard Hinnant): plain arithmetic, much faster than Calendar for 100k programmes.
    let yy = mo <= 2 ? y - 1 : y
    let era = (yy >= 0 ? yy : yy - 399) / 400
    let yoe = yy - era * 400
    let doy = (153 * (mo + (mo > 2 ? -3 : 9)) + 2) / 5 + d - 1
    let days = era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
    return Int64(days * 86_400 + h * 3600 + mi * 60 + se - offset) * 1000
}

/// HTML entities that XML doesn't define: all of Latin-1 (U+00A0 to U+00FF, in order) and HTML 4's punctuation.
/// &nbsp; reads as a plain space, so search finds what the viewer types. Same table as Android's Epg.kt.
// ponytail: no HTML 4 Greek, arrows or maths (&alpha;, &rarr;). Add them here and in Epg.kt when a feed uses them.
nonisolated let htmlEntities: [String: Int] = {
    let latin1 = "nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 acute "
        + "micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring AElig "
        + "Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash "
        + "Ugrave Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc "
        + "euml igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml "
        + "yacute thorn yuml"
    var m = Dictionary(uniqueKeysWithValues: latin1.split(separator: " ").enumerated().map { (String($1), 0xA0 + $0) })
    m.merge([
        "nbsp": 0x20, "OElig": 0x152, "oelig": 0x153, "Scaron": 0x160, "scaron": 0x161, "Yuml": 0x178,
        "fnof": 0x192, "circ": 0x2C6, "tilde": 0x2DC, "ensp": 0x2002, "emsp": 0x2003, "thinsp": 0x2009,
        "zwnj": 0x200C, "zwj": 0x200D, "lrm": 0x200E, "rlm": 0x200F, "ndash": 0x2013, "mdash": 0x2014,
        "lsquo": 0x2018, "rsquo": 0x2019, "sbquo": 0x201A, "ldquo": 0x201C, "rdquo": 0x201D, "bdquo": 0x201E,
        "dagger": 0x2020, "Dagger": 0x2021, "bull": 0x2022, "hellip": 0x2026, "permil": 0x2030,
        "prime": 0x2032, "Prime": 0x2033, "lsaquo": 0x2039, "rsaquo": 0x203A, "oline": 0x203E,
        "frasl": 0x2044, "euro": 0x20AC, "trade": 0x2122,
    ]) { $1 }
    return m
}()

/// Makes a feed safe for Apple's XMLParser: the HTML entities above become numeric references ("&eacute;" to
/// "&#233;"), and a feed with no DOCTYPE gets one, because without it XMLParser fails at the first undeclared entity
/// instead of dropping it.
nonisolated func prepareXmltv(_ data: Data) -> Data {
    var d = Data(capacity: data.count)
    data.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
        func isName(_ c: UInt8) -> Bool { (0x61...0x7A).contains(c | 0x20) || (0x30...0x39).contains(c) } // [A-Za-z0-9]
        var copied = 0 // bytes before this are already in d
        var i = 0
        while let amp = b[i...].firstIndex(of: 0x26) { // '&'
            var end = amp + 1
            while end < b.count, end - amp <= 8, isName(b[end]) { end += 1 }
            if end < b.count, b[end] == 0x3B, let c = htmlEntities[String(decoding: b[(amp + 1)..<end], as: UTF8.self)] {
                d.append(contentsOf: UnsafeRawBufferPointer(rebasing: b[copied..<amp]))
                d.append(contentsOf: Array("&#\(c);".utf8))
                copied = end + 1
            }
            i = amp + 1
        }
        d.append(contentsOf: UnsafeRawBufferPointer(rebasing: b[copied...]))
    }
    let head = d.prefix(1024)
    if head.range(of: Data("<!DOCTYPE".utf8)) == nil {
        let afterDecl = head.range(of: Data("<?xml".utf8)) == nil ? nil : head.range(of: Data("?>".utf8))?.upperBound
        d.insert(contentsOf: Data(#"<!DOCTYPE tv SYSTEM "xmltv.dtd">"#.utf8), at: afterDecl ?? d.startIndex)
    }
    return d
}

/// Some panels serve raw .gz without Content-Encoding (URLSession only unzips when the header is set).
nonisolated func gunzipIfNeeded(_ data: Data) throws -> Data {
    let b = [UInt8](data)
    guard b.count > 18, b[0] == 0x1f, b[1] == 0x8b else { return data }
    let corrupt = XtreamError("Guide download is corrupt")
    let flags = b[3]
    var i = 10
    if flags & 0x04 != 0 { // FEXTRA
        guard i + 1 < b.count else { throw corrupt }
        i += 2 + (Int(b[i]) | Int(b[i + 1]) << 8) // little-endian XLEN
    }
    for flag in [UInt8(0x08), 0x10] where flags & flag != 0 { // FNAME, FCOMMENT: zero-terminated
        while i < b.count, b[i] != 0 { i += 1 }
        i += 1
    }
    if flags & 0x02 != 0 { i += 2 } // FHCRC
    guard i < b.count - 8 else { throw corrupt }
    do {
        return try (Data(b[i..<(b.count - 8)]) as NSData).decompressed(using: .zlib) as Data // raw deflate body
    } catch {
        throw corrupt
    }
}

/// Parses XMLTV and emits programmes for [epgIds] that overlap [from, to), with no offset applied.
/// A feed that breaks part-way keeps what parsed; one that yields nothing at all is an error.
nonisolated func parseXmltv(_ data: Data, epgIds: Set<String>, from: Int64, to: Int64, emit: (Programme) -> Void) throws {
    try withoutActuallyEscaping(emit) { emit in
        let delegate = XmltvDelegate(ids: epgIds, from: from, to: to, emit: emit)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        if !parser.parse() && delegate.emitted == 0 && parser.parserError != nil {
            throw XtreamError("Guide data is not valid XMLTV")
        }
    }
}

private nonisolated final class XmltvDelegate: NSObject, XMLParserDelegate {
    let ids: Set<String>
    let from: Int64
    let to: Int64
    let emit: (Programme) -> Void
    var emitted = 0

    private var channel: String?
    private var start: Int64 = 0
    private var stop: Int64 = 0
    private var title: String?
    private var desc: String?
    private var field: String? // "title" or "desc" while capturing its text
    private var text = ""
    private var depth = 0 // element depth inside the current <programme>

    init(ids: Set<String>, from: Int64, to: Int64, emit: @escaping (Programme) -> Void) {
        self.ids = ids
        self.from = from
        self.to = to
        self.emit = emit
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        guard channel != nil else {
            if name == "programme", let ch = attributes["channel"], ids.contains(ch),
               let s = attributes["start"].flatMap(parseXmltvTime), let e = attributes["stop"].flatMap(parseXmltvTime),
               s < to, e > from {
                channel = ch
                start = s
                stop = e
                title = nil
                desc = nil
                depth = 0
            }
            return
        }
        depth += 1
        if depth == 1, field == nil, (name == "title" && title == nil) || (name == "desc" && desc == nil) {
            field = name
            text = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if field != nil { text += string }
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        if field != nil { text += String(decoding: data, as: UTF8.self) }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard let ch = channel else { return }
        if depth == 0 { // </programme>
            emit(Programme(epgId: ch, start: start, end: stop, title: title ?? "", description: desc ?? ""))
            emitted += 1
            channel = nil
            return
        }
        if depth == 1, let f = field, f == name {
            let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if f == "title" { title = s } else { desc = s }
            field = nil
        }
        depth -= 1
    }
}
