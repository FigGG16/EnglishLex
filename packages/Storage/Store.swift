import FSRS
import Foundation
import SQLite3

final class Store {
  private var db: OpaquePointer?
  var now: () -> Date
  var calendar = Calendar.current
  var scheduler: any Scheduler = Schedule()
  init(_ path: String, now: @escaping () -> Date = Date.init) throws {
    self.now = now
    try check(sqlite3_open(path, &db) == SQLITE_OK)
    try sql("PRAGMA foreign_keys=ON")
    var v: Int32 = 0
    try sql("PRAGMA user_version") { v = sqlite3_column_int($0, 0) }
    try check(v <= 3)
    if v < 3 {
      if v > 0 && path != ":memory:" {
        let dst = path + ".v" + String(v) + "-" + UUID().uuidString + ".bak"
        try sql("VACUUM INTO ?", [dst])
        try Self.checkCopy(dst, version: v)
      }
      try transaction {
        if v == 0 {
          try sql("CREATE TABLE records(kind TEXT,id TEXT,body BLOB NOT NULL,PRIMARY KEY(kind,id))")
        }
        if v < 2 {
          try sql("CREATE VIRTUAL TABLE search USING fts5(id UNINDEXED, content)")
          try reindex()
        }
        try validateLearning()
        try sql("PRAGMA user_version=3")
      }
    }
  }
  static func checkCopy(_ path: String, version: Int32) throws {
    var copy: OpaquePointer?
    defer { sqlite3_close(copy) }
    try check(sqlite3_open_v2(path, &copy, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, "备份不可读")
    for (q, want) in [
      ("PRAGMA quick_check", "ok"), ("PRAGMA user_version", String(version)),
      ("SELECT count(*)>=0 FROM records", "1"),
    ] {
      var stmt: OpaquePointer?
      defer { sqlite3_finalize(stmt) }
      try check(
        sqlite3_prepare_v2(copy, q, -1, &stmt, nil) == SQLITE_OK && sqlite3_step(stmt) == SQLITE_ROW
          && String(cString: sqlite3_column_text(stmt, 0)) == want, "旧库备份校验失败")
    }
  }
  func drop(_ kind: String, _ key: String) throws {
    try sql("DELETE FROM records WHERE kind=? AND id=?", [kind, key])
  }
  deinit { sqlite3_close(db) }
  private func sql(
    _ query: String, _ args: [String] = [], blob: Data? = nil,
    row: (OpaquePointer) -> Void = { _ in }
  ) throws {
    var stmt: OpaquePointer?
    defer { sqlite3_finalize(stmt) }
    guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
      throw Invalid(String(cString: sqlite3_errmsg(db)))
    }
    let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    for (i, a) in args.enumerated() { sqlite3_bind_text(s, Int32(i + 1), a, -1, copy) }
    if let b = blob {
      _ = b.withUnsafeBytes {
        sqlite3_bind_blob(s, Int32(args.count + 1), $0.baseAddress, Int32(b.count), copy)
      }
    }
    while true {
      switch sqlite3_step(s) {
      case SQLITE_ROW: row(s)
      case SQLITE_DONE: return
      default: throw Invalid(String(cString: sqlite3_errmsg(db)))
      }
    }
  }
  func transaction(_ body: () throws -> Void) throws {
    try sql("BEGIN IMMEDIATE")
    do {
      try body()
      try sql("COMMIT")
    } catch {
      try? sql("ROLLBACK")
      throw error
    }
  }
  func put<T: Encodable>(_ kind: String, _ id: String, _ value: T) throws {
    try sql(
      "INSERT OR REPLACE INTO records VALUES(?,?,?)", [kind, id],
      blob: try JSONEncoder().encode(value))
  }
  func list<T: Decodable>(_ kind: String, _ t: T.Type, _ id: String? = nil) throws -> [T] {
    var data = [Data]()
    try sql(
      "SELECT body FROM records WHERE kind=?" + (id == nil ? "" : " AND id=?") + " ORDER BY rowid",
      [kind] + (id.map { [$0] } ?? [])
    ) { s in
      data.append(Data(bytes: sqlite3_column_blob(s, 0), count: Int(sqlite3_column_bytes(s, 0))))
    }
    return try data.map { try JSONDecoder().decode(t, from: $0) }
  }
  func get<T: Decodable>(_ kind: String, _ id: String, _ type: T.Type) throws -> T? {
    try list(kind, type, id).first
  }
  var progress: Progress { (try? get("settings", "current", Progress.self)) ?? Progress() }
  func apply(_ p: Pack) throws {
    let m = p.meta
    try transaction {
      if let old = try get("imports", m.packId, Manifest.self) {
        if old.revision == m.revision {
          let h = try get("digest", m.packId, String.self)
          try check(h == p.hash, "版本冲突")
          return
        }
        try check(old.revision < m.revision, "不支持降版")
      }
      for l in p.lessons {
        if let old = try get("lessons", l.id, Lesson.self) {
          let owner = try get("owner", l.id, String.self)
          try check(owner == m.packId, "课程 ID 冲突")
          try put("history", l.id + "|" + String(m.revision), old)
        }
        try put("owner", l.id, m.packId)
        try put("lessons", l.id, l)
      }
      for (k, v) in p.media { try put("media", m.packId + "|" + k, v) }
      try reindex()
      try put("imports", m.packId, m)
      try put("digest", m.packId, p.hash)
    }
  }
  func audio(_ l: Lesson) throws -> Data? {
    guard let a = l.audio, let owner = try get("owner", l.id, String.self) else { return nil }
    return try get("media", owner + "|" + a, Data.self)
  }
  func issue(_ a: Attempt, identity: String? = nil) throws {
    let k = [a.lesson, identity ?? a.line, a.skill].joined(separator: "|")
    guard try get("cards", k, Flash.self) == nil, try get("pending", k, Flash.self) == nil else {
      return
    }
    if identity != nil, !normalized(a.answer).isEmpty {
      for link in try list("training", TrainingLink.self)
      where link.cardID != nil && link.skill.label == a.skill {
        if let c = try get("concept", link.conceptID, Concept.self), c.type == .word,
          normalized(c.name) == normalized(a.expected), normalized(c.sense) == normalized(a.answer)
        {
          return
        }
      }
    }
    var back = a.answer
    if identity == nil {
      let l = try get("lessons", a.lesson, Lesson.self)
      if a.skill == "核心词" {
        back = l?.points.first { $0.type == "word" }?.meaningZh ?? "回忆句首单词"
      } else if ["写作", "情境", "复述", "周测"].contains(a.skill) {
        back = l?.prompt ?? "复述内容，换个场景表达"
      } else {
        back = l?.sentences.first { $0.id == a.line }?.zh ?? "上次作答 · " + a.answer
      }
    }
    var state = FSRSDefaults().createEmptyCard()
    state.due = now()
    try put(
      "pending", k,
      Flash(
        id: k, lesson: a.lesson, line: a.line, skill: a.skill, front: a.expected, back: back,
        created: now(), state: state))
    try releasePending()
  }
  func record(_ a: Attempt) throws {
    try transaction {
      guard try get("attempts", a.id, Attempt.self) == nil else { return }
      try put("attempts", a.id, a)
      if !a.good || a.help {
        try put("mistakes", a.id, a)
        try issue(a)
      }
    }
  }
}
extension Store {
  func releasePending() throws {
    let all = try list("cards", Flash.self)
    let today = now()
    let used = all.filter { calendar.isDate($0.created, inSameDayAs: today) }.count
    let room = progress.minutes * 2 - all.filter { !$0.paused && $0.state.due <= today }.count
    let allowed = min(progress.limit - used, room)
    guard allowed > 0 else { return }
    for var c in try list("pending", Flash.self).prefix(allowed) {
      c.created = today
      c.state.due = today
      try put("cards", c.id, c)
      try sql("DELETE FROM records WHERE kind='pending' AND id=?", [c.id])
    }
  }
  func grade(
    _ id: String, _ rating: Rating, event: String = UUID().uuidString,
    response: ResponseRecord? = nil
  ) throws {
    try transaction {
      guard try get("review_logs", event, Review.self) == nil else { return }
      guard var c = try get("cards", id, Flash.self), !c.paused, c.state.due <= now() else {
        throw Invalid("卡片未到期")
      }
      let date = now()
      c.state = try scheduler.next(c.state, rating, date)
      try put("cards", id, c)
      try put(
        "review_logs", event,
        Review(event: event, card: id, grade: rating, date: date, due: c.state.due))
      if let response {
        try check(response.reviewEvent == event && response.quizID == nil)
        let q = response.question
        guard
          let link = try get("training", q.conceptID + "|" + q.skill.rawValue, TrainingLink.self),
          link.cardID == id, link.question?.id == q.id
        else { throw Invalid("题面已变更，请重新作答") }
        try put("reviewAnswer", event, response)
        if rating == .again { try put("trainingMistake", event, response) }
      } else if rating == .again, let lesson = c.lesson, let line = c.line {
        try put(
          "mistakes", event,
          Attempt(
            id: event, date: date, lesson: lesson, line: line, skill: c.skill, answer: "",
            expected: c.front, good: false, help: false, cause: "复习遗忘"))
      }
    }
  }
}
struct BackupRow: Codable {
  var kind, key: String
  var body: Data
}
struct Snapshot: Codable {
  var version = 3
  var rows: [BackupRow]
  var voices: [String: Data]
}
struct Backup: Codable {
  let data: Data
  let checksum: String
  func verified() throws -> Snapshot {
    try check(data.sha == checksum, "备份摘要不一致")
    let snap = try JSONDecoder().decode(Snapshot.self, from: data)
    try check([2, 3].contains(snap.version) && !snap.rows.isEmpty)
    for name in snap.voices.keys {
      try check(
        name.hasSuffix(".m4a") && name.count == 40
          && UUID(uuidString: String(name.dropLast(4))) != nil)
    }
    return snap
  }
}
extension Store {
  func reindex() throws {
    try sql("DELETE FROM search")
    for l in try list("lessons", Lesson.self) {
      let content =
        ([l.title, l.id] + l.lessonNumbers.map(String.init)
        + l.sentences.map { $0.text + " " + ($0.zh ?? "") }).joined(separator: " ")
      try sql("INSERT INTO search VALUES(?,?)", [l.id, content])
    }
  }
  func search(_ term: String) throws -> Set<String> {
    var keys = Set<String>()
    let escaped = "\"" + term.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    try sql("SELECT id FROM search WHERE search MATCH ?", [escaped]) { s in
      keys.insert(String(cString: sqlite3_column_text(s, 0)))
    }
    return keys
  }
  func backup(voiceFolder: URL? = nil) throws -> Data {
    var rows = [BackupRow]()
    var voices = [String: Data]()
    try sql("SELECT kind,id,body FROM records ORDER BY rowid") { s in
      rows.append(
        BackupRow(
          kind: String(cString: sqlite3_column_text(s, 0)),
          key: String(cString: sqlite3_column_text(s, 1)),
          body: Data(bytes: sqlite3_column_blob(s, 2), count: Int(sqlite3_column_bytes(s, 2)))))
    }
    if let folder = voiceFolder {
      for url in try FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: nil)
      where url.pathExtension == "m4a"
        && UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil
      {
        voices[url.lastPathComponent] = try Data(contentsOf: url)
      }
    }
    let encoder = JSONEncoder()
    let data = try encoder.encode(Snapshot(rows: rows, voices: voices))
    return try encoder.encode(Backup(data: data, checksum: data.sha))
  }
  func restore(_ bytes: Data, voiceFolder: URL? = nil) throws {
    let snap = try JSONDecoder().decode(Backup.self, from: bytes).verified()
    try check(voiceFolder != nil || snap.voices.isEmpty)
    var created = [URL]()
    do {
      try transaction {
        try sql("DELETE FROM records")
        for row in snap.rows {
          try sql("INSERT INTO records VALUES(?,?,?)", [row.kind, row.key], blob: row.body)
        }
        let lessons = try list("lessons", Lesson.self)
        if lessons.isEmpty { try check(try !list("observation", Observation.self).isEmpty) }
        for l in lessons {
          try check(!l.sentences.isEmpty && validID(l.id))
          guard let owner = try get("owner", l.id, String.self),
            let manifest = try get("imports", owner, Manifest.self)
          else { throw Invalid() }
          try check(manifest.mapping[l.id] == l.lessonNumbers && manifest.schemaVersion == 1)
          if l.audio != nil { try check(try audio(l) != nil) }
        }
        let cards = try list("cards", Flash.self)
        let ids = Set(cards.map { $0.id })
        try check(ids.count == cards.count)
        let logs = try list("review_logs", Review.self)
        try check(logs.allSatisfy { ids.contains($0.card) })
        _ = try list("attempts", Attempt.self)
        let pending = try list("pending", Flash.self)
        try check(
          ids.isDisjoint(with: pending.map { $0.id })
            && Set(pending.map { $0.id }).count == pending.count)
        for card in cards + pending {
          try check(
            try get(ids.contains(card.id) ? "cards" : "pending", card.id, Flash.self) != nil)
        }
        _ = try list("mcpSuggestions", LexSuggestions.self)
        _ = try list("settings", Progress.self)
        _ = try list("favorites", Bool.self)
        try validateLearning()
        try sql("DELETE FROM records WHERE kind='obsCursor'")
        try reindex()
        if let folder = voiceFolder {
          for (key, voice) in snap.voices {
            let url = folder.appendingPathComponent(key)
            if FileManager.default.fileExists(atPath: url.path) {
              try check(try Data(contentsOf: url) == voice, "录音文件冲突")
            } else {
              try voice.write(to: url, options: .withoutOverwriting)
              created.append(url)
            }
          }
        }
      }
    } catch {
      for url in created { try? FileManager.default.removeItem(at: url) }
      throw error
    }
  }
  var size: Int {
    var n = 0
    try? sql("PRAGMA page_count") { n = Int(sqlite3_column_int($0, 0)) }
    try? sql("PRAGMA page_size") { n *= Int(sqlite3_column_int($0, 0)) }
    return n
  }
}
