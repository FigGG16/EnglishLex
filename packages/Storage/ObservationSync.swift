import Foundation

struct LexSuggestions: Codable {
  struct Item: Codable {
    let lessonId, sentenceId, word: String
    let meaningZh, mark: String?
    var label: String {
      switch mark {
      case "new": return "新词"
      case "unfamiliar": return "陌生"
      case "memorize": return "建议背诵"
      case "known": return "已熟悉"
      default: return "补充释义"
      }
    }
  }
  let version: Int
  let items: [Item]
}

extension Store {
  @discardableResult func importLegacy(_ batch: LexSuggestions, replace: Bool = true) throws
    -> MergeReport
  {
    var report = MergeReport()
    try transaction {
      try check(batch.version == 1, "unsupported_version")
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys]
      let instant = ISO8601DateFormatter().string(from: now())
      for item in batch.items {
        try check(
          !normalized(item.word).isEmpty && item.word.count <= 120
            && (item.meaningZh?.count ?? 0) <= 500)
        let sessionID = try encoder.encode([item.lessonId, item.sentenceId, normalized(item.word)])
          .sha
        let itemID = try encoder.encode(item).sha
        let key = "legacy|" + sessionID
        if try get("observation", key + "|" + itemID, Observation.self) != nil {
          report.duplicate += 1
          continue
        }
        let old = try get("obsSession", key, SessionMeta.self)
        let meta =
          old
          ?? SessionMeta(
            source: "legacy", session_id: sessionID, occurred_at: instant, lesson_id: item.lessonId)
        let row = Observation(
          event: SpeechEvent(session: meta, event_id: sessionID), item_id: itemID, type: .word,
          skill: .reading, concept: item.word, sense_zh: item.meaningZh, observed: nil, target: nil,
          alternatives: nil, confidence: nil, lesson_id: item.lessonId,
          sentence_id: item.sentenceId, error_type: "none", evidence_kind: "model_suggestion",
          explanation_zh: (old == nil ? "词汇建议" : "修订建议") + " · " + item.label)
        try insertNew([row])
        report.created += 1
        if try needsLink(row) { report.checkCount += 1 }
      }
      if replace { try put("mcpSuggestions", "current", batch) }
    }
    return report
  }
  func seedLegacy() throws {
    if let old = try get("mcpSuggestions", "current", LexSuggestions.self) {
      try importLegacy(old, replace: false)
    }
  }
}

struct ObservationClient {
  typealias Send = (URLRequest) async throws -> (Data, Int)
  let endpoint: URL
  let token, scope: String
  let send: Send
  init(
    vocabulary: String, token: String, instance: String,
    send: @escaping Send = ObservationClient.network
  ) throws {
    guard var c = URLComponents(string: vocabulary), c.scheme == "https", c.host != nil,
      c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
      c.path.hasSuffix("/api/vocabulary"), !token.isEmpty
    else { throw Invalid("请检查 HTTPS 地址与只读令牌") }
    c.path = String(c.path.dropLast("vocabulary".count)) + "observations"
    guard let url = c.url else { throw Invalid("地址无效") }
    self.endpoint = url
    self.token = token
    self.scope = Data(("v1|" + url.absoluteString + "|" + instance).utf8).sha
    self.send = send
  }
  static func network(_ req: URLRequest) async throws -> (Data, Int) {
    let (bytes, response) = try await URLSession.shared.bytes(for: req)
    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard code == 200 else { return (Data(), code) }
    try check(response.expectedContentLength <= ObservationWire.maxPage, "响应过大")
    var data = Data()
    for try await byte in bytes {
      if data.count >= ObservationWire.maxPage { throw Invalid("响应过大") }
      data.append(byte)
    }
    return (data, code)
  }
  @MainActor func sync(_ db: Store, replay: Bool = false, limit: Int = 20) async throws
    -> MergeReport
  {
    try check((1...50).contains(limit), "invalid_input limit")
    var previous = try db.get("obsCursor", scope, SyncPosition.self)
    var cursor = replay ? nil : previous?.cursor
    var seen = Set<String>()
    var total = MergeReport()
    for _ in 0..<500 {
      try Task.checkCancellation()
      if let cursor { try check(seen.insert(cursor).inserted, "重复游标，已停止") }
      var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
      var params = [URLQueryItem(name: "limit", value: String(limit))]
      if let cursor { params.append(URLQueryItem(name: "cursor", value: cursor)) }
      components.queryItems = params
      components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(
        of: "+", with: "%2B")
      guard let url = components.url else { throw Invalid("无效游标") }
      var request = URLRequest(
        url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
      request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
      let (data, code) = try await send(request)
      try Task.checkCancellation()
      switch code {
      case 200: break
      case 401: throw Invalid("401 · 请在教材页更新同步令牌")
      case 404: throw Invalid("404 · 服务尚未升级")
      case 400, 409, 410, 422: throw Invalid("游标失效，请从头重放")
      default: throw Invalid("同步失败 HTTP \(code)")
      }
      let page = try ObservationWire.decode(data, requirePage: true)
      try check(page.batches.count <= limit, "invalid_input $.batches")
      if let next = page.next,
        seen.contains(next) && (page.more || next != cursor || !page.batches.isEmpty)
      {
        throw Invalid("重复游标，已停止")
      }
      try check(page.batches.isEmpty || page.next != nil, "缺少下一游标")
      let current = try db.get("obsCursor", scope, SyncPosition.self)
      try check(
        current?.cursor == previous?.cursor && current?.date == previous?.date, "同步进度已变化，请重试")
      let pos = SyncPosition(scope: scope, cursor: page.next ?? cursor, date: db.now())
      let report = try db.merge(page, position: pos)
      total.created += report.created
      total.duplicate += report.duplicate
      total.checkCount += report.checkCount
      if !page.more { return total }
      cursor = page.next
      previous = pos
    }
    throw Invalid("页数过多，可从已保存的位置继续")
  }
}
