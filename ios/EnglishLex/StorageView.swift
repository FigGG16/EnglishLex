import SwiftUI
import UniformTypeIdentifiers

struct ExportFile: FileDocument {
  static var readableContentTypes: [UTType] { [.json] }
  var data: Data
  init(_ d: Data) { data = d }
  init(configuration: ReadConfiguration) throws {
    guard let d = configuration.file.regularFileContents else { throw Invalid() }
    data = d
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}
extension Model {
  func recordings() throws -> [URL] {
    try FileManager.default.contentsOfDirectory(
      at: recordingFolder(),
      includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
    ).filter { $0.pathExtension == "m4a" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
  }
  func purge() throws {
    for f in try recordings() {
      guard try db.get("kept", f.lastPathComponent, Bool.self) != true,
        let date = try f.resourceValues(forKeys: [.contentModificationDateKey])
          .contentModificationDate, date < Date().addingTimeInterval(-30 * 86400)
      else { continue }
      try FileManager.default.removeItem(at: f)
    }
  }
}
struct StorageView: View {
  @ObservedObject var m: Model
  @State private var output: ExportFile?
  @State private var exporting = false
  @State private var importing = false
  @State private var restore: Data?
  @State private var files = [URL]()
  @State private var bytes = 0
  @State private var kept = Set<String>()
  func refresh() {
    m.run {
      files = try m.recordings()
      bytes = try files.reduce(0) {
        try $0 + ($1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
      }
      kept = Set(
        try files.filter { try m.db.get("kept", $0.lastPathComponent, Bool.self) == true }.map {
          $0.lastPathComponent
        })
    }
  }
  func size(_ n: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
  }
  var body: some View {
    Form {
      Section("本机数据") {
        Text("课程与记录 " + size(m.db.size))
        Text("跟读录音 " + size(bytes))
        Picker(
          "新录音",
          selection: Binding(
            get: { m.prefs.retention ?? 30 },
            set: {
              m.prefs.retention = $0
              m.save()
            })
        ) {
          Text("保留 30 天").tag(30)
          Text("仅临时回放").tag(0)
        }
        Button("清理临时回放和过期录音") {
          m.run {
            if let clip = m.player.clip,
              clip.deletingLastPathComponent().standardizedFileURL
                == FileManager.default.temporaryDirectory.standardizedFileURL
            {
              m.player.stop()
              try FileManager.default.removeItem(at: clip)
              m.player.clip = nil
            }
            try m.purge()
            refresh()
          }
        }
      }
      Section("备份包含课程、媒体、已保存录音和学习记录，不含密钥。文件未加密，请妥善保存。") {
        Button("导出完整备份") {
          m.run {
            m.player.stop()
            output = ExportFile(try m.db.backup(voiceFolder: m.recordingFolder()))
            exporting = true
          }
        }
        Button("从备份恢复") { importing = true }
      }
      Section("跟读档案") {
        ForEach(files, id: \.self) { url in
          let name = url.lastPathComponent
          let date = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate
          Button("回放 " + (date?.formatted() ?? name)) {
            m.run { try m.player.play(Data(contentsOf: url), Line(id: "clip", text: "")) }
          }
          Button(kept.contains(name) ? "取消长期保留" : "收藏长期保留") {
            m.run {
              try m.db.put("kept", name, !kept.contains(name))
              refresh()
            }
          }
        }
      }
    }.navigationTitle("存储与备份").onAppear { refresh() }
      .fileExporter(
        isPresented: $exporting, document: output, contentType: .json,
        defaultFilename: "EnglishLex-full"
      ) { r in
        output = nil
        m.run { _ = try r.get() }
      }
      .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { r in
        m.run {
          let url = try r.get()
          let granted = url.startAccessingSecurityScopedResource()
          defer { if granted { url.stopAccessingSecurityScopedResource() } }
          let data = try Data(contentsOf: url, options: .mappedIfSafe)
          _ = try JSONDecoder().decode(Backup.self, from: data).verified()
          restore = data
        }
      }
      .alert(
        "替换本机课程和学习记录？",
        isPresented: Binding(get: { restore != nil }, set: { if !$0 { restore = nil } })
      ) {
        Button("取消", role: .cancel) {}
        Button("恢复", role: .destructive) {
          guard let data = restore else { return }
          m.run {
            m.player.stop()
            let folder = try m.recordingFolder()
            let rollback = folder.deletingLastPathComponent().appendingPathComponent(
              "before-restore.json")
            try m.db.backup(voiceFolder: folder).write(to: rollback, options: .atomic)
            try m.db.restore(data, voiceFolder: folder)
            try m.db.seedLegacy()
            m.observationChange += 1
            m.reset()
            try m.reload()
            m.skill = m.prefs.mode ?? "听写"
            refresh()
            m.error = "恢复完成"
          }
        }
      } message: {
        Text("建议先导出当前进度。恢复将写入一份本机恢复前副本。已有录音文件会保留。")
      }
  }
}
