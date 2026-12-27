import Foundation

extension Store {
  func needsLink(_ row: Observation) throws -> Bool {
    guard let lesson = row.lesson_id else { return false }
    guard let l = try get("lessons", lesson, Lesson.self) else { return true }
    return row.sentence_id.map { id in !l.sentences.contains { $0.id == id } } ?? false
  }
  func preview(_ page: ObservationPage) throws -> MergeReport {
    var report = MergeReport()
    var sessions = [String: SessionMeta]()
    var seen = [String: Observation]()
    for row in page.rows {
      let meta = row.event.session
      let oldMeta = try sessions[meta.id] ?? get("obsSession", meta.id, SessionMeta.self)
      let old = try seen[row.id] ?? get("observation", row.id, Observation.self)
      if let oldMeta, oldMeta != meta {
        report.conflicts += 1
        continue
      }
      if let old {
        if old == row { report.duplicate += 1 } else { report.conflicts += 1 }
        continue
      }
      sessions[meta.id] = meta
      seen[row.id] = row
      report.created += 1
      if try needsLink(row) || row.suspect { report.checkCount += 1 }
    }
    return report
  }
  @discardableResult func merge(_ page: ObservationPage, position: SyncPosition? = nil) throws
    -> MergeReport
  {
    var report = MergeReport()
    try transaction {
      report = try preview(page)
      try check(report.conflicts == 0, "conflict · 会话元数据或同编号的内容发生变化，本批未写入")
      try insertNew(page.rows)
      if let position { try put("obsCursor", position.scope, position) }
    }
    return report
  }
  func insertNew(_ rows: [Observation]) throws {
    for row in rows {
      if try get("observation", row.id, Observation.self) != nil { continue }
      let meta = row.event.session
      try put("obsSession", meta.id, meta)
      try put("obsEvent", row.event.id, row.event)
      try put("observation", row.id, row)
      try put("candidate", row.id, Candidate(id: row.id, revisions: [Edit(row)]))
    }
  }
  func validateLearning() throws {
    try validateTraining()
    for e in try list("obsEvent", SpeechEvent.self) {
      try check(try get("obsSession", e.session.id, SessionMeta.self) == e.session)
    }
    for o in try list("observation", Observation.self) {
      try check(try get("obsEvent", o.event.id, SpeechEvent.self) == o.event)
      try check(try get("candidate", o.id, Candidate.self) != nil)
    }
    for c in try list("candidate", Candidate.self) {
      try check(!c.revisions.isEmpty)
      try check(try get("observation", c.id, Observation.self) != nil)
      if c.status == .accepted {
        guard let id = c.conceptID,
          try get("concept", id, Concept.self)?.evidence.contains(c.id) == true
        else { throw Invalid("候选引用损坏") }
      }
    }
    for concept in try list("concept", Concept.self) {
      for ref in concept.evidence {
        try check(try get("candidate", ref, Candidate.self)?.conceptID == concept.id)
      }
    }
    _ = try list("obsCursor", SyncPosition.self)
  }
}

struct Suggestion: Identifiable {
  let row: Observation
  let candidate: Candidate
  let unlinked: Bool
  var id: String { row.id }
  var group: String {
    row.type.rawValue + "|" + normalized(candidate.edit.name) + "|"
      + normalized(candidate.edit.sense)
  }
}
struct SuggestionGroup: Identifiable {
  let id: String
  let members: [Suggestion]
  var important: Bool { members.contains { $0.candidate.edit.important } }
  var sessions: Int { Set(members.map { $0.row.event.session.id }).count }
  var events: Int { Set(members.map { $0.row.event.id }).count }
  var errors: Int { Set(members.filter { $0.row.countsError }.map { $0.row.event.id }).count }
  var latest: Date { members.map { $0.row.event.session.date }.max() ?? .distantPast }
}
extension Store {
  func suggestions() throws -> [Suggestion] {
    let rows = try list("observation", Observation.self)
    let lookup = try list("candidate", Candidate.self).reduce(into: [String: Candidate]()) {
      $0[$1.id] = $1
    }
    return try rows.map { row in
      guard let c = lookup[row.id], !c.revisions.isEmpty else { throw Invalid("无效候选") }
      return try Suggestion(row: row, candidate: c, unlinked: needsLink(row))
    }
  }
  static func grouped(_ suggestions: [Suggestion]) -> [SuggestionGroup] {
    Dictionary(grouping: suggestions, by: { $0.group }).map { key, items in
      SuggestionGroup(
        id: key, members: items.sorted { $0.row.event.session.date > $1.row.event.session.date })
    }.sorted {
      if $0.important != $1.important { return $0.important }
      if $0.sessions != $1.sessions { return $0.sessions > $1.sessions }
      if $0.latest != $1.latest { return $0.latest > $1.latest }
      return $0.id < $1.id
    }
  }
  func revise(_ id: String, edit: Edit, status: Decision = .pending) throws {
    try transaction {
      guard var c = try get("candidate", id, Candidate.self), c.status != .accepted,
        status != .accepted
      else { throw Invalid("已处理") }
      try validateEdit(edit)
      if c.edit != edit { c.revisions.append(edit) }
      c.status = status
      try put("candidate", id, c)
    }
  }
  func validateEdit(_ edit: Edit) throws {
    try check(
      !normalized(edit.name).isEmpty && edit.name.unicodeScalars.count <= 200
        && edit.sense.unicodeScalars.count <= 500 && edit.target.unicodeScalars.count <= 1000,
      "请检查知识点、释义与答案长度")
  }
  // Called inside the same transaction as card creation.
  func associate(_ id: String, edit: Edit, existing: String?) throws -> Concept {
    guard var c = try get("candidate", id, Candidate.self),
      let row = try get("observation", id, Observation.self), c.status != .ignored
    else { throw Invalid("候选不可用") }
    if let linked = c.conceptID, let concept = try get("concept", linked, Concept.self) {
      return concept
    }
    try validateEdit(edit)
    var concept = Concept(id: UUID().uuidString, type: row.type, name: edit.name, sense: edit.sense)
    if let existing {
      guard let old = try get("concept", existing, Concept.self), old.type == row.type else {
        throw Invalid("知识点类型不匹配")
      }
      concept = old
    }
    if c.edit != edit { c.revisions.append(edit) }
    c.status = .accepted
    c.conceptID = concept.id
    if let lesson = row.lesson_id { concept.lessons.insert(lesson) }
    concept.evidence.insert(id)
    concept.aliases.formUnion([edit.name, row.concept])
    try put("concept", concept.id, concept)
    try put("candidate", id, c)
    return concept
  }
  func collect(_ id: String, edit: Edit, existing: String? = nil) throws {
    try transaction { _ = try associate(id, edit: edit, existing: existing) }
  }
}
