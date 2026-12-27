import SQLite3
import XCTest
import ZIPFoundation

@testable import Lex

final class LexTests: XCTestCase {
  func testVersion() { XCTAssertEqual(Contract.version, 1) }
}
extension LexTests {
  func testCycle() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    var clock = Date(timeIntervalSince1970: 100000)
    let p = try Pack(URL(fileURLWithPath: "fixtures/demo.zip"))
    let l = p.lessons[0]
    let s = l.sentences[0]
    do {
      let db = try Store(url.path) { clock }
      try db.apply(p)
      try db.apply(p)
      XCTAssertTrue(try XCTUnwrap(db.audio(l)).count > 1000)
      try db.put("settings", "current", Progress(lesson: l.id, line: s.id))
      try db.record(
        Attempt(
          date: clock, lesson: l.id, line: s.id, skill: "听写", answer: "wrong", expected: s.text,
          good: false, help: false))
    }
    clock.addTimeInterval(86400)
    let reopened = try Store(url.path) { clock }
    XCTAssertEqual(reopened.progress.line, s.id)
    XCTAssertEqual(try reopened.list("cards", Flash.self).filter { $0.state.due <= clock }.count, 1)
  }
}
extension LexTests {
  func testRevision() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let src = URL(fileURLWithPath: "fixtures/demo.zip")
    let dir = tmp.appendingPathComponent("pack")
    let db = try Store(":memory:")
    let pack = try Pack(src)
    try db.apply(pack)
    try db.put("notes", pack.lessons[0].id, "Keep")
    try FileManager.default.unzipItem(at: src, to: dir)
    var l = pack.lessons[0]
    var m = pack.meta
    m.revision += 1
    l.sentences[0].text = "Updated."
    l.occurrences?.removeAll { $0.sentence == l.sentences[0].id }
    let enc = JSONEncoder()
    let key = "lessons/" + l.id + ".json"
    try enc.encode(l).write(to: dir.appendingPathComponent(key))
    try enc.encode(m).write(to: dir.appendingPathComponent("manifest.json"))
    func load(_ name: String) throws -> Pack {
      let dst = tmp.appendingPathComponent(name)
      let z = try Archive(url: dst, accessMode: .create)
      for f in m.files + ["manifest.json", "checksums.json"] {
        try z.addEntry(with: f, relativeTo: dir)
      }
      return try Pack(dst)
    }
    XCTAssertThrowsError(try db.apply(load("bad.zip")))
    XCTAssertEqual(try db.list("history", Lesson.self).count, 0)
    var sums = [String: String]()
    for name in m.files + ["manifest.json"] {
      sums[name] = try Data(contentsOf: dir.appendingPathComponent(name)).sha
    }
    try enc.encode(sums).write(to: dir.appendingPathComponent("checksums.json"))
    try db.apply(load("v2.zip"))
    XCTAssertEqual(try db.list("history", Lesson.self).count, 3)
    XCTAssertEqual(try db.get("notes", l.id, String.self), "Keep")
    XCTAssertEqual(try db.get("lessons", l.id, Lesson.self)?.sentences[0].text, "Updated.")
    XCTAssertThrowsError(try db.apply(pack))
  }
}
extension LexTests {
  func testSchedule() throws {
    var now = Date(timeIntervalSince1970: 1_700_000_000)
    let db = try Store(":memory:") { now }
    try db.put("settings", "current", Progress(limit: 2))
    var a = Attempt(
      date: now, lesson: "a", line: "1", skill: "阅读", answer: "河岸", expected: "bank", good: false,
      help: false)
    try db.issue(a, identity: "bank.1")
    a.skill = "听辨"
    try db.issue(a, identity: "bank.1")
    try db.issue(a, identity: "bank.2")
    XCTAssertEqual(try db.list("pending", Flash.self).count, 1)
    try db.grade("a|bank.1|听辨", .good, event: "x")
    try db.grade("a|bank.1|听辨", .again, event: "x")
    let cards = try db.list("cards", Flash.self)
    XCTAssertEqual(cards[0].state.due, now)
    XCTAssertEqual(cards[1].state.due.timeIntervalSince(now), 600, accuracy: 1)
    XCTAssertEqual(try db.list("review_logs", Review.self).count, 1)
    now.addTimeInterval(86400)
    try db.releasePending()
    XCTAssertEqual(try db.list("cards", Flash.self).count, 3)
    XCTAssertEqual(diff("Hello!", "hello"), "")
    XCTAssertFalse(diff("I can", "I can’t").isEmpty)
  }
}
extension LexTests {
  func testCoach() async throws {
    let t = Assignment(taskId: "a", targetId: "b", expression: "in time", cause: "连读")
    let f = Feedback(
      taskId: "a", targetId: "b", original: "I ran.", suggestion: "Run", reason: "time",
      next: "Where?")
    let bytes = try JSONEncoder().encode(f)
    let reply = try await FileProvider(bytes: bytes).reply(t)
    XCTAssertThrowsError(try Feedback.parse(Data("{}".utf8), t))
    let db = try Store(":memory:")
    try db.put("tasks", "a", t)
    try db.confirm(reply)
    try db.confirm(reply)
    XCTAssertEqual(try db.list("ai_runs", Feedback.self).count, 1)
    var count = 0
    var api = Gemini(
      model: "mock", key: "test",
      send: { req in
        count += 1
        if count == 1 { return (Data(), 429) }
        return (
          try JSONSerialization.data(withJSONObject: [
            "candidates": [
              ["content": ["parts": [["text": String(decoding: bytes, as: UTF8.self)]]]]
            ]
          ]), 200
        )
      }, wait: { n in XCTAssertEqual(n, 1_000_000_000) })
    let response = try await api.reply(t, answer: f.original)
    XCTAssertEqual(response.original, f.original)
    XCTAssertEqual(count, 2)
    api.send = { _ in throw CancellationError() }
    do {
      _ = try await api.reply(t, answer: f.original)
      XCTFail()
    } catch is CancellationError {}
  }
}
extension LexTests {
  func testBackupMigration() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let path = tmp.appendingPathComponent("v1").path
    var handle: OpaquePointer?
    sqlite3_open(path, &handle)
    sqlite3_exec(
      handle,
      "CREATE TABLE records(kind TEXT,id TEXT,body BLOB NOT NULL,PRIMARY KEY(kind,id)); PRAGMA user_version=1",
      nil, nil, nil)
    sqlite3_close(handle)
    let db = try Store(path)
    let pack = try Pack(URL(fileURLWithPath: "fixtures/demo.zip"))
    try db.apply(pack)
    let l = pack.lessons[0]
    XCTAssertTrue(try db.search("train").contains(l.id))
    try db.put("favorites", l.id, true)
    let a = Attempt(
      date: Date(), lesson: l.id, line: "s1", skill: "听写", answer: "oops", expected: "train",
      good: false, help: false)
    try db.record(a)
    let id = try XCTUnwrap(db.list("cards", Flash.self).first?.id)
    try db.grade(id, .good)
    let bytes = try db.backup()
    let other = try Store(":memory:")
    try other.restore(bytes)
    XCTAssertEqual(try other.get("favorites", l.id, Bool.self), true)
    XCTAssertEqual(try other.list("attempts", Attempt.self).first?.id, a.id)
    XCTAssertEqual(
      try other.get("cards", id, Flash.self)?.state.due,
      try db.get("cards", id, Flash.self)?.state.due)
    XCTAssertEqual(try db.audio(l), try other.audio(l))
    XCTAssertThrowsError(try other.restore(bytes.dropLast()))
    let corrupt = try JSONEncoder().encode(
      Snapshot(rows: [BackupRow(kind: "notes", key: "x", body: Data("x".utf8))], voices: [:]))
    XCTAssertThrowsError(
      try other.restore(JSONEncoder().encode(Backup(data: corrupt, checksum: corrupt.sha))))
    XCTAssertEqual(try other.list("review_logs", Review.self).count, 1)
  }
}
extension LexTests {
  func testDayAndFirstAnswer() throws {
    for n in 1...240 { XCTAssertEqual(dayPlan(n).map { $0.minutes }.reduce(0, +), n) }
    XCTAssertEqual(dayPlan(90).map { $0.minutes }, [20, 15, 40, 15])
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    let a = Attempt(
      date: date, lesson: "a", line: "s", skill: "写作", answer: "first", expected: "x", good: false,
      help: false)
    var b = a
    b.date = date.addingTimeInterval(2)
    b.answer = "retry"
    b.good = true
    XCTAssertEqual([b, a].firstTries.first?.answer, "first")
    XCTAssertTrue([a].week(0, now: date.addingTimeInterval(86400 * 8)).isEmpty)
    XCTAssertEqual([a].week(1, now: date.addingTimeInterval(86400 * 8)).count, 1)
    XCTAssertNotEqual(weekly(date).id, weekly(date.addingTimeInterval(86400 * 8)).id)
  }
}
extension LexTests {
  func testUnsafeArchive() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let zip = try Archive(url: url, accessMode: .create)
    try zip.addEntry(with: "../outside", type: .file, uncompressedSize: Int64(1)) { _, _ in
      Data([42])
    }
    XCTAssertThrowsError(try Pack(url))
  }
}

extension LexTests {
  func testLocalNCE() throws {
    guard ProcessInfo.processInfo.environment["LEX_CHECK_NCE"] == "1" else {
      throw XCTSkip("本地私有课包专项验证需 LEX_CHECK_NCE=1")
    }
    let folder = URL(fileURLWithPath: "private/nce", isDirectory: true)
    let totals = [72, 96, 60, 48]
    for book in 1...4 {
      try autoreleasepool {
        let path = folder.appendingPathComponent(String(format: "nce.b%02d.r2.zip", book))
        let pack = try Pack(path)
        XCTAssertEqual(pack.lessons.count, totals[book - 1])
        XCTAssertEqual(pack.media.count, totals[book - 1])
        let nums = pack.lessons.flatMap { $0.lessonNumbers }.sorted()
        XCTAssertEqual(nums, Array(1...(book == 1 ? 144 : totals[book - 1])))
        for l in pack.lessons {
          XCTAssertTrue(
            l.sentences.allSatisfy {
              $0.startMs != nil && $0.endMs != nil && $0.zh?.isEmpty == false
            })
        }
      }
    }
  }
}
