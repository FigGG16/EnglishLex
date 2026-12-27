import SwiftUI

struct QuizHub: View {
  @ObservedObject var m: Model
  @State private var lesson = ""
  @State private var history = [Quiz]()
  @State private var active: Quiz?
  @State private var empty = false
  func refresh() {
    m.run { history = try m.db.list("quiz", Quiz.self).sorted { $0.created > $1.created } }
  }
  var body: some View {
    List {
      if let quiz = active {
        Button("返回小测列表") {
          active = nil
          refresh()
        }
        if quiz.submitted != nil {
          QuizResult(m: m, quiz: quiz) { active = $0 }
        } else if let q = quiz.current {
          Section(
            "第 \(quiz.answers.count+1) / \(quiz.items.count) 题 · " + q.skill.label + " · "
              + q.format.label
          ) {
            if let r = quiz.locked {
              AnswerBack(m: m, response: r)
              if q.automatic {
                Text("忽略大小写、空白及外围标点，保留词形和否定。")
                Button("记录比对结果") { m.run { active = try m.db.scoreAnswer(quiz.id, r.id) } }
              } else {
                Button("自评答对") {
                  m.run { active = try m.db.scoreAnswer(quiz.id, r.id, selfScore: true) }
                }
                Button("需要再练") {
                  m.run { active = try m.db.scoreAnswer(quiz.id, r.id, selfScore: false) }
                }
              }
            } else {
              QuestionFace(m: m, q: q, quizID: quiz.id) { r in
                m.run { active = try m.db.lockAnswer(quiz.id, r) }
              }.id(quiz.id + q.id)
            }
          }
        } else {
          Button("提交小测") { m.run { active = try m.db.submitQuiz(quiz.id) } }
        }
      } else {
        Section("离线小测 · 最多 10 题") {
          Picker("优先课程", selection: $lesson) {
            Text("自由对话").tag("")
            ForEach(m.lessons.filter { $0.book > 0 }) { l in Text(l.title).tag(l.id) }
          }
          Button("开始小测") {
            m.run {
              active = try m.db.startQuiz(lesson: lesson.isEmpty ? nil : lesson)
              empty = active == nil
            }
          }
          Text("仅使用已确认且具备材料的练习，不改变复习时间。").font(.caption)
          if empty { NavigationLink("题库为空，去确认练习材料") { Inbox(m: m) } }
        }
        Section("续答与历史") {
          ForEach(history) { quiz in
            Button {
              active = quiz
            } label: {
              VStack(alignment: .leading) {
                Text(
                  (quiz.submitted == nil ? "继续小测" : "查看结果")
                    + " · \(quiz.answers.count)/\(quiz.items.count)")
                Text(quiz.created.formatted()).font(.caption)
              }
            }.accessibilityIdentifier("quizHistory")
          }
        }
      }
    }.navigationTitle("课后小测").onAppear {
      if history.isEmpty { lesson = m.prefs.lesson }
      refresh()
    }
  }
}
struct QuizResult: View {
  @ObservedObject var m: Model
  let quiz: Quiz
  let open: (Quiz) -> Void
  var body: some View {
    Section("小测结果") {
      Text(quiz.answers.performance)
      ForEach(Skill.allCases, id: \.self) { s in
        let subset = quiz.answers.filter { $0.question.skill == s }
        if !subset.isEmpty {
          Text(s.label + " · " + subset.performance)
          let manual = subset.filter { $0.scorer == "self" }
          if !manual.isEmpty { Text("其中自评 · " + manual.performance).font(.caption) }
        }
      }
    }
    ForEach(quiz.answers) { r in
      Section(
        r.question.skill.label + " · " + (r.skipped ? "已跳过" : (r.correct == true ? "答对" : "建议强化"))
      ) {
        Text(r.question.prompt)
        AnswerBack(m: m, response: r)
        if r.correct == false {
          if let id = quiz.reinforcement[r.id] {
            Button("已关联原卡 · 打开额外练习") {
              m.run { if let extra = try m.db.get("quiz", id, Quiz.self) { open(extra) } }
            }
          } else {
            Button("确认强化 · 保留原排期") { m.run { open(try m.db.reinforce(quiz.id, r.id)) } }
          }
        }
      }
    }
  }
}
