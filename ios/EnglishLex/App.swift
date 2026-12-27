import FSRS
import SwiftUI

@main struct EnglishLexApp: App {
  @StateObject var model = Model()
  var body: some Scene {
    WindowGroup {
      Root(m: model).tint(
        Color(
          uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
              ? .systemMint : UIColor(red: 0.02, green: 0.41, blue: 0.37, alpha: 1)
          })
      ).environment(\.locale, Locale(identifier: "zh_CN"))
        #if DEBUG && !targetEnvironment(simulator)
          .disabled(model.busy)
          .overlay {
            if model.busy {
              ProgressView("正在处理四册教材，请保持应用打开").padding().background(
                .regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
          }
          .task { await model.deviceImport() }
        #endif
    }
  }
}
@MainActor final class Model: ObservableObject {
  var db: Store!
  @Published var busy = false
  @Published var lessons = [Lesson]()
  @Published var cards = [Flash]()
  @Published var attempts = [Attempt]()
  @Published var prefs = Progress()
  @Published var pending = 0
  @Published var observationChange = 0
  @Published var tab = 0
  @Published var error = ""
  @Published var answer = ""
  @Published var result = ""
  @Published var help = false
  @Published var skill = "听写"
  let player = Player()
  var lesson: Lesson? { lessons.first { $0.id == prefs.lesson } ?? lessons.first }
  var line: Line? { lesson?.sentences.first { $0.id == prefs.line } ?? lesson?.sentences.first }
  var due: [Flash] {
    cards.filter { !$0.paused && $0.state.due <= Date() }.sorted { $0.state.due < $1.state.due }
  }
  var began = Date()
  init() {
    run {
      let folder = try FileManager.default.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
      db = try Store(
        folder.appendingPathComponent(
          ProcessInfo.processInfo.environment["LEX_TEST"].flatMap {
            UUID(uuidString: $0)?.uuidString
          } ?? "study.sqlite"
        ).path)
      if (try db.get("imports", "demo", Manifest.self)?.revision ?? 0) < 2 {
        guard let url = Bundle.main.url(forResource: "demo", withExtension: "zip") else {
          throw Invalid("请先运行 build-demo.sh")
        }
        try db.apply(Pack(url))
      }
      #if DEBUG && targetEnvironment(simulator)
        // Explicit simulator-only import. The app owns all writes to study.sqlite.
        if ProcessInfo.processInfo.arguments.contains("--import-nce"),
          ProcessInfo.processInfo.environment["LEX_TEST"] == nil
        {
          let inbox = folder.appendingPathComponent("NCE-Inbox")
          let receipt = inbox.appendingPathComponent("result.txt")
          do {
            var counts = [String]()
            for book in 1...4 {
              try autoreleasepool {
                let key = String(format: "nce.b%02d", book)
                let url = inbox.appendingPathComponent(key + ".zip")
                if !FileManager.default.fileExists(atPath: url.path) { return }
                let pack = try Pack(url)
                try check(pack.meta.packId == key && pack.lessons.allSatisfy { $0.book == book })
                try db.apply(pack)
                counts.append("\(key) \(pack.lessons.count) \(pack.media.count)")
              }
            }
            try check(!counts.isEmpty)
            try counts.joined(separator: "\n").write(to: receipt, atomically: true, encoding: .utf8)
          } catch {
            try? ("FAIL " + error.localizedDescription).write(
              to: receipt, atomically: true, encoding: .utf8)
            throw error
          }
        }
      #endif
      try db.seedLegacy()
      try reload()
      if prefs.lesson.isEmpty, let l = lesson, let s = line { select(l, s) }
      if ProcessInfo.processInfo.environment["LEX_TEST"] == nil { try purge() }
      skill = prefs.mode ?? "听写"
      player.step = { [weak self] d in
        self?.move(d)
        self?.play()
      }
    }
  }
  func run(_ body: () throws -> Void) {
    do { try body() } catch { self.error = error.localizedDescription }
  }
  func reload() throws {
    try db.transaction { try db.releasePending() }
    lessons = try db.list("lessons", Lesson.self).sorted { $0.id < $1.id }
    lessons.append(weekly(Date()))
    cards = try db.list("cards", Flash.self)
    attempts = try db.list("attempts", Attempt.self)
    pending = try db.list("pending", Flash.self).count
    prefs = db.progress
  }
  func save() { run { try db.put("settings", "current", prefs) } }
  func reset() {
    began = Date()
    answer = ""
    result = ""
    help = false
  }
  func select(_ l: Lesson, _ s: Line) {
    player.stop()
    player.clip = nil
    reset()
    prefs.lesson = l.id
    prefs.line = s.id
    save()
  }
  func move(_ delta: Int) {
    guard let l = lesson, let i = l.sentences.firstIndex(where: { $0.id == line?.id }),
      l.sentences.indices.contains(i + delta)
    else { return }
    select(l, l.sentences[i + delta])
  }
  func play(_ whole: Bool = false) {
    guard let l = lesson, let s = line else { return }
    run {
      let data = try db.audio(l)
      let all = Line(id: "all", text: l.sentences.map { $0.text }.joined(separator: " "))
      try player.play(
        !whole && s.startMs == nil ? nil : data, whole ? all : s, times: skill == "盲听" ? 2 : 1)
    }
  }
  func recordingFolder() throws -> URL {
    let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Voice")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }
  var reference: String {
    guard let l = lesson, let s = line else { return "" }
    if skill == "核心词" {
      return l.points.first { $0.type == "word" }?.value ?? words(s.text).first ?? s.text
    }
    return ["盲听", "复述", "周测", "情境", "写作"].contains(skill)
      ? l.sentences.map { $0.text }.joined(separator: " ") : s.text
  }
  func submit(_ assessment: Bool?, _ cause: String) {
    guard let l = lesson, let s = line else { return }
    run {
      let ok = assessment ?? (words(answer) == words(reference))
      if prefs.lesson.isEmpty {
        prefs.lesson = l.id
        prefs.line = s.id
        save()
      }
      let a = Attempt(
        date: Date(), lesson: l.id, line: s.id, skill: skill, answer: answer, expected: reference,
        good: ok, help: help, cause: cause, seconds: max(0, Int(Date().timeIntervalSince(began))),
        unseen: l.book == 0, recording: prefs.retention == 0 ? nil : player.clip?.lastPathComponent)
      try db.record(a)
      result = (ok && !help ? "正确" : "已加入复习") + " · " + reference
      if assessment == nil { result += "\n" + diff(answer, reference) }
      try reload()
    }
  }
}
struct Root: View {
  @ObservedObject var m: Model
  @Environment(\.scenePhase) var phase
  var body: some View {
    Group {
      if m.db == nil || m.lessons.isEmpty {
        ContentUnavailableView(
          "课程未载入", systemImage: "exclamationmark.triangle", description: Text(m.error))
      } else {
        TabView(selection: $m.tab) {
          NavigationStack { Today(m: m) }.tabItem { Label("今日", systemImage: "sun.max") }.tag(0)
          NavigationStack { Library(m: m) }.tabItem { Label("教材", systemImage: "books.vertical") }
            .tag(1)
          NavigationStack { Reviews(m: m) }.tabItem { Label("复习", systemImage: "rectangle.stack") }
            .tag(2)
          NavigationStack { Practice(m: m) }.tabItem { Label("训练", systemImage: "waveform") }.tag(3)
          NavigationStack { Profile(m: m) }.tabItem { Label("我的", systemImage: "person") }.tag(4)
        }
      }
    }.onChange(of: phase) { if phase == .active && m.db != nil { m.run { try m.reload() } } }
      .onChange(of: m.skill) {
        m.reset()
        m.prefs.mode = m.skill
        m.save()
      }.alert(
        "EnglishLex",
        isPresented: Binding(get: { !m.error.isEmpty }, set: { if !$0 { m.error = "" } })
      ) {
        Button("好") {}
      } message: {
        Text(m.error)
      }
  }
}
struct Today: View {
  @ObservedObject var m: Model
  var body: some View {
    List {
      if let l = m.lesson {
        Section {
          VStack(alignment: .leading, spacing: 12) {
            HStack {
              Label(
                l.book == 0 ? "每周挑战" : "第 \(l.book) 册    /    LESSON \(l.lessonNumbers.first ?? 1)",
                systemImage: "headphones")
              Spacer()
              Image(systemName: "waveform").font(.title2)
            }.font(.subheadline.weight(.medium)).foregroundStyle(.mint)
            Text(l.title).font(.system(.largeTitle, design: .serif, weight: .semibold))
            Text(
              "\(l.source ?? "")  ·  第 \((l.sentences.firstIndex{$0.id==m.line?.id} ?? 0)+1) / \(l.sentences.count) 句"
            ).font(.footnote)
            HStack(spacing: 22) {
              resume
              blind
            }
          }.foregroundStyle(.white).padding(.vertical, 8)
            .listRowBackground(
              LinearGradient(
                colors: [
                  Color(red: 0.04, green: 0.19, blue: 0.22),
                  Color(red: 0.04, green: 0.37, blue: 0.34),
                ], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        Section("今日计划") {
          Picker("学习预算", selection: $m.prefs.minutes) {
            ForEach([15, 45, 90], id: \.self) { Text("\($0) 分").tag($0) }
            if ![15, 45, 90].contains(m.prefs.minutes) { Text("自定").tag(m.prefs.minutes) }
          }.pickerStyle(.segmented)
          HStack {
            Label("到期 \(m.due.count) 张 · 待发 \(m.pending) 张", systemImage: "rectangle.stack")
            Spacer()
            Button("先复习") { m.tab = 2 }.buttonStyle(.borderless)
          }
          let plan = dayPlan(m.prefs.minutes)
          ForEach(plan.indices, id: \.self) { i in
            let item = plan[i]
            Button {
              if item.skill == "复习" {
                m.tab = 2
              } else {
                m.skill = item.skill
                m.tab = 3
              }
            } label: {
              HStack {
                Image(systemName: item.icon).frame(width: 24)
                Text(item.title).foregroundStyle(Color.primary)
                Spacer()
                Text("\(item.minutes) 分").font(.subheadline.monospacedDigit()).foregroundStyle(
                  Color.secondary)
              }
            }
          }
          DisclosureGroup("调整计划") {
            Stepper("自定义 · \(m.prefs.minutes) 分钟", value: $m.prefs.minutes, in: 1...240)
            Stepper("新卡上限 · \(m.prefs.limit)", value: $m.prefs.limit, in: 0...100)
            Stepper(
              "过课目标 · \(m.prefs.passMark ?? 80)%",
              value: Binding(
                get: { m.prefs.passMark ?? 80 },
                set: {
                  m.prefs.passMark = $0
                  m.save()
                }), in: 50...100, step: 5)
          }
        }
        Section("能力记录") {
          if !m.prefs.started {
            Button("起点测试 · 听辨 3 题，再复述和短写") {
              if let demo = m.lessons.first(where: { $0.id == "demo.b02.l001" }) {
                m.select(demo, demo.sentences[0])
                m.skill = "听辨"
                m.tab = 3
              }
            }
            Button("跳过") {
              m.prefs.started = true
              m.save()
            }
          }
          Button("本周陌生材料") {
            if let w = m.lessons.last {
              m.select(w, w.sentences[0])
              m.skill = "周测"
              m.tab = 3
            }
          }
        }
        Section("今日总结") {
          let today = m.attempts.filter { Calendar.current.isDateInToday($0.date) }
          Text("作答 \(today.count) 次 · 首答 " + today.firstTries.score)
          let first = m.attempts.filter { $0.lesson == l.id }.firstTries
          let target = m.prefs.passMark ?? 80
          ForEach(["盲听", "核心词", "复述", "情境"], id: \.self) { skill in
            let data = first.filter { $0.skill == skill }
            Text(
              skill + " · " + data.score
                + (["盲听", "核心词"].contains(skill) ? " · 目标 \(target)%" : ""))
          }
          Text(first.passes(target) ? "建议进入下一课" : "建议继续练习，也可提前选课").font(.headline)
        }
      }
    }.navigationTitle("今日").onChange(of: m.prefs.minutes) { m.save() }.onChange(of: m.prefs.limit) {
      m.save()
    }
  }
  var resume: some View {
    Button("继续学习") { m.tab = 3 }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(
      Color(red: 0.03, green: 0.25, blue: 0.22))
  }
  var blind: some View {
    Button("盲听两遍") {
      m.skill = "盲听"
      m.tab = 3
      m.play(true)
    }.buttonStyle(.borderless).foregroundStyle(.white)
  }
}
struct Practice: View {
  @ObservedObject var m: Model
  @State private var cause = "陌生词"
  @State private var assessed = false
  var body: some View {
    List {
      if let l = m.lesson, let s = m.line {
        Section(l.title) {
          Picker("练习方式", selection: $m.skill) {
            ForEach(["盲听", "听辨", "听写", "核心词", "跟读", "背诵", "复述", "写作", "情境", "周测"], id: \.self) {
              Text($0).tag($0)
            }
          }.onChange(of: m.skill) { assessed = false }
          if m.skill == "情境" || m.skill == "写作" {
            Text(l.prompt ?? "Tell a colleague about a similar experience.")
          }
          if m.skill == "周测" { Text("听后用英语概括人物、事件与地点。") }
          if m.skill == "盲听" { Text("先听两遍，用自己的话概括大意。") }
          if m.skill == "核心词" {
            Text(l.points.first { $0.type == "word" }?.meaningZh ?? "写出本句第一个词")
          }
          HStack {
            Button("上一句") { m.move(-1) }
            Spacer()
            Button("播放") { m.play(["盲听", "复述", "周测"].contains(m.skill)) }
            Spacer()
            Button("下一句") { m.move(1) }
          }.buttonStyle(.borderless)
          if s.startMs == nil && l.audio != nil { Text("缺少对齐，单句使用设备朗读").font(.caption) }
          if m.skill == "听写" || m.skill == "核心词" {
            TextField("写下听到的内容", text: $m.answer).autocorrectionDisabled()
              .textInputAutocapitalization(.never)
            Button("提交" + m.skill) { m.submit(nil, cause) }.disabled(
              m.answer.isEmpty || !m.result.isEmpty)
          } else {
            TextField("先独立作答，口述后可填写自评摘要", text: $m.answer, axis: .vertical).lineLimit(2...8)
              .disabled(assessed || !m.result.isEmpty)
            if m.result.isEmpty {
              if assessed {
                Text(m.reference)
                Button("独立完成") {
                  m.submit(true, cause)
                  assessed = false
                }
                Button("需要重练") {
                  m.submit(false, cause)
                  assessed = false
                }
              } else {
                Button("锁定作答并自评") {
                  assessed = true
                  m.run {
                    try m.db.put(
                      "drafts", l.id + "|" + s.id + "|" + m.skill + "|" + UUID().uuidString,
                      m.answer)
                  }
                }.disabled(m.answer.isEmpty)
              }
            }
          }
          if !m.result.isEmpty {
            Text(m.result).textSelection(.enabled)
            if m.skill == "情境" { Text("What would you do differently next time?") }
            Button("再练一次") { m.reset() }
            if !m.prefs.started && ["听辨", "复述", "写作"].contains(m.skill) {
              Button("继续起点测试") {
                if m.skill == "听辨", s.id != l.sentences.last?.id {
                  m.move(1)
                } else if m.skill == "听辨" {
                  m.skill = "复述"
                } else if m.skill == "复述" {
                  m.skill = "写作"
                } else {
                  m.prefs.started = true
                  m.save()
                  m.tab = 0
                }
              }
            }
          }
        }
        MediaPanel(m: m, p: m.player)
        Section("辅助与错因") {
          Picker("薄弱原因", selection: $cause) {
            ForEach(["陌生词", "熟词听不出", "连读", "跟不上语速", "语法", "无法主动表达"], id: \.self) {
              Text($0).tag($0)
            }
          }
          if m.help {
            Text(m.reference)
          } else if m.result.isEmpty {
            Button("查看提示 · 记为辅助") { m.help = true }
          }
        }
        Section("保留的首稿与重试") {
          ForEach(m.attempts.filter { $0.lesson == l.id && $0.line == s.id && $0.skill == m.skill })
          { a in
            Text(a.answer + " · " + (a.help ? "辅助" : a.good ? "完成" : "重练")).textSelection(.enabled)
          }
        }
      }
    }.navigationTitle("训练").scrollDismissesKeyboard(.interactively)
      .onChange(of: m.prefs.line) { assessed = false }
  }
}
struct MediaPanel: View {
  @ObservedObject var m: Model
  @ObservedObject var p: Player
  var body: some View {
    Section("精听与跟读") {
      HStack {
        Button("整课") { m.play(true) }
        Spacer()
        Button(p.paused ? "继续" : "暂停") { if p.paused { p.resume() } else { p.pause() } }
        Button("停止") { p.stop() }
      }.buttonStyle(.borderless)
      Picker("倍速", selection: $p.rate) {
        ForEach([Float(0.75), 1, 1.25], id: \.self) { r in Text(String(format: "%g×", r)).tag(r) }
      }.pickerStyle(.segmented).onChange(of: p.rate) { p.audio?.rate = p.rate }
      Toggle("循环当前音频", isOn: $p.loop)
      RecordingControls(m: m, p: p)
    }
  }
}
struct RecordingControls: View {
  @ObservedObject var m: Model
  @ObservedObject var p: Player
  var body: some View {
    Group {
      Button(p.recording ? "结束录音" : "录制跟读") {
        if p.recording {
          p.finish()
        } else {
          Task {
            do {
              let folder = try m.recordingFolder()
              let url = (m.prefs.retention == 0 ? FileManager.default.temporaryDirectory : folder)
                .appendingPathComponent(UUID().uuidString + ".m4a")
              #if DEBUG && targetEnvironment(simulator)
                if ProcessInfo.processInfo.environment["LEX_TEST"] != nil
                  && ProcessInfo.processInfo.environment["LEX_DENY_MIC"] == "1"
                {
                  throw Invalid("未授权麦克风，可继续听写和自评")
                }
              #endif
              try await p.begin(url)
            } catch { m.error = error.localizedDescription }
          }
        }
      }
      if let url = p.clip, !p.recording {
        Button("回放上次录音") {
          m.run { try p.play(Data(contentsOf: url), Line(id: "voice", text: "")) }
        }
        if m.prefs.retention != 0 {
          Button("长期保留") {
            m.run {
              try m.db.put("kept", url.lastPathComponent, true)
              m.error = "已收藏录音"
            }
          }
        }
      }
    }
  }
}
#if DEBUG && !targetEnvironment(simulator)
  extension Model {
    // Triggered only by an explicit local developer launch. Never auto-import at normal startup.
    func deviceImport() async {
      let args = ProcessInfo.processInfo.arguments
      let importing = args.contains("--import-nce")
      guard importing || args.contains("--verify-nce"),
        ProcessInfo.processInfo.environment["LEX_TEST"] == nil
      else { return }
      let root = URL.applicationSupportDirectory
      let inbox = URL.cachesDirectory.appendingPathComponent("NCE-Inbox")
      let receipt = root.appendingPathComponent(importing ? "nce-import.txt" : "nce-check.txt")
      busy = true
      let oldIdle = UIApplication.shared.isIdleTimerDisabled
      UIApplication.shared.isIdleTimerDisabled = true
      defer {
        busy = false
        UIApplication.shared.isIdleTimerDisabled = oldIdle
      }
      do {
        let result = try await Task.detached(priority: .userInitiated) {
          let db = try Store(root.appendingPathComponent("study.sqlite").path)
          var log = [String]()
          for b in 1...4 {
            try autoreleasepool {
              let key = String(format: "nce.b%02d", b)
              let url = inbox.appendingPathComponent(key + ".zip")
              if importing {
                let pack = try Pack(url)
                try check(
                  pack.meta.packId == key && pack.lessons.allSatisfy { $0.book == b }, "分册不符")
                try db.apply(pack)
              }
              guard let manifest = try db.get("imports", key, Manifest.self) else {
                throw Invalid("未找到 " + key)
              }
              var numbers = [Int]()
              var segments = 0
              for id in manifest.mapping.keys {
                try autoreleasepool {
                  guard let l = try db.get("lessons", id, Lesson.self), let audio = try db.audio(l),
                    let path = l.audio
                  else { throw Invalid("缺少音轨 " + id) }
                  try check(l.book == b && path == "media/" + audio.sha + ".mp3", "音频校验失败 " + id)
                  try check(
                    l.sentences.allSatisfy {
                      $0.startMs != nil && $0.endMs != nil && $0.zh?.isEmpty == false
                    }, "字幕校验失败 " + id)
                  numbers += l.lessonNumbers
                  segments += l.sentences.count
                }
              }
              try check(numbers.sorted() == Array(1...[144, 96, 60, 48][b - 1]), "课号缺失")
              log.append(
                "\(key) r\(manifest.revision) numbers=\(numbers.count) media=\(manifest.mapping.count) segments=\(segments)"
              )
            }
          }
          return log.joined(separator: "\n")
        }.value
        try reload()
        if importing {
          for b in 1...4 {
            try? FileManager.default.removeItem(
              at: inbox.appendingPathComponent(String(format: "nce.b%02d.zip", b)))
          }
        }
        try result.write(to: receipt, atomically: true, encoding: .utf8)
        tab = 1
      } catch {
        self.error = error.localizedDescription
        try? ("FAIL " + error.localizedDescription).write(
          to: receipt, atomically: true, encoding: .utf8)
      }
    }
  }
#endif
