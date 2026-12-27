import Security
import SwiftUI
import UniformTypeIdentifiers

struct Library: View {
  @ObservedObject var m: Model
  @State private var query = ""
  @State private var book = 0
  @State private var choosing = false
  @State private var pack: Pack?
  @State private var changes = ""
  var body: some View {
    List {
      SuggestionImport(m: m)
      Picker("分册", selection: $book) {
        Text("全部").tag(0)
        ForEach(Set(m.lessons.map { $0.book }.filter { $0 > 0 }).sorted(), id: \.self) {
          Text("第 \($0) 册").tag($0)
        }
      }
      let hits = query.isEmpty ? Set<String>() : (try? m.db.search(query)) ?? []
      ForEach(
        m.lessons.filter {
          $0.book > 0 && ($0.book == book || book == 0)
            && (query.isEmpty || hits.contains($0.id)
              || ([$0.title, $0.id] + $0.sentences.map { $0.text + ($0.zh ?? "") }).joined()
                .localizedCaseInsensitiveContains(query))
        }
      ) { l in
        NavigationLink {
          Reader(m: m, l: l)
        } label: {
          VStack(alignment: .leading) {
            Text(l.title).font(.headline)
            Text(
              "第 \(l.book) 册 · \(l.lessonNumbers.map(String.init).joined(separator:" / ")) · \(l.source ?? "")"
            ).font(.caption).foregroundStyle(.secondary)
          }
        }
      }
      if let old = try? m.db?.list("history", Lesson.self), !old.isEmpty {
        DisclosureGroup("旧版课文") {
          ForEach(old.indices, id: \.self) { i in
            Text(old[i].title + "\n" + old[i].sentences.map { $0.text }.joined(separator: " "))
          }
        }
      }
    }.navigationTitle("教材").searchable(text: $query, prompt: "课号、原文或译文")
      .toolbar { Button("导入") { choosing = true } }
      .fileImporter(isPresented: $choosing, allowedContentTypes: [.zip]) { result in
        m.run {
          let url = try result.get()
          let granted = url.startAccessingSecurityScopedResource()
          defer { if granted { url.stopAccessingSecurityScopedResource() } }
          let p = try Pack(url)
          changes = p.lessons.map { l in
            let old = m.lessons.first { $0.id == l.id }
            let changed =
              old?.sentences.filter { s in
                !l.sentences.contains { $0.id == s.id && $0.text == s.text }
              }.map { $0.id } ?? []
            return l.title + " · "
              + (old == nil
                ? "新增" : changed.isEmpty ? "已有" : "请核对变更或取消导入 " + changed.joined(separator: ", "))
          }.joined(separator: "\n")
          pack = p
        }
      }
      .sheet(isPresented: Binding(get: { pack != nil }, set: { if !$0 { pack = nil } })) {
        if let p = pack {
          NavigationStack {
            List {
              Text("\(p.meta.packId) · 修订 \(p.meta.revision) · \(p.lessons.count) 课")
              Text(changes)
              Text("保留历史作答和旧版原文，变更句不会自动改写旧卡。")
              Button("确认导入") {
                pack = nil
                m.run {
                  try m.db.apply(p)
                  try m.reload()
                }
              }
              Button("取消") { pack = nil }
            }.navigationTitle("导入预览")
          }
        }
      }
  }
}
struct Reader: View {
  @ObservedObject var m: Model
  let l: Lesson
  @State private var hidden = true
  @State private var translation = false
  @State private var note = ""
  @State private var favorite = false
  @State private var tips: [LexSuggestions.Item] = []
  var body: some View {
    List {
      Button("从头盲听") {
        m.select(l, l.sentences[0])
        m.skill = "盲听"
        m.tab = 3
        m.play(true)
      }
      Toggle("遮挡原文", isOn: $hidden)
      Toggle("显示译文", isOn: $translation)
      ForEach(l.sentences) { s in
        Section(s.speaker ?? s.id) {
          Button("练习本句") {
            m.select(l, s)
            m.skill = "听写"
            m.tab = 3
          }
          if !hidden {
            Text(s.text).textSelection(.enabled)
            ScrollView(.horizontal) {
              HStack {
                ForEach(Array(words(s.text).enumerated()), id: \.offset) { _, w in
                  NavigationLink(w) { WordDetail(m: m, l: l, s: s, word: w) }.buttonStyle(.bordered)
                }
              }
            }
            let matches = tips.filter { $0.sentenceId == s.id }
            ForEach(matches.indices, id: \.self) { i in
              let tip = matches[i]
              Text("\(tip.word) · \(tip.label)  \(tip.meaningZh ?? "")")
              if let meaning = tip.meaningZh, tip.mark != "known" {
                Button("加入阅读复习 · " + tip.word) {
                  let key =
                    l.occurrences?.first {
                      $0.sentence == s.id && $0.form.lowercased() == tip.word.lowercased()
                    }?.sense ?? tip.word.lowercased()
                  m.add(l, s, tip.word, meaning, "阅读", key)
                }.buttonStyle(.borderless)
              }
            }
            if translation { Text(s.zh ?? "暂无译文").foregroundStyle(.secondary) }
            ForEach(l.points.filter { $0.evidence.contains(s.id) }) { p in
              Text(p.value + " · " + p.meaningZh)
              Button("加入复习") {
                m.add(l, s, p.value, p.meaningZh, p.type == "phrase" ? "填空" : "阅读", p.id)
              }
            }
          }
        }
      }
      ForEach(l.exercises ?? [], id: \.question) { ex in
        Section("迁移练习") {
          Text(ex.question)
          ForEach(ex.choices, id: \.self) { choice in
            Button(choice) {
              m.run {
                let ok = choice == ex.answer
                try m.db.record(
                  Attempt(
                    date: Date(), lesson: l.id, line: ex.evidence.first ?? "exercise",
                    skill: "迁移 · " + ex.question,
                    answer: choice, expected: ex.answer, good: ok, help: false, cause: "语法"))
                try m.reload()
                m.error =
                  (ok ? "正确" : "答案 " + ex.answer) + "\n" + ex.mistake + "\n" + ex.retell + "\n"
                  + ex.transfer
              }
            }
          }
        }
      }
      Section("个人记录") {
        Toggle("收藏本课", isOn: $favorite).onChange(of: favorite) { _, v in
          m.run { try m.db.put("favorites", l.id, v) }
        }
        TextField("笔记", text: $note, axis: .vertical)
        Button("保存笔记") { m.run { try m.db.put("notes", l.id, note) } }
      }
    }.navigationTitle(l.title).onAppear {
      let batch = try? m.db.get("mcpSuggestions", "current", LexSuggestions.self)
      tips = batch?.items.filter { $0.lessonId == l.id } ?? []
      note = (try? m.db.get("notes", l.id, String.self)) ?? ""
      favorite = (try? m.db.get("favorites", l.id, Bool.self)) ?? false
    }
  }
}
struct WordDetail: View {
  @ObservedObject var m: Model
  let l: Lesson, s: Line, word: String
  @State private var meaning = ""
  var occurrence: Occurrence? {
    l.occurrences?.first { $0.sentence == s.id && $0.form.lowercased() == word }
  }
  var body: some View {
    List {
      Text("\(occurrence?.lemma ?? word) · \(occurrence?.pos ?? "待标注")")
      Text(s.text)
      TextField("语境义或个人释义", text: $meaning)
      Section("加入复习") {
        ForEach(["阅读", "听辨", "拼写", "口头", "写作"], id: \.self) { k in
          Button(k) {
            m.add(l, s, word, meaning.isEmpty ? s.text : meaning, k, occurrence?.sense ?? word)
          }
        }
      }
      Section("出现课次") {
        ForEach(
          m.lessons.filter {
            $0.occurrences?.contains { $0.lemma == (occurrence?.lemma ?? word) } == true
          }
        ) { other in Text(other.title) }
      }
    }.navigationTitle(word).onAppear {
      meaning =
        l.points.first { $0.value.lowercased() == word && $0.evidence.contains(s.id) }?.meaningZh
        ?? ""
    }
  }
}
extension Model {
  func add(
    _ l: Lesson, _ s: Line, _ word: String, _ meaning: String, _ skill: String, _ key: String
  ) {
    run {
      try db.transaction {
        try db.issue(
          Attempt(
            date: Date(), lesson: l.id, line: s.id, skill: skill, answer: meaning, expected: word,
            good: false, help: false), identity: key)
      }
      try reload()
      error = "已登记 · 同项不重复发卡"
    }
  }
}
struct Reviews: View {
  @ObservedObject var m: Model
  @State private var show = false
  @State private var guess = ""
  @State private var skipped = Set<String>()
  @State private var event = UUID().uuidString
  var body: some View {
    let links =
      LearningFeatures.enabled ? ((try? m.db.list("training", TrainingLink.self)) ?? []) : []
    let next = m.due.first {
      !skipped.contains($0.id) && (LearningFeatures.enabled || !$0.id.hasPrefix("concept|"))
    }
    List {
      if LearningFeatures.enabled && !show {
        InboxSection(m: m)
        NavigationLink("课后小测") { QuizHub(m: m) }
        LearningSummary(m: m, links: links)
      }
      if let c = next, let q = links.first(where: { $0.cardID == c.id })?.question {
        ReviewQuestion(m: m, card: c, q: q) { skipped.insert(c.id) }.id(q.id)
      } else if let c = next {
        Section("\(c.skill) · 待复习 \(m.due.count)") {
          if ["听辨", "听写", "盲听", "拼写"].contains(c.skill) {
            Button("听音") {
              m.run {
                if let lesson = m.lessons.first(where: { $0.id == c.lesson }),
                  let line = lesson.sentences.first(where: {
                    $0.id == c.line && $0.text == c.front && $0.startMs != nil
                  })
                {
                  try m.player.play(m.db.audio(lesson), line)
                } else {
                  try m.player.play(nil, Line(id: c.line ?? c.id, text: c.front))
                }
              }
            }
          } else if c.skill == "填空" {
            Text(
              m.lessons.first { $0.id == c.lesson }?.sentences.first { $0.id == c.line }?.text
                .replacingOccurrences(of: c.front, with: "____", options: .caseInsensitive)
                ?? "回想短语")
          } else {
            if c.skill.hasPrefix("迁移 · ") {
              Text(c.skill)
            } else if ["口头", "写作", "情境", "复述", "背诵", "跟读", "周测", "核心词"].contains(c.skill) {
              Text(c.back)
            } else {
              Text(c.front)
            }
          }
          TextField("先独立回答或口述", text: $guess)
          if show {
            Text(c.front).font(.headline)
            Text(c.back)
            if ["听写", "拼写"].contains(c.skill) { Text(diff(guess, c.front)) }
            ForEach(1...4, id: \.self) { n in
              Button(["重来 · Again", "困难 · Hard", "记得 · Good", "轻松 · Easy"][n - 1]) {
                m.run {
                  try m.db.grade(c.id, .init(rawValue: n)!, event: event)
                  try m.reload()
                  show = false
                  guess = ""
                }
              }
            }
          } else {
            Button("显示答案") { show = true }
          }
        }
        Button("跳过本张") { skipped.insert(c.id) }
      } else if !m.due.isEmpty {
        Button("继续复习已跳过的卡") { skipped.removeAll() }
      } else {
        ContentUnavailableView("暂无到期卡", systemImage: "checkmark.circle")
      }
      DisclosureGroup("管理卡片 · \(m.cards.count)") {
        ForEach(m.cards) { c in
          Button {
            var updated = c
            updated.paused.toggle()
            m.run {
              try m.db.put("cards", c.id, updated)
              try m.reload()
              show = false
              guess = ""
            }
          } label: {
            Text(
              (c.paused ? "恢复" : "暂停") + " · " + c.skill + " · " + c.front + " · "
                + c.state.due.formatted())
          }
        }
      }
    }.navigationTitle("复习").onChange(of: next?.id) {
      show = false
      guess = ""
      event = UUID().uuidString
    }
  }
}
struct Profile: View {
  @ObservedObject var m: Model
  var body: some View {
    List {
      NavigationLink("陪练与模型") { CoachView(m: m) }
      NavigationLink("存储与备份") { StorageView(m: m) }
      Section("学习趋势 · 首答") {
        ForEach([false, true], id: \.self) { fresh in
          let data = m.attempts.firstTries.filter { $0.unseen == fresh }
          Text(fresh ? "陌生材料" : "熟课").font(.headline)
          if data.isEmpty { Text("暂无样本") }
          ForEach(Set(data.map { $0.skill }).sorted(), id: \.self) { skill in
            let group = data.filter { $0.skill == skill }
            VStack(alignment: .leading) {
              Text(skill + " · 到期 \(m.due.filter{$0.skill==skill}.count)")
              Text("近七天 " + group.week(0, now: Date()).score)
              Text("前七天 " + group.week(1, now: Date()).score)
            }.font(.subheadline)
          }
        }
      }
      Section("错因排行") {
        let causes = Dictionary(
          grouping: m.attempts.filter { !$0.good }, by: { $0.cause.isEmpty ? "未分类" : $0.cause })
        ForEach(
          causes.keys.sorted { (causes[$0]?.count ?? 0) > (causes[$1]?.count ?? 0) }, id: \.self
        ) { k in Text("\(k) · \(causes[k]?.count ?? 0)") }
      }
      Section("学习日历") {
        let days = Dictionary(
          grouping: m.attempts, by: { Calendar.current.startOfDay(for: $0.date) })
        ForEach(days.keys.sorted(by: >), id: \.self) { d in
          Text(d.formatted(date: .abbreviated, time: .omitted) + " · \(days[d]?.count ?? 0) 次")
        }
      }
    }.navigationTitle("我的")
  }
}

