import Foundation

enum Skill: String, Codable, CaseIterable {
  case reading, listening, spelling, speaking, writing, pronunciation
  var label: String {
    switch self {
    case .reading: return "阅读"
    case .listening: return "听辨"
    case .spelling: return "拼写"
    case .speaking: return "口头"
    case .writing: return "写作"
    case .pronunciation: return "发音"
    }
  }
}
enum Topic: String, Codable, CaseIterable {
  case word, collocation, grammar, expression, pronunciation, listening_pattern
  var label: String {
    switch self {
    case .word: return "单词"
    case .collocation: return "搭配"
    case .grammar: return "语法"
    case .expression: return "表达"
    case .pronunciation: return "发音"
    case .listening_pattern: return "听力现象"
    }
  }
}
func normalized(_ s: String) -> String {
  s.precomposedStringWithCompatibilityMapping.lowercased().split(whereSeparator: { $0.isWhitespace }
  ).joined(separator: " ")
}
struct SessionMeta: Codable, Equatable {
  let source, session_id, occurred_at: String
  let lesson_id: String?
  var id: String { source + "|" + session_id }
  var date: Date { ObservationWire.date(occurred_at) ?? .distantPast }
}
struct SpeechEvent: Codable, Equatable {
  let session: SessionMeta
  let event_id: String
  var id: String { session.id + "|" + event_id }
}
struct Observation: Codable, Equatable, Identifiable {
  let event: SpeechEvent
  let item_id: String
  let type: Topic
  let skill: Skill
  let concept: String
  let sense_zh, observed, target: String?
  let alternatives: [String]?
  let confidence: Double?
  let lesson_id, sentence_id: String?
  let error_type, evidence_kind, explanation_zh: String
  var id: String { event.session.id + "|" + item_id }
  var suspect: Bool {
    (confidence ?? 1) < 0.7
      || (evidence_kind == "transcript" && ["pronunciation", "fluency"].contains(error_type))
  }
  var countsError: Bool {
    !suspect && evidence_kind != "model_suggestion"
      && !["none", "unknown", "unnatural"].contains(error_type)
  }
}
struct ObservationPage {
  let batches: [[Observation]]
  var next: String? = nil
  var more = false
  var rows: [Observation] { batches.flatMap { $0 } }
}
enum ObservationWire {
  typealias Obj = [String: Any]
  static let maxBatch = 262144, maxPage = 13 * 1024 * 1024
  static func date(_ s: String) -> Date? {
    guard
      s.range(
        of:
          #"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$"#,
        options: .regularExpression) != nil
    else { return nil }
    let parts = s.prefix(19).split { !$0.isNumber }.compactMap { Int($0) }
    guard parts.count == 6, parts[0] > 0, parts[3] < 24, parts[4] < 60, parts[5] < 60,
      DateComponents(
        calendar: Calendar(identifier: .gregorian), year: parts[0], month: parts[1], day: parts[2]
      ).isValidDate
    else { return nil }
    if !s.hasSuffix("Z") {
      let zone = s.suffix(5).split(separator: ":").compactMap { Int($0) }
      guard zone.count == 2, zone[0] < 24, zone[1] < 60 else { return nil }
    }
    let f = ISO8601DateFormatter()
    if s.contains(".") { f.formatOptions.insert(.withFractionalSeconds) }
    return f.date(from: s)
  }
  static func decode(_ data: Data, requirePage: Bool = false) throws -> ObservationPage {
    try check(data.count <= maxPage, "invalid_input $ · 响应过大")
    guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? Obj else {
      throw Invalid("invalid_input $")
    }
    if !requirePage && obj["batches"] == nil {
      try check(data.count <= maxBatch, "invalid_input $ · 超过 256 KiB")
      return ObservationPage(batches: [try batch(obj, "$")])
    }
    try fields(obj, "schema_version batches next_cursor has_more", "$")
    guard let entries = obj["batches"] as? [Obj], entries.count <= 50 else {
      throw Invalid("invalid_input $.batches")
    }
    guard let flag = obj["has_more"] as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else {
      throw Invalid("invalid_input $.has_more")
    }
    let next = try text(obj, "next_cursor", "$", 4096, nullable: true)
    try check(
      obj["next_cursor"] != nil && (!flag.boolValue || next != nil), "invalid_input $.next_cursor")
    let batches = try entries.enumerated().map { i, b -> [Observation] in
      let size = try JSONSerialization.data(withJSONObject: b, options: .withoutEscapingSlashes)
        .count
      try check(size <= maxBatch, "invalid_input $.batches[\(i)] · 超过 256 KiB")
      return try batch(b, "$.batches[\(i)]")
    }
    return ObservationPage(batches: batches, next: next, more: flag.boolValue)
  }
  static func fields(_ o: Obj, _ allowed: String, _ path: String) throws {
    let keys = Set(allowed.split(separator: " ").map(String.init))
    if let key = o.keys.first(where: { !keys.contains($0) }) {
      throw Invalid("invalid_input " + path + "." + String(key.prefix(48)))
    }
    if keys.contains("schema_version") {
      guard let v = o["schema_version"] as? NSNumber, CFGetTypeID(v) != CFBooleanGetTypeID(),
        v.doubleValue == 1
      else { throw Invalid("unsupported_version " + path + ".schema_version") }
    }
  }
  static func text(
    _ o: Obj, _ k: String, _ path: String, _ limit: Int = 1000, nullable: Bool = false
  ) throws -> String? {
    guard let value = o[k] else { return nil }
    if nullable && value is NSNull { return nil }
    guard let s = value as? String, s.unicodeScalars.count <= limit, !normalized(s).isEmpty else {
      throw Invalid("invalid_input " + path + "." + k)
    }
    return s
  }
  static func required(_ o: Obj, _ k: String, _ path: String, _ n: Int = 1000) throws -> String {
    guard let x = try text(o, k, path, n) else { throw Invalid("invalid_input " + path + "." + k) }
    return x
  }
  static func identifier(_ o: Obj, _ k: String, _ p: String) throws -> String {
    let x = try required(o, k, p, 128)
    try check(
      x.range(of: "[^A-Za-z0-9_.:-]", options: .regularExpression) == nil,
      "invalid_input " + p + "." + k)
    return x
  }
  static func lesson(_ o: Obj, _ p: String) throws -> String? {
    if o["lesson_id"] == nil || o["lesson_id"] is NSNull { return nil }
    return try identifier(o, "lesson_id", p)
  }
  static func batch(_ root: Obj, _ p: String) throws -> [Observation] {
    try fields(root, "schema_version source session_id occurred_at lesson_id items", p)
    let source = try required(root, "source", p)
    try check(
      ["gemini_live", "gemini_text", "chatgpt", "manual"].contains(source),
      "invalid_input " + p + ".source")
    let time = try required(root, "occurred_at", p)
    try check(date(time) != nil, "invalid_input " + p + ".occurred_at")
    let session = try SessionMeta(
      source: source, session_id: identifier(root, "session_id", p), occurred_at: time,
      lesson_id: lesson(root, p))
    guard let entries = root["items"] as? [Obj], (1...50).contains(entries.count) else {
      throw Invalid("invalid_input " + p + ".items")
    }
    var ids = Set<String>()
    return try entries.enumerated().map { i, o in
      let path = p + ".items[\(i)]"
      try fields(
        o,
        "item_id event_id type skill concept sense_zh observed target alternatives confidence lesson_id sentence_id error_type evidence_kind explanation_zh",
        path)
      let id = try identifier(o, "item_id", path)
      try check(ids.insert(id).inserted, "invalid_input " + path + ".item_id")
      let event = try SpeechEvent(session: session, event_id: identifier(o, "event_id", path))
      guard let topic = Topic(rawValue: try required(o, "type", path)) else {
        throw Invalid("invalid_input " + path + ".type")
      }
      guard let skill = Skill(rawValue: try required(o, "skill", path)) else {
        throw Invalid("invalid_input " + path + ".skill")
      }
      let error = try required(o, "error_type", path)
      let evidence = try required(o, "evidence_kind", path)
      try check(
        [
          "unknown", "confuse", "misuse", "collocation_error", "unnatural", "pronunciation",
          "fluency", "misheard", "none",
        ].contains(error), "invalid_input " + path + ".error_type")
      try check(
        ["transcript", "user_report", "model_suggestion"].contains(evidence),
        "invalid_input " + path + ".evidence_kind")
      let observed = try text(o, "observed", path)
      let target = try text(o, "target", path)
      let sense = try text(o, "sense_zh", path, 200)
      try check(evidence != "transcript" || observed != nil, "invalid_input " + path + ".observed")
      try check(target != nil || sense != nil, "invalid_input " + path + ".target")
      let lessonID = try o["lesson_id"] == nil ? session.lesson_id : lesson(o, path)
      let sentence = try o["sentence_id"] == nil ? nil : identifier(o, "sentence_id", path)
      try check(sentence == nil || lessonID != nil, "invalid_input " + path + ".sentence_id")
      let variants = o["alternatives"] as? [String]
      if o["alternatives"] != nil {
        guard let variants, variants.count <= 5,
          variants.allSatisfy({ !normalized($0).isEmpty && $0.unicodeScalars.count <= 1000 })
        else { throw Invalid("invalid_input " + path + ".alternatives") }
      }
      let number = o["confidence"] as? NSNumber
      if o["confidence"] != nil {
        guard let number, CFGetTypeID(number) != CFBooleanGetTypeID(),
          (0...1).contains(number.doubleValue)
        else { throw Invalid("invalid_input " + path + ".confidence") }
      }
      return try Observation(
        event: event, item_id: id, type: topic, skill: skill,
        concept: required(o, "concept", path, 200), sense_zh: sense, observed: observed,
        target: target, alternatives: variants, confidence: number?.doubleValue,
        lesson_id: lessonID, sentence_id: sentence, error_type: error, evidence_kind: evidence,
        explanation_zh: required(o, "explanation_zh", path))
    }
  }
}

enum Decision: String, Codable { case pending, accepted, ignored }
struct Edit: Codable, Equatable {
  var name, sense, target: String
  var skill: Skill
  var important = false
  init(_ row: Observation) {
    name = row.concept
    sense = row.sense_zh ?? ""
    target = row.target ?? ""
    skill = row.skill
  }
}
struct Candidate: Codable, Identifiable {
  let id: String
  var revisions: [Edit]
  var status = Decision.pending
  var conceptID: String?
  var edit: Edit { revisions.last! }
}
struct Concept: Codable, Identifiable {
  let id: String
  let type: Topic
  var name, sense: String
  var aliases = Set<String>(), lessons = Set<String>(), evidence = Set<String>()
}
struct SyncPosition: Codable {
  let scope: String
  let cursor: String?
  let date: Date
}
struct MergeReport {
  var created = 0, duplicate = 0, checkCount = 0, conflicts = 0
  var summary: String { "新增 \(created) 条，已见 \(duplicate) 条，需核对 \(checkCount) 条，冲突 \(conflicts) 条" }
}
