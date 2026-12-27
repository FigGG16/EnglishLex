import SwiftUI

struct LearningSummary: View {
  @ObservedObject var m: Model
  let links: [TrainingLink]
  var body: some View {
    Section("开始复习 · 到期 \(m.due.count)") {
      Text("已发 \(m.cards.count) · 待发 \(m.pending) · 待补材料 \(links.filter{$0.cardID==nil}.count)")
        .font(.caption)
      DisclosureGroup("按能力查看正式复习") {
        let answers = (try? m.db.list("reviewAnswer", ResponseRecord.self)) ?? []
        ForEach(Skill.allCases, id: \.self) { skill in
          let ids = Set(links.filter { $0.skill == skill }.compactMap { $0.cardID })
          let sample = answers.filter { $0.question.skill == skill }
          let due = m.cards.filter { ids.contains($0.id) && !$0.paused }.map { $0.state.due }.min()
          if !ids.isEmpty {
            VStack(alignment: .leading) {
              Text(skill.label + " · " + sample.performance)
              if let last = sample.max(by: { $0.date < $1.date }) {
                Text(last.correct == true ? "最近答对" : "最近需重练")
              }
              if let due { Text("下次 " + due.formatted()) }
            }.font(.caption)
          }
        }
      }
    }
  }
}

struct QuestionFace: View {
  @ObservedObject var m: Model
  let q: Question
  var quizID: String?
  var reviewEvent: String?
  let lock: (ResponseRecord) -> Void
  @State private var guess = ""
  @State private var hint = false
  @State private var began = Date()
  @State private var played = false
  func finish(_ skip: Bool) {
    lock(
      ResponseRecord(
        question: q, answer: guess, hint: hint, skipped: skip, correct: nil, scorer: "locked",
        seconds: max(0, Int(Date().timeIntervalSince(began))), date: Date(),
        reviewEvent: reviewEvent, quizID: quizID))
  }
  var body: some View {
    Text(q.prompt).font(.headline)
    if q.format == .dictation {
      Button("播放教材原音") {
        m.run {
          guard let l = try m.db.aligned(q),
            let line = l.sentences.first(where: { $0.id == q.line }), let data = try m.db.audio(l)
          else { throw Invalid("缺少对齐原音，请跳过并补充教材") }
          try m.player.play(data, line)
          played = true
        }
      }
    }
    if q.format == .oral || q.skill == .pronunciation {
      if q.skill == .pronunciation || q.topic == .pronunciation {
        Button("系统朗读示范") { m.run { try m.player.play(nil, Line(id: q.id, text: q.answer)) } }
      }
      RecordingControls(m: m, p: m.player)
      Text("录音可选。无法录音时可以口述自评或跳过。").font(.caption)
    }
    TextField("输入作答", text: $guess, axis: .vertical).accessibilityIdentifier("answerInput")
    if hint {
      Text("提示 · " + String(q.answer.prefix(1)) + "…")
    } else {
      Button("需要提示") { hint = true }
    }
    Button("锁定作答并看答案") { finish(false) }.disabled(
      normalized(guess).isEmpty || (q.format == .dictation && !played))
    if !q.automatic {
      Button("已口述，查看参考") {
        guess = "（已口述）"
        finish(false)
      }
    }
    Button("跳过，不计错") { finish(true) }
      .onDisappear { if m.player.recording { m.player.finish() } }
  }
}
struct AnswerBack: View {
  @ObservedObject var m: Model
  let response: ResponseRecord
  var body: some View {
    let q = response.question
    Text("我的回答 · " + response.answer)
    Text(q.answer).font(.headline)
    if !q.variants.isEmpty { Text("也可用 " + q.variants.joined(separator: " / ")) }
    if q.automatic { Text(diff(response.answer, q.answer)) }
    if q.matches(response.answer) { Text("符合参考表达").foregroundStyle(.green) }
    Text(q.explanation)
    if let o = try? m.db.get("observation", q.evidenceID, Observation.self) {
      DisclosureGroup("查看原始证据") { Evidence(row: o) }
    }
  }
}
struct ReviewQuestion: View {
  @ObservedObject var m: Model
  let card: Flash
  let q: Question
  let skip: () -> Void
  @State private var event = UUID().uuidString
  @State private var answer: ResponseRecord?
  var body: some View {
    Section(q.skill.label + " · " + q.format.label) {
      if let answer {
        AnswerBack(m: m, response: answer)
        ForEach(1...4, id: \.self) { n in
          Button(["重来 · Again", "困难 · Hard", "记得 · Good", "轻松 · Easy"][n - 1]) {
            m.run {
              var r = answer
              r.correct = n > 1
              r.scorer = "self"
              try m.db.grade(card.id, .init(rawValue: n)!, event: event, response: r)
              try m.reload()
            }
          }
        }
      } else {
        QuestionFace(m: m, q: q, reviewEvent: event) { r in
          if r.skipped { skip() } else { answer = r }
        }
      }
    }
  }
}