enum SyncVault {
  static var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "EnglishLex.MCPSync",
      kSecAttrAccount as String: "token",
    ]
  }
  static func save(_ value: String) throws {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    var q = query
    if trimmed.isEmpty {
      SecItemDelete(q as CFDictionary)
      return
    }
    q[kSecValueData as String] = Data(trimmed.utf8)
    q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    let code = SecItemAdd(q as CFDictionary, nil)
    if code == errSecDuplicateItem {
      try check(
        SecItemUpdate(
          query as CFDictionary, [kSecValueData as String: Data(trimmed.utf8)] as CFDictionary)
          == errSecSuccess, "钥匙串更新失败")
    } else {
      try check(code == errSecSuccess, "钥匙串写入失败")
    }
  }
  static func read() -> String {
    var q = query
    q[kSecReturnData as String] = true
    var item: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let d = item as? Data
    else { return "" }
    return String(decoding: d, as: UTF8.self)
  }
}

private struct SuggestionImport: View {
  @ObservedObject var m: Model
  @State private var choosing = false
  @State private var configuring = false
  @State private var pulling = false
  @State private var unmatched = 0
  @State private var preview: LexSuggestions?
  @State private var endpoint =
    UserDefaults.standard.string(forKey: "mcpSyncEndpoint")
    ?? "https://english-mcp.vietlex.bond/api/vocabulary"
  @State private var tokenInput = ""

