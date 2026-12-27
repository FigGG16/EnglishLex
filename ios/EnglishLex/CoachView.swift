import SwiftUI

struct CoachView: View {
  @ObservedObject var m: Model
  @State private var current: Assignment?
  @State private var preview: Feedback?
  @State private var history = [Feedback]()
  @State private var picker = false
  @State private var online = false
  @State private var ask = false
  @State private var note = ""
  @State private var answer = ""
  @State private var key = ""
  @State private var job: Task<Void, Never>?
  @AppStorage("geminiModel") private var model = ""
  @AppStorage("attemptLimit") private var limit = 2
  func load() {
    m.run {
      history = try m.db.list("ai_runs", Feedback.self)
      current = try m.db.list("tasks", Assignment.self).last
    }
  }
  func create() {
    guard let l = m.lesson else { return }
    let target = l.points.first { $0.type == "phrase" }
    let task = Assignment(
      taskId: UUID().uuidString, targetId: target?.id ?? "general",
      expression: target?.value ?? "in time", cause: m.attempts.last { !$0.good }?.cause ?? "")
    m.run {
      try m.db.put("tasks", task.taskId, task)
      current = task
    }
  }
  func decode(_ data: Data) {
    m.run {
      let f = try JSONDecoder().decode(Feedback.self, from: data)
      guard let task = try m.db.get("tasks", f.taskId, Assignment.self) else {
        throw Invalid("任务 ID 不匹配")
      }
      preview = try Feedback.parse(data, task)
    }
  }
  var body: some View {
    Form {
      Section("离线文件交换") {
        Button("生成新任务") { create() }
        if let t = current {
          Text(t.prompt).font(.caption).textSelection(.enabled)
          Button("复制今日陪练任务") { UIPasteboard.general.string = t.prompt }
        }
        Button("导入反馈") { picker = true }
        TextField("粘贴 JSON 或自由笔记", text: $note, axis: .vertical)
        Button("预览 JSON") { decode(Data(note.utf8)) }
        Button("仅作为笔记保存") {
          m.run {
            try m.db.put("coach_notes", UUID().uuidString, note)
            note = ""
            load()
          }
        }.disabled(note.isEmpty)
      }
      if let f = preview {
        Section("确认后保存，不改变排程") {
          Text(f.original)
          Text(f.suggestion)
          Text(f.reason)
          Text(f.next)
          Button("确认反馈") {
            m.run {
              try m.db.confirm(f)
              preview = nil
              load()
            }
          }
          Button("取消") { preview = nil }
        }
      }
      Section("模型设置") {
        Toggle("本次开启 Gemini", isOn: $online).onChange(of: online) { if !online { job?.cancel() } }
        if online {
          TextField("可用模型 ID", text: $model).textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          SecureField("API 密钥", text: $key)
          Button("存入本机钥匙串") {
            m.run {
              try Vault.save(key)
              key = ""
            }
          }.disabled(key.isEmpty)
          Button("删除密钥", role: .destructive) { m.run { try Vault.save("") } }
          Stepper("每次最多请求 \(limit) 次", value: $limit, in: 1...5)
          TextField("本次发送的原答", text: $answer, axis: .vertical)
          if job == nil {
            Button("预览发送范围") { ask = true }.disabled(answer.isEmpty || current == nil)
          } else {
            Button("取消调用") { job?.cancel() }
          }
        }
      }
      Section("已确认反馈") {
        ForEach(history, id: \.taskId) { f in
          VStack(alignment: .leading) {
            Text(f.original).bold()
            Text(f.suggestion)
            Text(f.reason)
            Text(f.next)
          }
        }
        ForEach((try? m.db.list("coach_notes", String.self)) ?? [], id: \.self) { text in Text(text)
        }
      }
    }.navigationTitle("陪练与模型")
      .onAppear {
        load()
        if current == nil { create() }
      }
      .onDisappear { job?.cancel() }
      .fileImporter(isPresented: $picker, allowedContentTypes: [.json]) { r in
        m.run {
          let url = try r.get()
          let ok = url.startAccessingSecurityScopedResource()
          defer { if ok { url.stopAccessingSecurityScopedResource() } }
          try check((try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 100000)
          decode(try Data(contentsOf: url))
        }
      }
      .alert("将发送到 Google，可能产生 API 费用", isPresented: $ask) {
        Button("取消", role: .cancel) {}
        Button("发送") {
          guard let t = current else { return }
          job = Task {
            defer { job = nil }
            do {
              let provider = Gemini(model: model, key: try Vault.read(), limit: limit)
              preview = try await provider.reply(t, answer: answer)
            } catch { if !Task.isCancelled { m.error = error.localizedDescription } }
          }
        }
      } message: {
        Text((current?.prompt ?? "") + "\n原答 " + answer + "\n模型 " + model + " · 最多 \(limit) 次")
      }
  }
}
