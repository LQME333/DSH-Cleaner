import Foundation

typealias Obj = [String: Any]
let fm = FileManager.default
struct Problem: LocalizedError {
  var msg: String
  init(_ msg: String) { self.msg = msg }
  var errorDescription: String? { msg }
}
func check(_ ok: Bool, _ s: String = "数据结构与预期不符，已停止操作。") throws { if !ok { throw Problem(s) } }
func json(_ f: URL) throws -> Obj {
  guard let v = try JSONSerialization.jsonObject(with: Data(contentsOf: f)) as? Obj else {
    throw Problem("无法读取索引。")
  }
  return v
}
func valid(_ id: String) -> Bool {
  id.hasPrefix("session-") && id.count == 44 && UUID(uuidString: String(id.dropFirst(8))) != nil
}
func list(_ u: URL) throws -> [URL] {
  try fm.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)
}
func exists(_ u: URL) -> Bool { fm.fileExists(atPath: u.path) }
func safe(_ u: URL) throws {
  try check(
    u.resolvingSymlinksInPath().standardizedFileURL.path == u.standardizedFileURL.path,
    "检测到链接路径，已停止操作。")
}
struct Scan {
  let home, root, idx, logs, cache: URL
  let ids: [Set<String>]
  let key: String
  let original: Data
  init(home: URL) throws {
    let home = home.resolvingSymlinksInPath()
    let root = home.appendingPathComponent(".dsh")
    let path = home.appendingPathComponent("Documents/deepseek-harness/default-workspace").path
    let idx = root.appendingPathComponent("storages/workspace.json")
    let sessions = root.appendingPathComponent("sessions")
    let logs = sessions.appendingPathComponent(
      "-" + path.replacingOccurrences(of: "/", with: "-") + "--")
    let cache = root.appendingPathComponent("storages/session_projcache/sessions")
    for u in [root, idx, sessions, logs, cache] { try safe(u) }
    let original = try Data(contentsOf: idx)
    guard let d = try JSONSerialization.jsonObject(with: original) as? Obj,
      let unit = d["unit"] as? Obj, unit["version"] as? Int == 2,
      unit["name"] as? String == "workspace",
      let g = d["global"] as? Obj, let k = g["defaultWorkspaceId"] as? String,
      let ar = g["archivedSessionIds"] as? [String], let pin = g["pinnedSessionIds"] as? [String],
      let t = d["tables"] as? Obj, let ws = t["workspaces"] as? [String: Obj],
      let w = ws[k], w["path"] as? String == path, let own = w["sessionIds"] as? [String]
    else { throw Problem("未找到匹配的 DSH 默认工作区或索引格式已变更。") }
    var other = Set<String>()
    var live = Set<String>()
    for (id, x) in ws where id != k {
      guard let a = x["sessionIds"] as? [String] else { throw Problem("无法确认工作区归属。") }
      other.formUnion(a)
    }
    for u in try list(sessions) where u.hasDirectoryPath {
      try safe(u)
      let names = try list(u).map { $0.lastPathComponent }
      live.formUnion(names)
      if u.standardizedFileURL.path != logs.standardizedFileURL.path { other.formUnion(names) }
    }
    var all = Set<String>()
    var old = Set<String>()
    var dead = Set<String>()
    for id in own where valid(id) && !other.contains(id) {
      let folder = logs.appendingPathComponent(id)
      if !exists(folder) { continue }
      try safe(folder)
      let files = try list(folder).filter {
        [
          "session.v4.jsonl.zstd", "session.v4.jsonl", "session.v3.jsonl", "session.v3.jsonl.zstd",
          "session.jsonl",
        ].contains($0.lastPathComponent)
      }
      for file in files { try safe(file) }
      if files.isEmpty { continue }
      all.insert(id)
      if !pin.contains(id),
        (try files.map {
          try $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            ?? Date()
        }.max() ?? Date()) < Date().addingTimeInterval(-30 * 86400)
      {
        old.insert(id)
      }
    }
    for u in try (exists(cache) ? list(cache) : []) where u.pathExtension == "json" {
      let id = u.deletingPathExtension().lastPathComponent
      guard (try? safe(u)) != nil, valid(id), !live.contains(id), !other.contains(id),
        !own.contains(id), !pin.contains(id),
        let j = try? json(u), let record = j["record"] as? Obj, let it = record["identity"] as? Obj,
        it["cwd"] as? String == path
      else { continue }
      dead.insert(id)
    }
    self.home = home
    self.root = root
    self.logs = logs
    self.idx = idx
    self.key = k
    self.cache = cache
    self.original = original
    self.ids = [dead, all.intersection(ar), old, all]
  }
  func apply(_ mode: Int, dispose: (URL) throws -> Void) throws {
    try check(ids.indices.contains(mode))
    let selected = ids[mode]
    let current = try Scan(home: home)
    try check(current.original == original && current.ids[mode] == selected, "会话发生变化，请重新扫描。")
    try check(!selected.isEmpty)
    var d = try JSONSerialization.jsonObject(with: original) as! Obj
    var g = d["global"] as! Obj
    var t = d["tables"] as! Obj
    var ws = t["workspaces"] as! [String: Obj]
    var w = ws[key]!
    let needsWrite = mode != 0 || !selected.isDisjoint(with: g["archivedSessionIds"] as! [String])
    for name in ["archivedSessionIds", "pinnedSessionIds"] {
      g[name] = (g[name] as! [String]).filter { !selected.contains($0) }
    }
    w["sessionIds"] = (w["sessionIds"] as! [String]).filter { !selected.contains($0) }
    ws[key] = w
    t["workspaces"] = ws
    d["tables"] = t
    d["global"] = g
    let output = try JSONSerialization.data(
      withJSONObject: d, options: [.prettyPrinted, .withoutEscapingSlashes])
    let dst = root.appendingPathComponent("DSH-清理-" + String(UUID().uuidString.prefix(10)))
    try fm.createDirectory(
      at: dst, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    try original.write(to: dst.appendingPathComponent("workspace.json"))
    var moved = [(URL, URL)]()
    var written = false
    do {
      for id in selected {
        let folder = logs.appendingPathComponent(id)
        let file = cache.appendingPathComponent(id + ".json")
        var batch = [URL]()
        if mode != 0 { batch.append(folder) } else { try check(!exists(folder)) }
        if exists(file) {
          try safe(file)
          if let j = try? json(file), let record = j["record"] as? Obj,
            let it = record["identity"] as? Obj,
            let cwd = it["cwd"] as? String, cwd == w["path"] as? String
          {
            batch.append(file)
          } else if mode == 0 {
            throw Problem("缓存来源发生变化。")
          }
        } else if mode == 0 {
          throw Problem("缓存已移除。")
        }
        for f in batch {
          try safe(f)
          let dest = dst.appendingPathComponent(f.lastPathComponent)
          try fm.moveItem(at: f, to: dest)
          moved.append((f, dest))
        }
      }
      try check(try Data(contentsOf: idx) == original, "索引已变化，请重新打开工具。")
      if needsWrite {
        try output.write(to: idx, options: .atomic)
        written = true
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: idx.path)
      }
      try dispose(dst)
    } catch {
      var failed = false
      for (a, b) in moved.reversed() {
        do { try fm.moveItem(at: b, to: a) } catch { failed = true }
      }
      if written {
        do {
          try check(try Data(contentsOf: idx) == output)
          try original.write(to: idx, options: .atomic)
          try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: idx.path)
        } catch { failed = true }
      }
      if failed { throw Problem("部分文件未还原，请保留备份并检查 " + dst.path) }
      let backup = dst.appendingPathComponent("workspace.json")
      if (try? Data(contentsOf: backup)) == original { try? fm.removeItem(at: backup) }
      if (try? list(dst).isEmpty) == true { try? fm.removeItem(at: dst) }
      throw error
    }
  }
}
