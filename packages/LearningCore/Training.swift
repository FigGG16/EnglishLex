import FSRS
import Foundation

enum Format: String, Codable, CaseIterable {
  case meaning, dictation, gap, correction, translation, oral
  var label: String {
    switch self {
    case .meaning: return "词义"
    case .dictation: return "听写"
    case .gap: return "搭配填空"
    case .correction: return "语法纠错"
    case .translation: return "中译英"
    case .oral: return "口头表达"
    }
  }
}
struct Question: Codable, Identifiable, Equatable {
  var id = UUID().uuidString
  let conceptID, evidenceID: String
  let topic: Topic
  let skill: Skill
  var format: Format
  var prompt, answer: String
  var variants: [String]
  var explanation: String
  var lesson, line, media: String?
  var version = 1
  var automatic: Bool { format == .dictation || (skill == .spelling && topic == .word) }
  func matches(_ input: String) -> Bool {
    let tokens = words(input)
    return !tokens.isEmpty && ([answer] + variants).contains { words($0) == tokens }
  }
}
struct TrainingLink: Codable, Identifiable {
  let conceptID: String
  let skill: Skill
  var cardID: String?
  var question: Question?
  var sourceID: String
  var id: String { conceptID + "|" + skill.rawValue }
}
struct ResponseRecord: Codable, Identifiable {
  var id = UUID().uuidString
  let question: Question
  let answer: String
  let hint, skipped: Bool
  var correct: Bool?
  var scorer: String
  let seconds: Int
  let date: Date
  var reviewEvent: String?
  var quizID: String?
}
extension Array where Element == ResponseRecord {
  var performance: String {
    let scored = filter { !$0.skipped && $0.correct != nil }
    let good = scored.filter { $0.correct == true && !$0.hint }.count
    let helped = scored.filter { $0.hint && $0.correct == true }.count
    return
      "独立答对 \(good)/\(scored.count) · 提示 \(scored.filter{$0.hint}.count) 次（答对 \(helped)） · 跳过 \(filter{$0.skipped}.count)"
  }
}
struct Approval {
  let id: String
  var edit: Edit
  var existing: String? = nil
  var legacy: String? = nil
}
extension Store {
  func aligned(_ q: Question) throws -> Lesson? {
    guard let lesson = q.lesson, let l = try get("lessons", lesson, Lesson.self),
      let media = l.audio, media == q.media,
      let s = l.sentences.first(where: { $0.id == q.line }), s.startMs != nil, s.endMs != nil,
      s.text == q.answer
    else { return nil }
    return l
  }
  func question(_ row: Observation, _ edit: Edit, _ concept: Concept) throws -> Question? {
    let name = concept.name
    let skill = edit.skill
    let sense = concept.sense.isEmpty ? edit.sense : concept.sense
    let target = edit.target
    var q = Question(
      conceptID: concept.id, evidenceID: row.id, topic: concept.type, skill: skill,
      format: .translation, prompt: "", answer: target, variants: row.alternatives ?? [],
      explanation: row.explanation_zh, lesson: row.lesson_id, line: row.sentence_id)
    if skill == .listening || row.type == .listening_pattern {
      guard let lesson = row.lesson_id, let l = try get("lessons", lesson, Lesson.self),
        let s = l.sentences.first(where: { $0.id == row.sentence_id }), s.startMs != nil,
        s.endMs != nil, let audio = l.audio, try self.audio(l) != nil
      else { return nil }
      q.format = .dictation
      q.prompt = "听原录音，写下这句话"
      q.answer = s.text
      q.media = audio
      q.variants = []
      if let zh = s.zh { q.explanation = zh + " · " + q.explanation }
    } else if skill == .pronunciation || row.type == .pronunciation {
      q.format = .oral
      q.prompt = "听示范后跟读，回放并自行对比"
      q.answer = target.isEmpty ? name : target
    } else {
      switch row.type {
      case .word:
        if skill == .reading {
          q.format = .meaning
          q.prompt = name + " 是什么意思？"
          q.answer = sense.isEmpty ? target : sense
          q.variants = []
        } else {
          q.format = skill == .speaking ? .oral : .translation
          q.prompt = sense.isEmpty ? "根据原话改写：" + (row.observed ?? "") : "用英语表达「" + sense + "」"
          q.answer = name
          q.variants = []
          if sense.isEmpty { return nil }
        }
      case .collocation:
        let pieces = words(name)
        guard let verb = pieces.first,
          let range = target.range(
            of: "\\b" + NSRegularExpression.escapedPattern(for: verb) + "\\b",
            options: [.regularExpression, .caseInsensitive])
        else {
          if let text = row.observed, normalized(text) != normalized(target) {
            q.format = .correction
            q.prompt = "改写搭配：" + text
            break
          }
          return nil
        }
        q.format = .gap
        q.prompt = target.replacingCharacters(in: range, with: "_____")
        q.answer = String(target[range])
        let left = String(target[..<range.lowerBound])
        let right = String(target[range.upperBound...])
        let variants = q.variants.compactMap { v -> String? in
          guard v.hasPrefix(left), v.hasSuffix(right), v.count > left.count + right.count else {
            return nil
          }
          return String(v.dropFirst(left.count).dropLast(right.count))
        }
        q.variants = Array(Set(variants + q.variants + [target])).sorted()
      case .grammar:
        guard let observed = row.observed, normalized(observed) != normalized(target) else {
          return nil
        }
        q.format = .correction
        q.prompt = "请改正：" + observed
      case .expression:
        q.format = skill == .speaking ? .oral : .translation
        guard !sense.isEmpty || row.observed != nil else { return nil }
        q.prompt = sense.isEmpty ? "换一种自然的说法：" + (row.observed ?? "") : "用英语表达：" + sense
      case .pronunciation, .listening_pattern: return nil
      }
    }
    guard !normalized(q.answer).isEmpty, !normalized(q.prompt).isEmpty,
      normalized(q.prompt) != normalized(q.answer)
    else { return nil }
    return q
  }
  func legacyOptions(_ edit: Edit) throws -> [Flash] {
    let used = Set(try list("training", TrainingLink.self).compactMap { $0.cardID })
    return try (list("cards", Flash.self) + list("pending", Flash.self)).filter {
      !used.contains($0.id) && normalized($0.front) == normalized(edit.name)
        && ($0.skill == edit.skill.label || ($0.skill == "听写" && edit.skill == .listening))
    }
  }
  func confirmSuggestions(_ approvals: [Approval]) throws {
    try transaction {
      for a in approvals {
        guard let row = try get("observation", a.id, Observation.self) else { throw Invalid() }
        let concept = try associate(a.id, edit: a.edit, existing: a.existing)
        let key = concept.id + "|" + a.edit.skill.rawValue
        let old = try get("training", key, TrainingLink.self)
        if old?.cardID != nil { continue }
        let question = try question(row, a.edit, concept)
        var link = TrainingLink(
          conceptID: concept.id, skill: a.edit.skill, question: question, sourceID: a.id)
        if let q = question {
          let options = try legacyOptions(a.edit)
          let certain = options.filter {
            !concept.sense.isEmpty && normalized($0.back) == normalized(concept.sense)
          }
          if let legacy = a.legacy, legacy != "new" {
            try check(options.contains { $0.id == legacy }, "旧卡已关联")
            link.cardID = legacy
          } else if a.legacy == nil && certain.count == 1 {
            link.cardID = certain[0].id
          } else {
            try check(a.legacy == "new" || options.isEmpty, "请选择关联旧卡或单独建立卡片")
            var state = FSRSDefaults().createEmptyCard(now: now())
            state.due = now()
            let card = Flash(
              id: "concept|" + key, lesson: row.lesson_id, line: row.sentence_id,
              skill: a.edit.skill.label, front: q.prompt, back: q.answer, created: now(),
              state: state)
            try put("pending", card.id, card)
            link.cardID = card.id
          }
        }
        try put("training", key, link)
      }
      try releasePending()
    }
  }
  func updateTemplate(_ key: String, from id: String) throws {
    try transaction {
      guard var link = try get("training", key, TrainingLink.self), link.cardID != nil,
        let c = try get("concept", link.conceptID, Concept.self), c.evidence.contains(id),
        let o = try get("observation", id, Observation.self),
        var e = try get("candidate", id, Candidate.self)?.edit
      else { throw Invalid() }
      e.skill = link.skill
      guard var q = try question(o, e, c) else { throw Invalid("待补材料") }
      q.version = (link.question?.version ?? 0) + 1
      link.question = q
      link.sourceID = id
      try put("training", key, link)
    }
  }
  func undoNew(_ key: String) throws {
    try transaction {
      guard let link = try get("training", key, TrainingLink.self),
        var c = try get("concept", link.conceptID, Concept.self)
      else { throw Invalid() }
      if let card = link.cardID {
        let logs = try list("review_logs", Review.self)
        try check(
          try !list("quiz", Quiz.self).contains {
            $0.items.contains {
              $0.question.conceptID == link.conceptID && $0.question.skill == link.skill
            }
          }, "已有小测历史，只能暂停")
        try check(card == "concept|" + key && !logs.contains { $0.card == card }, "已有历史或关联旧卡，只能暂停")
        try drop("pending", card)
        try drop("cards", card)
      }
      try drop("training", key)
      if try !list("training", TrainingLink.self).contains(where: { $0.conceptID == c.id }) {
        for id in c.evidence {
          guard var candidate = try get("candidate", id, Candidate.self) else { throw Invalid() }
          candidate.status = .pending
          candidate.conceptID = nil
          try put("candidate", id, candidate)
        }
        c.evidence.removeAll()
        try drop("concept", c.id)
      }
    }
  }
  func validateTraining() throws {
    try validateQuizzes()
    var used = Set<String>()
    for link in try list("training", TrainingLink.self) {
      guard let concept = try get("concept", link.conceptID, Concept.self),
        concept.evidence.contains(link.sourceID),
        try get("training", link.id, TrainingLink.self)?.sourceID == link.sourceID,
        (link.cardID == nil) == (link.question == nil)
      else { throw Invalid("知识点引用损坏") }
      if let card = link.cardID {
        guard used.insert(card).inserted, let q = link.question, q.conceptID == concept.id,
          q.skill == link.skill, q.evidenceID == link.sourceID,
          try get("cards", card, Flash.self) != nil || get("pending", card, Flash.self) != nil
        else { throw Invalid("复习关联损坏") }
      }
    }
    for mistake in try list("trainingMistake", ResponseRecord.self) {
      guard let event = mistake.reviewEvent,
        try get("reviewAnswer", event, ResponseRecord.self)?.id == mistake.id,
        mistake.correct == false
      else { throw Invalid("错题引用损坏") }
    }
    for answer in try list("reviewAnswer", ResponseRecord.self) {
      let q = answer.question
      guard let id = answer.reviewEvent, let log = try get("review_logs", id, Review.self),
        let link = try get("training", q.conceptID + "|" + q.skill.rawValue, TrainingLink.self),
        link.cardID == log.card,
        try get("concept", q.conceptID, Concept.self)?.evidence.contains(q.evidenceID) == true,
        answer.quizID == nil, answer.correct == (log.grade != .again), !answer.skipped
      else { throw Invalid("评分引用损坏") }
    }
  }
}
