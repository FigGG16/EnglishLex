import SwiftUI
import UniformTypeIdentifiers

enum LearningFeatures {
  static let enabled = true
  // Enabled in M17 after isolated M16 contract and T12 verification passed.
  static let observationsOnline = true
}

struct InboxSection: View {
  @ObservedObject var m: Model
  @State private var choosing = false
  @State private var preview: ObservationPage?
  @State private var summary = ""
  @State private var last = ""
  @State private var loading = false
  @State private var conflict = false
  @State private var offline = false
  @State private var items = [Suggestion]()
  func refresh() { m.run { items = try m.db.suggestions() } }
  func prepare(_ data: Data) {
    m.run {
      let page = try ObservationWire.decode(data)
      let report = try m.db.preview(page)
      conflict = report.conflicts > 0
      summary =
        Set(page.rows.map { $0.event.session.source }).sorted().joined(separator: "、")
        + " · \(page.rows.count) 条\n" + report.summary
      preview = page
    }
  }
  func pull(_ reset: Bool) {
    guard LearningFeatures.observationsOnline else {
      offline = true
      return
    }
    guard !loading else { return }
    loading = true
    Task { @MainActor in
      defer { loading = false }
      do {
        let settings = UserDefaults.standard
        let client = try ObservationClient(
          vocabulary: settings.string(forKey: "mcpSyncEndpoint")
            ?? "https://english-mcp.vietlex.bond/api/vocabulary", token: SyncVault.read(),
          instance: settings.string(forKey: "obsInstance") ?? "initial")
        let result = try await client.sync(m.db, replay: reset)
        last = result.summary
      } catch { last = error.localizedDescription }
      m.observationChange += 1
    }
  }
  var body: some View {
    Section {
      HStack {
        Button {
          pull(false)
        } label: {
          Label(loading ? "同步中…" : "同步建议", systemImage: "arrow.triangle.2.circlepath")
        }.disabled(loading)
        Spacer()
        Menu("离线导入") {
          Button("导入观察文件") { choosing = true }
          Button("载入示例 A") { sample() }
          if LearningFeatures.observationsOnline { Button("从头重放") { pull(true) } }
        }
      }.buttonStyle(.borderless)
      NavigationLink {
        Inbox(m: m)
      } label: {
        HStack {
          Label("待确认", systemImage: "tray.full")
          Spacer()
          Text("\(items.filter{$0.candidate.status == .pending}.count)").monospacedDigit()
        }
      }.accessibilityIdentifier("openInbox")
      if !last.isEmpty { Text(last).font(.footnote).foregroundStyle(.secondary) }
      if !items.isEmpty {
        let events = Set(
          items.filter { $0.row.event.session.source != "legacy" }.map { $0.row.event.id })
        Text("\(items.count) 条建议 · \(events.count) 次对话事件").font(.caption).foregroundStyle(
          .secondary)
      }
    }.onAppear { refresh() }.onChange(of: m.observationChange) { refresh() }
      .confirmationDialog(
        "观察服务暂未启用。旧词汇同步仍可在教材页使用。", isPresented: $offline, titleVisibility: .visible
      ) {
        Button("导入观察文件") { choosing = true }
        Button("载入示例 A") { sample() }
      }
      .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { result in
        m.run {
          let url = try result.get()
          let grant = url.startAccessingSecurityScopedResource()
          defer { if grant { url.stopAccessingSecurityScopedResource() } }
          let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
          try check((size ?? Int.max) <= ObservationWire.maxPage, "文件过大")
          prepare(try Data(contentsOf: url))
        }
      }
      .alert(
        "观察导入预览", isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } }),
        presenting: preview
      ) { p in
        if !conflict {
          Button("确认导入") {
            m.run {
              last = try m.db.merge(p).summary
              m.observationChange += 1
            }
          }
        }
        Button("取消", role: .cancel) {}
      } message: { _ in
        Text(summary + "\n只加入候选，确认前不发卡。")
      }
  }
  func sample() {
    m.run {
      guard let url = Bundle.main.url(forResource: "sample-a", withExtension: "json") else {
        throw Invalid("缺少示例文件")
      }
      prepare(try Data(contentsOf: url))
    }
  }
}
struct Inbox: View {
  @ObservedObject var m: Model
  @State private var items = [Suggestion]()
  @State private var filter = Decision.pending
  func refresh() { m.run { items = try m.db.suggestions() } }
  var body: some View {
    List {
      Picker("状态", selection: $filter) {
        Text("待确认").tag(Decision.pending)
        Text("已确认").tag(Decision.accepted)
        Text("已忽略").tag(Decision.ignored)
      }.pickerStyle(.segmented)
      let groups = Store.grouped(items.filter { $0.candidate.status == filter })
      if groups.isEmpty { Text("此处暂无建议。可以返回复习页载入示例 A。").foregroundStyle(.secondary) }
      ForEach(groups) { g in
        Section {
          ForEach(g.members) { item in
            NavigationLink {
              EditSuggestion(m: m, item: item)
            } label: {
              VStack(alignment: .leading, spacing: 5) {
                Text((item.candidate.edit.important ? "★ " : "") + item.candidate.edit.name).font(
                  .headline)
                Text(
                  item.candidate.edit.sense.isEmpty
                    ? item.row.explanation_zh : item.candidate.edit.sense
                ).lineLimit(2)
                Text(
                  item.row.type.label + " · " + item.candidate.edit.skill.label + " · "
                    + item.row.event.session.source
                ).font(.caption).foregroundStyle(.secondary)
                if item.row.suspect || item.unlinked {
                  Text((item.row.suspect ? "需核对 " : "") + (item.unlinked ? "课句待关联" : ""))
                    .foregroundStyle(.orange)
                }
              }
            }.accessibilityIdentifier("item-" + item.row.item_id)
          }
        } header: {
          Text("\(g.sessions) 个来源会话 · \(g.errors) 次有证据的错误" + (g.members.count > 1 ? " · 可能重复" : ""))
        }
      }
    }.navigationTitle("建议收件箱").onAppear { refresh() }.onChange(of: m.observationChange) {
      refresh()
    }
  }
}
struct Evidence: View {
  let row: Observation
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if row.suspect {
        Label("需核对，转写不能证明发音错误", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
      }
      if let text = row.observed { Text("原话 · " + text) }
      if let text = row.target { Text("建议 · " + text) }
      if let text = row.sense_zh { Text("原释义 · " + text) }
      Text(row.explanation_zh)
      Text(
        [
          row.event.session.source, row.evidence_kind, row.event.session.occurred_at, row.lesson_id,
          row.sentence_id,
        ].compactMap { $0 }.joined(separator: " · ")
      ).font(.caption).foregroundStyle(.secondary)
    }.textSelection(.enabled)
  }
}
struct EditSuggestion: View {
  @ObservedObject var m: Model
  let item: Suggestion
  @State var edit: Edit
  @State var existing: String?
  @State var legacy: String?
  @Environment(\.dismiss) var dismiss
  init(m: Model, item: Suggestion) {
    self.m = m
    self.item = item
    _edit = State(initialValue: item.candidate.edit)
    _existing = State(initialValue: item.candidate.conceptID)
  }
  func done(_ action: () throws -> Void) {
    m.run {
      try action()
      m.observationChange += 1
      dismiss()
    }
  }
  var body: some View {
    Form {
      Section("原始证据 · 只读") { Evidence(row: item.row) }
      if item.candidate.status == .ignored {
        Button("撤销忽略") { done { try m.db.revise(item.id, edit: edit) } }
      } else {
        let concepts = ((try? m.db.list("concept", Concept.self)) ?? []).filter {
          $0.type == item.row.type
        }
        Section("我的版本") {
          Group {
            TextField("知识点", text: $edit.name)
            TextField("语境义或规则", text: $edit.sense, axis: .vertical)
            TextField("参考表达", text: $edit.target, axis: .vertical)
            Toggle("重要", isOn: $edit.important)
          }.disabled(item.candidate.status == .accepted)
          Picker("练习能力", selection: $edit.skill) {
            ForEach(Skill.allCases, id: \.self) { Text($0.label).tag($0) }
          }
          if !concepts.isEmpty {
            Picker("关联知识点", selection: $existing) {
              Text("新建独立知识点").tag(String?.none)
              ForEach(concepts) { c in
                let same = normalized(c.name) == normalized(edit.name)
                Text((same ? "相近 · " : "") + c.name + " · " + c.sense + " · " + c.id.prefix(5)).tag(
                  Optional(c.id))
              }
            }.disabled(item.candidate.status == .accepted)
          }
        }
        let options = (try? m.db.legacyOptions(edit)) ?? []
        if !options.isEmpty {
          Picker("旧卡", selection: $legacy) {
            Text("仅自动关联明确匹配").tag(String?.none)
            Text("单独建卡").tag(Optional("new"))
            ForEach(options) { card in Text(card.back + " · " + card.id).tag(Optional(card.id)) }
          }
        }
        Button(item.candidate.status == .pending ? "确认并加入复习" : "添加练法或重试补料") {
          done {
            try m.db.confirmSuggestions([
              Approval(id: item.id, edit: edit, existing: existing, legacy: legacy)
            ])
            try m.reload()
          }
        }.accessibilityIdentifier("approve")
        if item.candidate.status == .accepted {
          let links = ((try? m.db.list("training", TrainingLink.self)) ?? []).filter {
            $0.conceptID == existing
          }
          ForEach(links) { link in
            Section(link.skill.label) {
              if link.cardID != nil {
                Text(link.question?.prompt ?? "")
                Button("用这条证据更新题面") { done { try m.db.updateTemplate(link.id, from: item.id) } }
              } else {
                Text("待补材料 · 请导入带对齐录音的教材或关联新证据")
              }
              Button("撤销未评新卡", role: .destructive) {
                done {
                  try m.db.undoNew(link.id)
                  try m.reload()
                }
              }
            }
          }
        }
        if item.candidate.status == .pending {
          Button("仅收藏知识点") { done { try m.db.collect(item.id, edit: edit, existing: existing) } }
          Button("保存修改") { done { try m.db.revise(item.id, edit: edit) } }
          Button("忽略", role: .destructive) {
            done { try m.db.revise(item.id, edit: edit, status: .ignored) }
          }
        }
      }
    }.navigationTitle(item.row.type.label)
  }
}
