import Foundation

enum QuizSource: String, Codable {
  case current = "当前课"
  case weak = "历史薄弱"
  case recent = "近期对话"
  case extra = "额外练习"
}
struct QuizItem: Codable {
  let question: Question
  let source: QuizSource
}
struct Quiz: Codable, Identifiable {
  var id = UUID().uuidString
  let created: Date
  let lesson: String?
  let items: [QuizItem]
  var answers = [ResponseRecord]()
  var locked: ResponseRecord?
  var submitted: Date?
  var reinforcement = [String: String]()
  var current: Question? {
    items.indices.contains(answers.count) ? items[answers.count].question : nil
  }
  var wrong: [ResponseRecord] { answers.filter { $0.correct == false && !$0.skipped } }
}
extension Store {
  func available(_ q: Question) throws -> Bool {
    guard q.format == .dictation else { return true }
    guard let l = try aligned(q) else { return false }
    return try audio(l) != nil
  }
  func startQuiz(lesson: String? = nil) throws -> Quiz? {
    let active = Set(
      try (list("cards", Flash.self) + list("pending", Flash.self)).filter { !$0.paused }.map {
        $0.id
      })
    let past = try list("quiz", Quiz.self).filter { $0.submitted != nil }.flatMap { $0.wrong }
    let misses = try list("trainingMistake", ResponseRecord.self) + past
    let weak = Set(misses.map { $0.question.conceptID })
    let old = Set(
      try list("review_logs", Review.self).filter { $0.grade == .again }.map { $0.card })
    var pool = [(q: Question, choices: [QuizSource], date: Date)]()
    for link in try list("training", TrainingLink.self) {
      guard let card = link.cardID, active.contains(card), let q = link.question, try available(q),
        let c = try get("concept", q.conceptID, Concept.self),
        let o = try get("observation", q.evidenceID, Observation.self),
        try get("candidate", q.evidenceID, Candidate.self)?.status == .accepted
      else { continue }
      var choices = [QuizSource]()
      if let lesson, c.lessons.contains(lesson) { choices.append(.current) }
      if weak.contains(c.id) || old.contains(card) { choices.append(.weak) }
      if o.event.session.source != "legacy" { choices.append(.recent) }
      pool.append((q, choices, o.event.session.date))
    }
    pool.sort { $0.date > $1.date }
    var formats: [Format: Int] = [
      .meaning: 2, .dictation: 2, .gap: 2, .correction: 2, .translation: 1, .oral: 1,
    ]
    var quotas: [QuizSource: Int] = [.current: 5, .weak: 3, .recent: 2]
    var items = [QuizItem]()
    while !pool.isEmpty && items.count < 10 {
      var best = -1
      var pick: QuizItem?
      for entry in pool {
        let f = entry.q.format
        for source in entry.choices.isEmpty ? [.extra] : entry.choices {
          let score =
            (formats[f, default: 0] > 0 ? 20 : 0) + (quotas[source, default: 0] > 0 ? 10 : 0)
            + max(0, quotas[source, default: 0])
          if score > best {
            pick = QuizItem(question: entry.q, source: source)
            best = score
          }
        }
      }
      guard let pick else { break }
      items.append(pick)
      formats[pick.question.format, default: 0] -= 1
      quotas[pick.source, default: 0] -= 1
      pool.removeAll { $0.q.conceptID == pick.question.conceptID }
    }
    if items.isEmpty { return nil }
    let quiz = Quiz(created: now(), lesson: lesson, items: items)
    try put("quiz", quiz.id, quiz)
    return quiz
  }
  private func modifyQuiz(_ id: String, _ action: (inout Quiz) throws -> Void) throws -> Quiz {
    var result: Quiz?
    try transaction {
      guard var quiz = try get("quiz", id, Quiz.self) else { throw Invalid("找不到小测") }
      try action(&quiz)
      try put("quiz", id, quiz)
      result = quiz
    }
    return result!
  }
  func lockAnswer(_ id: String, _ response: ResponseRecord) throws -> Quiz {
    try modifyQuiz(id) { quiz in
      if quiz.answers.contains(where: { $0.question.id == response.question.id })
        || quiz.locked != nil
      {
        return
      }
      guard let q = quiz.current, q == response.question, response.quizID == id,
        response.reviewEvent == nil, response.seconds >= 0, quiz.submitted == nil
      else { throw Invalid("题目已变更") }
      var r = response
      r.correct = nil
      r.scorer = "locked"
      if r.skipped {
        r.scorer = "skip"
        quiz.answers.append(r)
      } else {
        try check(!normalized(r.answer).isEmpty && (try available(q)), "请先作答，缺少材料时可跳过")
        quiz.locked = r
      }
    }
  }
  func scoreAnswer(_ id: String, _ attempt: String, selfScore: Bool? = nil) throws -> Quiz {
    try modifyQuiz(id) { quiz in
      if quiz.answers.contains(where: { $0.id == attempt }) { return }
      guard var r = quiz.locked, r.id == attempt else { throw Invalid("请先锁定作答") }
      if r.question.automatic {
        r.correct = r.question.matches(r.answer)
        r.scorer = "text"
      } else {
        guard let selfScore else { throw Invalid("需要自评") }
        r.correct = selfScore
        r.scorer = "self"
      }
      quiz.answers.append(r)
      quiz.locked = nil
    }
  }
  func submitQuiz(_ id: String) throws -> Quiz {
    try modifyQuiz(id) { quiz in
      guard quiz.submitted == nil else { return }
      try check(quiz.current == nil && quiz.locked == nil, "还有未完成的题目")
      quiz.submitted = now()
    }
  }
  // Every eligible item already owns a card. Reuse it and keep extra practice outside FSRS.
  func reinforce(_ id: String, _ attempt: String) throws -> Quiz {
    try modifyQuiz(id) { quiz in
      if quiz.reinforcement[attempt] != nil { return }
      guard quiz.submitted != nil, let r = quiz.wrong.first(where: { $0.id == attempt }) else {
        throw Invalid()
      }
      let q = r.question
      guard let link = try get("training", q.conceptID + "|" + q.skill.rawValue, TrainingLink.self),
        let card = link.cardID,
        let flash = try get("cards", card, Flash.self) ?? get("pending", card, Flash.self),
        !flash.paused, try available(q)
      else { throw Invalid("请恢复卡片或补充材料") }
      let extra = Quiz(
        created: now(), lesson: q.lesson, items: [QuizItem(question: q, source: .extra)])
      try put("quiz", extra.id, extra)
      quiz.reinforcement[attempt] = extra.id
    }
  }
  func validateQuizzes() throws {
    for quiz in try list("quiz", Quiz.self) {
      let qs = quiz.items.map { $0.question }
      try check(
        (1...10).contains(qs.count) && Set(qs.map { $0.conceptID }).count == qs.count
          && Set(qs.map { $0.id }).count == qs.count)
      for q in qs {
        guard let c = try get("concept", q.conceptID, Concept.self),
          c.evidence.contains(q.evidenceID), q.version > 0,
          try get("training", c.id + "|" + q.skill.rawValue, TrainingLink.self)?.cardID != nil
        else { throw Invalid("小测引用损坏") }
      }
      let all = quiz.answers + [quiz.locked].compactMap { $0 }
      try check(
        all.count <= qs.count && Set(all.map { $0.id }).count == all.count
          && (quiz.submitted == nil || quiz.answers.count == qs.count))
      for (i, r) in all.enumerated() {
        try check(
          r.quizID == quiz.id && r.reviewEvent == nil && r.question == qs[i] && r.seconds >= 0)
        if i == quiz.answers.count {
          try check(r.correct == nil && !r.skipped && r.scorer == "locked")
        } else {
          try check(
            r.skipped == (r.correct == nil)
              && r.scorer == (r.skipped ? "skip" : (r.question.automatic ? "text" : "self")))
        }
      }
      for (key, id) in quiz.reinforcement {
        guard let r = quiz.wrong.first(where: { $0.id == key }),
          let extra = try get("quiz", id, Quiz.self), extra.id != quiz.id,
          extra.items.first?.question == r.question
        else { throw Invalid("强化引用损坏") }
      }
    }
  }
}
