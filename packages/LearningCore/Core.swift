import FSRS
import Foundation

enum Contract { static let version = 1 }
struct Invalid: LocalizedError {
  let errorDescription: String?
  init(_ message: String = "文件损坏或版本不兼容") { errorDescription = message }
}
func check(_ ok: Bool, _ reason: String = "文件损坏或版本不兼容") throws { if !ok { throw Invalid(reason) } }
struct Line: Codable, Identifiable {
  var id, text: String
  var startMs, endMs: Int?
  var zh, speaker, location, raw: String?
}
struct Point: Codable, Identifiable {
  var id, type, value, meaningZh: String
  var evidence: [String]
}
struct Exercise: Codable {
  var question, answer, mistake, transfer, retell: String
  var choices, evidence: [String]
}
struct Lesson: Codable, Identifiable {
  var lessonId, title: String
  var book: Int
  var lessonNumbers: [Int]
  var audio: String?
  var sentences: [Line]
  var points: [Point]
  var source, prompt: String?
  var occurrences: [Occurrence]?
  var exercises: [Exercise]?
  var id: String { lessonId }
}
struct Progress: Codable {
  var lesson = "", line = "", minutes = 45, limit = 10
  var started = false
  var mode: String?
  var retention: Int?
  var passMark: Int?
}
struct Attempt: Codable, Identifiable {
  var id = UUID().uuidString
  var date: Date
  var lesson, line, skill, answer, expected: String
  var good, help: Bool
  var cause = "", seconds = 0, unseen = false
  var recording: String?
}
struct Flash: Codable, Identifiable {
  var id: String
  var lesson, line: String?
  var skill, front, back: String
  var created: Date
  var state: Card
  var paused = false
}
protocol Scheduler { func next(_ state: Card, _ grade: Rating, _ now: Date) throws -> Card }
struct Schedule: Scheduler {
  func next(_ state: Card, _ grade: Rating, _ now: Date) throws -> Card {
    try FSRS(parameters: .init(w: FSRSDefaults.defaultWv6)).next(
      card: state, now: now, grade: grade
    ).card
  }
}
func words(_ x: String) -> [String] {
  x.lowercased().replacingOccurrences(of: "’", with: "'").split {
    !$0.isLetter && !$0.isNumber && $0 != "'"
  }.map(String.init)
}
struct Occurrence: Codable, Hashable {
  var form, lemma, pos, sense, sentence: String
  var start, end, total, bookCount: Int
}
struct Review: Codable {
  var event, card: String
  var grade: Rating
  var date, due: Date
  var algorithm = "FSRS-6.0.0"
}
func diff(_ answer: String, _ expected: String) -> String {
  let a = words(answer)
  let b = words(expected)
  let edits = b.difference(from: a)
  return edits.map { change in
    switch change {
    case .remove(let i, let x, _): return "−\(x) (\(i+1))"
    case .insert(let i, let x, _): return "+\(x) (\(i+1))"
    }
  }.joined(separator: "  ")
}
extension Array where Element == Attempt {
  var firstTries: [Attempt] {
    var seen = Set<String>()
    return sorted { $0.date < $1.date }.filter { a in
      seen.insert([a.lesson, a.line, a.skill].joined(separator: "|")).inserted
    }
  }
  var score: String {
    isEmpty ? "待测" : "\(filter{$0.good && !$0.help}.count)/\(count) · 辅助 \(filter{$0.help}.count)"
  }
  func week(_ offset: Int, now: Date, calendar: Calendar = .current) -> [Attempt] {
    let today = calendar.startOfDay(for: now)
    return filter { a in
      let days =
        calendar.dateComponents([.day], from: calendar.startOfDay(for: a.date), to: today).day ?? -1
      return (offset * 7..<(offset + 1) * 7).contains(days)
    }
  }
}
func weekly(_ date: Date, calendar: Calendar = .current) -> Lesson {
  let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
  let n = Int(start.timeIntervalSince1970 / 604800)
  let who = [
    "A nurse", "A visitor", "My cousin", "A teacher", "An artist", "Our driver", "A baker",
  ][n % 7]
  let item = ["a coat", "a ticket", "a letter", "a map", "a diary", "a scarf"][(n / 7) % 6]
  let whereAt = [
    "at the station", "near the pool", "in the park", "outside a cafe", "by the cinema",
  ][(n / 42) % 5]
  let sentence = "\(who) found \(item) \(whereAt). The owner came back after a few minutes."
  return Lesson(
    lessonId: "weekly.\(n)", title: "本周陌生材料", book: 0, lessonNumbers: [1],
    sentences: [Line(id: "s1", text: sentence)], points: [], source: "原创 · 设备朗读",
    prompt: "What was found, and where?")
}
struct Activity {
  let title, skill, icon: String
  let minutes: Int
}
func dayPlan(_ minutes: Int) -> [Activity] {
  let weights = minutes < 45 ? [5, 5, 0, 5] : [20, 15, 40, 15]
  let tasks = [
    ("通勤 · 听音复习", "复习", "headphones"), ("午休 · 盲听大意", "盲听", "ear"), ("晚间 · 精听与写作", "写作", "pencil"),
    ("睡前 · 脱稿复述", "复述", "mic"),
  ]
  var total = 0
  return tasks.indices.compactMap { i in
    let n = i == 3 ? minutes - total : minutes * weights[i] / weights.reduce(0, +)
    total += n
    return n > 0
      ? Activity(title: tasks[i].0, skill: tasks[i].1, icon: tasks[i].2, minutes: n) : nil
  }
}
extension Array where Element == Attempt {
  func passes(_ target: Int) -> Bool {
    ["盲听", "核心词", "复述", "情境"].allSatisfy { k in
      let a = filter { $0.skill == k }
      let n = a.filter { $0.good && !$0.help }.count
      return n > 0 && (["复述", "情境"].contains(k) || n * 100 >= target * a.count)
    }
  }
}
