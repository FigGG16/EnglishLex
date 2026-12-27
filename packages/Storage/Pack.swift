import AVFoundation
import CryptoKit
import Foundation
import ZIPFoundation

extension Data {
  var sha: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}
struct Manifest: Codable {
  var schemaVersion, revision: Int
  var packId, edition, source: String
  var mapping: [String: [Int]]
  var files: [String]
}
func validID(_ s: String) -> Bool {
  s.range(of: "^[A-Za-z0-9_-][A-Za-z0-9_.-]{0,119}$", options: .regularExpression) != nil
}
struct Pack {
  let meta: Manifest
  let lessons: [Lesson]
  let media: [String: Data]
  let hash: String
  init(_ url: URL) throws {
    let archive = try Archive(url: url, accessMode: .read)
    var files = [String: Data]()
    var total = 0
    for entry in archive {
      let k = entry.path
      try check(
        entry.type == .file && files[k] == nil && files.count < 5000
          && (["manifest.json", "checksums.json"].contains(k)
            || k.range(
              of: "^(lessons/[a-zA-Z0-9_.-]+[.]json|media/[a-zA-Z0-9_.-]+[.](m4a|mp3))$",
              options: .regularExpression) != nil)
      )
      try check(entry.uncompressedSize <= 100_000_000)
      var bytes = Data()
      let crc = try archive.extract(entry) { chunk in
        total += chunk.count
        try check(total <= 512_000_000 && bytes.count + chunk.count <= entry.uncompressedSize)
        bytes.append(chunk)
      }
      try check(crc == entry.checksum && bytes.count == entry.uncompressedSize)
      files[k] = bytes
    }
    let d = JSONDecoder()
    guard let sums = files.removeValue(forKey: "checksums.json") else { throw Invalid() }
    let hashes = try d.decode([String: String].self, from: sums)
    try check(hashes == files.mapValues { $0.sha })
    hash = sums.sha
    guard let manifest = files.removeValue(forKey: "manifest.json") else { throw Invalid() }
    let m = try d.decode(Manifest.self, from: manifest)
    try check(
      m.schemaVersion == 1 && m.revision > 0 && validID(m.packId)
        && m.files.sorted() == files.keys.sorted() && !m.mapping.isEmpty)
    meta = m
    var rows = [Lesson]()
    var slots = Set<String>()
    for (id, numbers) in m.mapping {
      guard validID(id), let data = files.removeValue(forKey: "lessons/" + id + ".json") else {
        throw Invalid()
      }
      let l = try d.decode(Lesson.self, from: data)
      try check(
        l.id == id && !numbers.isEmpty && numbers.allSatisfy { $0 > 0 }
          && l.lessonNumbers == numbers && l.book > 0 && !l.sentences.isEmpty && !l.title.isEmpty)
      for n in numbers { try check(slots.insert("\(l.book).\(n)").inserted, "课号冲突") }
      var ids = Set<String>()
      var last = 0
      for s in l.sentences {
        try check(
          validID(s.id) && ids.insert(s.id).inserted
            && !s.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        if let a = s.startMs, let b = s.endMs {
          try check(a >= last && b > a && l.audio != nil)
          last = b
        } else {
          try check(s.startMs == nil && s.endMs == nil)
        }
      }
      if let name = l.audio {
        guard name.hasPrefix("media/"), let media = files[name] else { throw Invalid("音轨缺失") }
        // AVAudioPlayer creates an audio session for each track. Inspect files without playing.
        let ext = name.hasSuffix(".mp3") ? "mp3" : "m4a"
        let temp = FileManager.default.temporaryDirectory
          .appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try media.write(to: temp, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temp) }
        let file = try AVAudioFile(forReading: temp)
        let seconds = Double(file.length) / file.fileFormat.sampleRate
        try check(
          seconds.isFinite && seconds > 0 && Double(last) <= seconds * 1000 + 30, "音轨时长不足 " + id)
      }
      for o in l.occurrences ?? [] {
        guard let line = l.sentences.first(where: { $0.id == o.sentence }) else { throw Invalid() }
        try check(o.start >= 0 && o.end > o.start && o.end <= line.text.utf16.count)
        let range = NSRange(location: o.start, length: o.end - o.start)
        try check((line.text as NSString).substring(with: range) == o.form, "词形范围不匹配")
      }
      var questions = Set<String>()
      for ex in l.exercises ?? [] {
        try check(
          !ex.question.isEmpty && questions.insert(ex.question.lowercased()).inserted
            && !ex.answer.isEmpty && ex.choices.contains(ex.answer) && !ex.evidence.isEmpty
            && Set(ex.evidence).isSubset(of: ids))
      }
      var points = Set<String>()
      for p in l.points {
        try check(
          validID(p.id) && points.insert(p.id).inserted && !p.evidence.isEmpty
            && Set(p.evidence).isSubset(of: ids)
            && ["word", "grammar", "phrase", "pattern"].contains(p.type) && !p.value.isEmpty
            && !p.meaningZh.isEmpty)
      }
      rows.append(l)
    }
    try check(Set(rows.compactMap { $0.audio }) == Set(files.keys))
    lessons = rows.sorted { $0.id < $1.id }
    media = files
  }
}