  private func accept(_ data: Data) {
    m.run {
      guard data.count <= 8 * 1024 * 1024 else {
        m.error = "请选择不超过 8 MB 的建议文件"
        return
      }
      let batch = try JSONDecoder().decode(LexSuggestions.self, from: data)
      let ids = Dictionary(
        uniqueKeysWithValues: m.lessons.map { ($0.id, Set($0.sentences.map(\.id))) })
      guard batch.version == 1, !batch.items.isEmpty,
        batch.items.allSatisfy({ i in
          validID(i.lessonId) && validID(i.sentenceId) && !normalized(i.word).isEmpty
            && i.word.count <= 120 && (i.meaningZh?.count ?? 0) <= 500
            && (i.mark != nil || !(i.meaningZh ?? "").isEmpty)
            && (i.mark.map { ["new", "unfamiliar", "memorize", "known"].contains($0) } ?? true)
        })
      else {
        m.error = batch.items.isEmpty ? "云端暂无词汇建议" : "建议格式或课句编号不匹配，未导入"
        return
      }
      unmatched = batch.items.filter { ids[$0.lessonId]?.contains($0.sentenceId) != true }.count
      preview = batch
    }
  }

  private func pullFromCloud() {
    let token = SyncVault.read()
    guard !token.isEmpty else {
      tokenInput = ""
      configuring = true
      return
    }
    let cleanURL = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: cleanURL), url.scheme == "https" else {
      m.error = "请填写有效的 HTTPS 拉取地址"
      return
    }
    pulling = true
    Task {
      defer { pulling = false }
      do {
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 {
          m.error = "同步令牌无效或已轮换，请在云端同步设置中重新填写"
          return
        }
        guard (200..<300).contains(code) else {
          m.error = "拉取失败（HTTP \(code)）"
          return
        }
        accept(data)
      } catch {
        m.error = "拉取失败：" + error.localizedDescription
      }
    }
  }

  var body: some View {
    Group {
      HStack {
        Button(pulling ? "正在拉取…" : "拉取云端词汇建议") { pullFromCloud() }
          .disabled(pulling)
        Spacer()
        Button("设置") {
          tokenInput = SyncVault.read()
          configuring = true
        }.buttonStyle(.borderless).foregroundStyle(.secondary)
      }
      Button("导入词汇建议") { choosing = true }
    }
    .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { result in
      m.run {
        let url = try result.get()
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard let size, size <= 8 * 1024 * 1024 else {
          m.error = "请选择不超过 8 MB 的建议文件"
          return
        }
        accept(try Data(contentsOf: url))
      }
    }
    .sheet(isPresented: $configuring) {
      NavigationStack {
        Form {
          Section("EnglishLex 云端只读同步") {
            TextField("HTTPS 地址", text: $endpoint)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .keyboardType(.URL)
            SecureField("Sync Token（elx_sync_...）", text: $tokenInput)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
          }
          Section {
            Button("保存并立即拉取") {
              m.run {
                let clean = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
                UserDefaults.standard.set(clean, forKey: "mcpSyncEndpoint")
                try SyncVault.save(tokenInput)
                UserDefaults.standard.set(UUID().uuidString, forKey: "obsInstance")
              }
              configuring = false
              if !SyncVault.read().isEmpty { pullFromCloud() }
            }
            Button("仅保存") {
              m.run {
                let clean = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
                UserDefaults.standard.set(clean, forKey: "mcpSyncEndpoint")
                try SyncVault.save(tokenInput)
                UserDefaults.standard.set(UUID().uuidString, forKey: "obsInstance")
              }
              configuring = false
            }
            Button("取消", role: .cancel) { configuring = false }
          } footer: {
            Text("令牌仅保存在本机钥匙串中，只用于只读拉取 Mac 上的词汇建议，不会改动已有卡片或学习进度。")
          }
        }.navigationTitle("云端同步设置")
      }
    }
    .alert(
      "替换本机全部 MCP 词汇建议？",
      isPresented: Binding(
        get: { preview != nil }, set: { if !$0 { preview = nil } }
      ), presenting: preview
    ) { batch in
      Button("取消", role: .cancel) {}
      Button("确认导入") {
        m.run {
          let report = try m.db.importLegacy(batch)
          m.observationChange += 1
          m.error = "已导入 \(batch.items.count) 条建议，候选池" + report.summary + "，请打开对应课文"
        }
      }
    } message: { batch in
      Text("共 \(batch.items.count) 条，其中 \(unmatched) 条课句待关联。个人笔记、已有卡片和复习进度保持不变。")
    }
  }
}
