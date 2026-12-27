import SQLite3
import XCTest

@testable import Lex

final class V2Tests: XCTestCase {
  func data(_ name: String) throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: "fixtures/observations/" + name + ".json"))
  }
  func page(_ name: String = "sample-a") throws -> ObservationPage {
    try ObservationWire.decode(data(name))
  }
  func temp() -> String {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: path) }
    return path.appendingPathComponent("test.sqlite").path
  }
  func testContract() throws {
    for n in ["sample-a", "duplicate", "conflict", "free", "page-1", "page-2", "empty"] {
      XCTAssertNoThrow(try page(n), n)
    }
    for n in [
      "bad-confidence", "wrong-sentence", "too-long", "wrong-version", "no-transcript", "forbidden",
      "invalid", "duplicate-id",
    ] { XCTAssertThrowsError(try page(n), n) }
    let a = try page()
    XCTAssertEqual(a.rows.first?.lesson_id, "nce.b02.l002")
    XCTAssertNil(a.rows.last?.lesson_id)
    XCTAssertThrowsError(
      try ObservationWire.decode(data("sample-a") + Data(repeating: 32, count: 262145)))
  }
  func testT01T02() throws {
    let path = temp()
    do {
      let db = try Store(path)
      let preview = try db.preview(page())
      XCTAssertEqual(preview.created, 3)
      XCTAssertTrue(try db.list("candidate", Candidate.self).isEmpty)
      XCTAssertEqual(try db.merge(page()).created, 3)
      XCTAssertEqual(try db.merge(page("duplicate")).duplicate, 3)
    }
    let db = try Store(path)
    let bad = try ObservationPage(batches: page("free").batches + page("conflict").batches)
    XCTAssertThrowsError(
      try db.merge(bad, position: SyncPosition(scope: "x", cursor: "p", date: Date())))
    XCTAssertThrowsError(try db.merge(page("invalid")))
    XCTAssertEqual(try db.list("observation", Observation.self).count, 3)
    XCTAssertEqual(try db.list("obsEvent", SpeechEvent.self).count, 2)
    for k in ["cards", "pending"] { XCTAssertTrue(try db.list(k, Flash.self).isEmpty) }
    XCTAssertTrue(try db.list("obsCursor", SyncPosition.self).isEmpty)
  }
  func testT10() throws {
    let path = temp()
    let demo = try Pack(URL(fileURLWithPath: "fixtures/demo.zip"))
    let voice = URL(fileURLWithPath: path).deletingLastPathComponent()
    let name = UUID().uuidString + ".m4a"
    try Data([1, 2, 3]).write(to: voice.appendingPathComponent(name))
    let dest = URL(fileURLWithPath: temp()).deletingLastPathComponent()
    var old: Snapshot
    do {
      let db = try Store(path)
      try db.apply(demo)
      try db.put("settings", "current", Progress(limit: 0))
      try db.issue(
        Attempt(
          date: Date(), lesson: "x", line: "1", skill: "听写", answer: "y", expected: "x",
          good: false, help: false))
      old = try JSONDecoder().decode(Backup.self, from: db.backup(voiceFolder: voice)).verified()
      old.version = 2
    }
    var handle: OpaquePointer?
    sqlite3_open(path, &handle)
    sqlite3_exec(handle, "PRAGMA user_version=2", nil, nil, nil)
    sqlite3_close(handle)
    let db = try Store(path)
    try Store.checkCopy(path, version: 3)
    let copy = try XCTUnwrap(
      FileManager.default.contentsOfDirectory(at: voice, includingPropertiesForKeys: nil).first {
        $0.pathExtension == "bak"
      })
    try Store.checkCopy(copy.path, version: 2)
    XCTAssertEqual(try db.list("pending", Flash.self).count, 1)
    func encode(_ snap: Snapshot) throws -> Data {
      let d = try JSONEncoder().encode(snap)
      return try JSONEncoder().encode(Backup(data: d, checksum: d.sha))
    }
    try db.restore(encode(old), voiceFolder: dest)
    XCTAssertEqual(try Data(contentsOf: dest.appendingPathComponent(name)), Data([1, 2, 3]))
    try db.merge(page(), position: SyncPosition(scope: "a", cursor: "p", date: Date()))
    let target = try Store(":memory:")
    let bytes = try db.backup()
    try target.restore(bytes)
    XCTAssertEqual(try target.list("candidate", Candidate.self).count, 3)
    XCTAssertTrue(try target.list("obsCursor", SyncPosition.self).isEmpty)
    var corrupt = try JSONDecoder().decode(Backup.self, from: bytes).verified()
    corrupt.rows.removeAll { $0.kind == "obsEvent" }
    XCTAssertThrowsError(try target.restore(encode(corrupt)))
    XCTAssertEqual(try target.list("obsEvent", SpeechEvent.self).count, 2)
  }
  func testIsolatedLegacyCopy() throws {
    guard ProcessInfo.processInfo.environment["LEX_MIGRATE_COPY"] == "1" else {
      throw XCTSkip("需先复制旧库到 .work/v2/legacy.sqlite")
    }
    let path = ".work/v2/legacy.sqlite"
    try Store.checkCopy(path, version: 2)
    let store = try Store(path)
    try Store.checkCopy(path, version: 3)
    try store.validateLearning()
  }
}
extension V2Tests {
  @MainActor func testT06() async throws {
    let path = temp()
    let base = "https://mock.invalid/api/vocabulary"
    let p1 = try data("page-1")
    let p2 = try data("page-2")
    var calls = 0
    let first = try ObservationClient(vocabulary: base, token: "dummy", instance: "a") { req in
      calls += 1
      XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer dummy")
      XCTAssertEqual(req.url?.path, "/api/observations")
      XCTAssertFalse(req.url!.absoluteString.contains("dummy"))
      if calls == 1 {
        XCTAssertEqual(req.url?.query, "limit=20")
        return (p1, 200)
      }
      throw URLError(.notConnectedToInternet)
    }
    do {
      _ = try await first.sync(Store(path))
      XCTFail()
    } catch { XCTAssertEqual(calls, 2) }
    let db = try Store(path)
    XCTAssertEqual(try db.suggestions().count, 3)
    for code in [401, 404, 410, 200] {
      let broken = try ObservationClient(vocabulary: base, token: "dummy", instance: "a") { _ in
        (p1, code)
      }
      do {
        _ = try await broken.sync(db)
        XCTFail()
      } catch {
        if code == 401 || code == 404 {
          XCTAssertTrue(error.localizedDescription.contains(String(code)))
        }
      }
      XCTAssertEqual(try db.get("obsCursor", first.scope, SyncPosition.self)?.cursor, "p+1&x")
    }
    let second = try ObservationClient(vocabulary: base, token: "dummy", instance: "a") { req in
      XCTAssertTrue(req.url!.absoluteString.contains("cursor=p%2B1%26x"))
      return (p2, 200)
    }
    let report = try await second.sync(db)
    XCTAssertEqual(report.created, 1)
    try db.merge(page("page-1"))
    XCTAssertEqual(try db.get("obsCursor", first.scope, SyncPosition.self)?.cursor, "p2")
    let other = try ObservationClient(vocabulary: base, token: "dummy", instance: "b") { _ in
      (p2, 200)
    }
    XCTAssertNotEqual(first.scope, other.scope)
    let replay = try ObservationClient(vocabulary: base, token: "dummy", instance: "a") { req in
      req.url!.query!.contains("cursor") ? (p2, 200) : (p1, 200)
    }
    let total = try await replay.sync(db, replay: true)
    XCTAssertEqual(total.duplicate, 4)
  }
  func testT07() throws {
    let db = try Store(":memory:")
    let old = try JSONDecoder().decode(LexSuggestions.self, from: data("legacy"))
    try db.importLegacy(old)
    var s = try XCTUnwrap(db.suggestions().first)
    XCTAssertTrue(s.unlinked)
    XCTAssertFalse(s.row.countsError)
    var edit = s.candidate.edit
    edit.sense = "列车"
    try db.revise(s.id, edit: edit, status: .ignored)
    try db.importLegacy(old)
    s = try XCTUnwrap(db.suggestions().first)
    XCTAssertEqual(s.candidate.status, .ignored)
    XCTAssertEqual(s.candidate.edit.sense, "列车")
    XCTAssertEqual(s.row.sense_zh, "火车")
    try db.revise(s.id, edit: edit)
    try db.collect(s.id, edit: edit)
    let changed = try JSONDecoder().decode(
      LexSuggestions.self,
      from: Data(
        String(decoding: data("legacy"), as: UTF8.self).replacingOccurrences(of: "火车", with: "训练")
          .utf8))
    try db.importLegacy(changed)
    XCTAssertEqual(try db.suggestions().count, 2)
    XCTAssertEqual(try db.list("concept", Concept.self).first?.sense, "列车")
    XCTAssertTrue(try db.list("cards", Flash.self).isEmpty)
    try db.apply(Pack(URL(fileURLWithPath: "fixtures/demo.zip")))
    XCTAssertFalse(try db.suggestions()[0].unlinked)
    let broken = String(decoding: try data("sample-a"), as: UTF8.self).replacingOccurrences(
      of: "nce.b02.l002", with: "demo.b02.l001"
    ).replacingOccurrences(
      of: "\"item_id\": \"i1\"", with: "\"item_id\": \"i1\", \"sentence_id\": \"absent\"")
    XCTAssertTrue(try db.needsLink(ObservationWire.decode(Data(broken.utf8)).rows[0]))
    XCTAssertEqual(normalized(" ＢＡＮＫ  "), normalized("bank"))
    try db.merge(page())
    let bank = try db.suggestions().filter { $0.candidate.status == .pending }.prefix(2)
    for (i, c) in bank.enumerated() {
      var e = c.candidate.edit
      e.name = "bank"
      e.sense = ["银行", "河岸"][i]
      try db.collect(c.id, edit: e)
    }
    XCTAssertEqual(try db.list("concept", Concept.self).filter { $0.name == "bank" }.count, 2)
  }
}
extension V2Tests {
  func fixture(_ index: Int, _ type: Topic = .word, _ skill: Skill = .reading, audio: Bool = false)
    -> Observation
  {
    let meta = SessionMeta(
      source: "test", session_id: "s\(index)", occurred_at: "2026-12-27T10:00:00Z", lesson_id: nil)
    return Observation(
      event: SpeechEvent(session: meta, event_id: "e"), item_id: "a", type: type, skill: skill,
      concept: "available", sense_zh: "有空的", observed: "I available.", target: "I am available.",
      alternatives: nil, confidence: type == .pronunciation ? 0.4 : 1,
      lesson_id: audio ? "demo.b02.l001" : nil, sentence_id: audio ? "s1" : nil,
      error_type: type == .pronunciation ? "pronunciation" : "misuse", evidence_kind: "transcript",
      explanation_zh: "注意用法")
  }
  func approve(_ db: Store, _ rows: [Observation]) throws {
    try db.merge(ObservationPage(batches: [rows]))
    try db.confirmSuggestions(rows.map { Approval(id: $0.id, edit: Edit($0)) })
  }
  func testT03T04() throws {
    let db = try Store(":memory:")
    let rows = Array(try page().rows.dropFirst())
    try approve(db, rows)
    try approve(db, rows)
    try db.importLegacy(JSONDecoder().decode(LexSuggestions.self, from: data("legacy")))
    XCTAssertEqual(try db.list("cards", Flash.self).count, 2)
    XCTAssertTrue(try db.list("pending", Flash.self).isEmpty)
    let links = try db.list("training", TrainingLink.self)
    let gap = try XCTUnwrap(links.first { $0.question?.format == .gap })
    XCTAssertTrue(gap.question!.matches("eat"))
    XCTAssertTrue(gap.question!.matches("have"))
    let before = try db.get("cards", gap.cardID!, Flash.self)!.state.due
    let more = String(decoding: try data("sample-a"), as: UTF8.self).replacingOccurrences(
      of: "demo-20261227-01", with: "other"
    ).replacingOccurrences(of: "nce.b02.l002", with: "other.lesson")
    let row = try ObservationWire.decode(Data(more.utf8)).rows[1]
    try db.merge(ObservationPage(batches: [[row]]))
    try db.confirmSuggestions([Approval(id: row.id, edit: Edit(row), existing: gap.conceptID)])
    try db.updateTemplate(gap.id, from: row.id)
    XCTAssertEqual(try db.list("cards", Flash.self).count, 2)
    XCTAssertEqual(try db.get("cards", gap.cardID!, Flash.self)?.state.due, before)
    XCTAssertEqual(try db.get("concept", gap.conceptID, Concept.self)?.evidence.count, 2)
    XCTAssertEqual(Store.grouped(try db.suggestions()).first?.errors, 2)
    let grammar = try XCTUnwrap(links.first { $0.question?.format == .correction })
    let q = grammar.question!
    XCTAssertNil(q.lesson)
    try db.grade(
      grammar.cardID!, .good, event: "g",
      response: ResponseRecord(
        question: q, answer: q.answer, hint: false, skipped: false, correct: true, scorer: "self",
        seconds: 3, date: Date(), reviewEvent: "g"))
    XCTAssertThrowsError(try db.undoNew(grammar.id))
    try db.undoNew(gap.id)
    try db.validateLearning()
  }
  func testT05T11() throws {
    let path = temp()
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var next = clock
    do {
      let db = try Store(path) { clock }
      try db.apply(Pack(URL(fileURLWithPath: "fixtures/demo.zip")))
      let row = fixture(1, audio: true)
      try approve(db, [row])
      var e = Edit(row)
      e.skill = .listening
      try db.confirmSuggestions([Approval(id: row.id, edit: e)])
      let links = try db.list("training", TrainingLink.self)
      let hearing = try XCTUnwrap(links.first { $0.skill == .listening })
      let reading = try XCTUnwrap(links.first { $0.skill == .reading })
      let card = hearing.cardID!
      for _ in 0..<2 {
        try db.grade(
          card, .again, event: "event",
          response: ResponseRecord(
            question: hearing.question!, answer: "train", hint: true, skipped: false,
            correct: false, scorer: "self", seconds: 5, date: clock, reviewEvent: "event"))
      }
      next = try db.get("cards", card, Flash.self)!.state.due
      XCTAssertGreaterThan(next, clock)
      XCTAssertEqual(try db.get("cards", reading.cardID!, Flash.self)?.state.due, clock)
      XCTAssertEqual(try db.list("review_logs", Review.self).count, 1)
      try db.put("settings", "current", Progress(limit: 2))
      try approve(db, [fixture(2)])
      XCTAssertEqual(try db.list("pending", Flash.self).count, 1)
    }
    clock = next.addingTimeInterval(-1)
    let db = try Store(path) { clock }
    let card = try XCTUnwrap(
      db.list("training", TrainingLink.self).first { $0.skill == .listening }?.cardID)
    XCTAssertThrowsError(try db.grade(card, .good))
    clock = next
    let after = try Store(path) { clock }
    try after.grade(card, .good)
    try after.releasePending()
    XCTAssertEqual(try after.list("pending", Flash.self).count, 1)
    clock = clock.addingTimeInterval(86400)
    try after.releasePending()
    XCTAssertTrue(try after.list("pending", Flash.self).isEmpty)
  }
  func testT08() throws {
    let db = try Store(":memory:")
    let p = fixture(1, .pronunciation, .pronunciation)
    XCTAssertTrue(p.suspect)
    XCTAssertFalse(p.countsError)
    try approve(
      db,
      [
        p, fixture(2, .listening_pattern, .listening), fixture(3, .expression, .writing),
        fixture(4),
      ])
    let links = try db.list("training", TrainingLink.self)
    XCTAssertEqual(links.filter { $0.cardID == nil }.count, 1)
    XCTAssertTrue(links.compactMap { $0.question }.allSatisfy { !$0.automatic })
    XCTAssertEqual(try db.list("cards", Flash.self).count, 3)
  }
}
extension V2Tests {
  func answer(_ quiz: Quiz, skip: Bool = false, hint: Bool = false) -> ResponseRecord {
    let q = quiz.current!
    return ResponseRecord(
      question: q, answer: q.answer, hint: hint, skipped: skip, correct: nil, scorer: "locked",
      seconds: 2, date: Date(), quizID: quiz.id)
  }
  func testT09() throws {
    let path = temp()
    var saved: Quiz!
    var due = [String: Date]()
    do {
      let db = try Store(path)
      XCTAssertNil(try db.startQuiz())
      try db.merge(page())
      XCTAssertNil(try db.startQuiz())
      try approve(db, page().rows)
      due = Dictionary(
        uniqueKeysWithValues: try db.list("cards", Flash.self).map { ($0.id, $0.state.due) })
      let quiz = try XCTUnwrap(db.startQuiz(lesson: "nce.b02.l002"))
      XCTAssertEqual(quiz.items.count, 3)
      XCTAssertThrowsError(try db.submitQuiz(quiz.id))
      saved = try db.lockAnswer(quiz.id, answer(quiz))
      let q = quiz.current!
      try db.updateTemplate(q.conceptID + "|" + q.skill.rawValue, from: q.evidenceID)
      XCTAssertThrowsError(try db.undoNew(q.conceptID + "|" + q.skill.rawValue))
    }
    let db = try Store(path)
    var quiz = try XCTUnwrap(db.get("quiz", saved.id, Quiz.self))
    XCTAssertEqual(quiz.locked?.question, saved.current)
    XCTAssertEqual(try db.lockAnswer(quiz.id, answer(quiz)).locked?.id, saved.locked?.id)
    let first = quiz.locked!.id
    quiz = try db.scoreAnswer(quiz.id, first, selfScore: false)
    quiz = try db.scoreAnswer(quiz.id, first, selfScore: true)
    quiz = try db.lockAnswer(quiz.id, answer(quiz, hint: true))
    quiz = try db.scoreAnswer(quiz.id, quiz.locked!.id, selfScore: true)
    quiz = try db.lockAnswer(quiz.id, answer(quiz, skip: true))
    quiz = try db.submitQuiz(quiz.id)
    XCTAssertEqual(try db.submitQuiz(quiz.id).submitted, quiz.submitted)
    XCTAssertEqual(quiz.wrong.count, 1)
    XCTAssertTrue(quiz.answers.performance.contains("独立答对 0/2"))
    for _ in 0..<2 { quiz = try db.reinforce(quiz.id, first) }
    XCTAssertEqual(try db.list("quiz", Quiz.self).count, 2)
    XCTAssertEqual(
      Dictionary(
        uniqueKeysWithValues: try db.list("cards", Flash.self).map { ($0.id, $0.state.due) }), due)
    XCTAssertTrue(try db.list("review_logs", Review.self).isEmpty)
    let target = try Store(":memory:")
    try target.restore(db.backup())
    XCTAssertEqual(try target.list("quiz", Quiz.self).count, 2)
    try db.drop("training", db.list("training", TrainingLink.self)[0].id)
    XCTAssertThrowsError(try target.restore(db.backup()))
    XCTAssertEqual(try target.list("training", TrainingLink.self).count, 3)
  }
  func testFullQuiz() throws {
    let db = try Store(":memory:")
    try db.apply(Pack(URL(fileURLWithPath: "fixtures/demo.zip")))
    var rows = [
      fixture(1), fixture(2), fixture(3, .listening_pattern, .listening, audio: true),
      fixture(4, .word, .listening, audio: true), fixture(5, .expression, .writing),
      fixture(6, .expression, .speaking),
    ]
    rows += Array(try page().rows.dropFirst())
    rows += Array(
      try ObservationWire.decode(
        Data(
          String(decoding: data("sample-a"), as: UTF8.self).replacingOccurrences(
            of: "demo-20261227-01", with: "other"
          ).utf8)
      ).rows.dropFirst())
    try approve(db, rows)
    let quiz = try XCTUnwrap(db.startQuiz(lesson: "demo.b02.l001"))
    XCTAssertEqual(quiz.items.count, 10)
    XCTAssertEqual(Set(quiz.items.map { $0.question.format }).count, 6)
    XCTAssertEqual(quiz.items.filter { $0.source == .current }.count, 2)
    let hearing = quiz.items.first { $0.question.format == .dictation }!.question
    XCTAssertTrue(hearing.matches("  CAN we still catch the last train!"))
    XCTAssertFalse(hearing.matches("Can't we still catch the last train?"))
    var card = try db.list("cards", Flash.self)[0]
    card.paused = true
    try db.put("cards", card.id, card)
    XCTAssertEqual(try db.startQuiz()?.items.count, 9)
  }
}
extension V2Tests {
  func testOldCardMappingAndPause() throws {
    let db = try Store(":memory:")
    let a = Attempt(
      date: Date(), lesson: "l", line: "s", skill: "阅读", answer: "有空的", expected: "available",
      good: false, help: false)
    try db.issue(a, identity: "old")
    var old = try XCTUnwrap(db.list("cards", Flash.self).first)
    old.paused = true
    try db.put("cards", old.id, old)
    try approve(db, [fixture(1)])
    XCTAssertEqual(try db.list("training", TrainingLink.self).first?.cardID, old.id)
    try db.issue(a, identity: "other")
    XCTAssertEqual(try db.list("cards", Flash.self).count, 1)
    XCTAssertNil(try db.startQuiz())
    XCTAssertTrue(try db.get("cards", old.id, Flash.self)!.paused)
    let other = try Store(":memory:")
    try other.restore(db.backup())
    XCTAssertEqual(try other.list("cards", Flash.self).first?.state.due, old.state.due)
    XCTAssertNil(ObservationWire.date("2026-02-31T09:00:00Z"))
  }
}
