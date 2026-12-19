import Foundation

@main struct Test {
  static func main() throws {
    for mode in 0...12 {
      let home = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
        "DSH-Test-" + UUID().uuidString)
      try fm.createDirectory(at: home, withIntermediateDirectories: false)
      defer { try? fm.removeItem(at: home) }
      let root = home.appendingPathComponent(".dsh")
      let path = home.path + "/Documents/deepseek-harness/default-workspace"
      let cache = root.appendingPathComponent("storages/session_projcache/sessions")
      let logs = root.appendingPathComponent(
        "sessions/-" + path.replacingOccurrences(of: "/", with: "-") + "--")
      let ids = (0...5).map { _ in "session-" + UUID().uuidString }
      try fm.createDirectory(at: cache, withIntermediateDirectories: true)
      let db: Obj = [
        "unit": ["version": 2, "name": "workspace"],
        "global": [
          "defaultWorkspaceId": "a", "archivedSessionIds": [ids[0], ids[3], ids[4]],
          "pinnedSessionIds": [ids[2]],
        ],
        "tables": [
          "workspaces": [
            "a": ["path": path, "sessionIds": Array(ids.prefix(3))], "b": ["sessionIds": [ids[4]]],
          ]
        ],
      ]
      try JSONSerialization.data(withJSONObject: db).write(
        to: root.appendingPathComponent("storages/workspace.json"))
      for i in ids.indices {
        try JSONSerialization.data(withJSONObject: [
          "record": ["identity": ["cwd": i < 4 ? path : "memory"]]
        ]).write(to: cache.appendingPathComponent(ids[i] + ".json"))
        if i < 3 {
          let f = logs.appendingPathComponent(ids[i])
          try fm.createDirectory(at: f, withIntermediateDirectories: true)
          let log = f.appendingPathComponent("session.v4.jsonl.zstd")
          try Data().write(to: log)
          if i > 0 {
            try fm.setAttributes(
              [.modificationDate: Date(timeIntervalSinceNow: -40 * 86400)], ofItemAtPath: log.path)
          }
        }
      }
      let scan = try Scan(home: home)
      precondition(scan.ids == [[ids[3]], [ids[0]], [ids[1]], Set(ids.prefix(3))])
      let idx = root.appendingPathComponent("storages/workspace.json")
      func expectStop(_ f: () throws -> Void) {
        do {
          try f()
          fatalError("not blocked")
        } catch {}
      }
      func verify(_ b: Bool) { precondition(b) }
      switch mode {
      case 5:
        try fm.moveItem(at: cache, to: home.appendingPathComponent("saved"))
        try verify(Scan(home: home).ids[0].isEmpty)
        try verify(Scan(home: home).ids[3].count == 3)
      case 6:
        try Data("{}".utf8).write(to: idx)
        expectStop { _ = try Scan(home: home) }
      case 7:
        try fm.setAttributes(
          [.modificationDate: Date()],
          ofItemAtPath: logs.appendingPathComponent(ids[1] + "/session.v4.jsonl.zstd").path)
        expectStop { try scan.apply(2) { _ in fatalError() } }
        try verify(Scan(home: home).ids[3].count == 3)
      case 8:
        try Data("{}".utf8).write(to: cache.appendingPathComponent(ids[3] + ".json"))
        try verify(Scan(home: home).ids[0].isEmpty)
      case 9:
        let f = logs.appendingPathComponent(ids[0])
        let t = home.appendingPathComponent("protected")
        try fm.moveItem(at: f, to: t)
        try fm.createSymbolicLink(at: f, withDestinationURL: t)
        expectStop { _ = try Scan(home: home) }
      case 10:
        try fm.createDirectory(
          at: logs.appendingPathComponent(ids[3]), withIntermediateDirectories: true)
        expectStop { try scan.apply(0) { _ in fatalError() } }
      case 11:
        try scan.apply(3) { try fm.moveItem(at: $0, to: home.appendingPathComponent("trash")) }
        let after = try Scan(home: home)
        expectStop { try after.apply(3) { _ in fatalError() } }
        let g = try json(idx)["global"] as! Obj
        verify(
          (g["pinnedSessionIds"] as! [String]).isEmpty
            && (g["archivedSessionIds"] as! [String]) == [ids[3], ids[4]])
      case 12:
        try fm.createDirectory(
          at: root.appendingPathComponent("sessions/another/" + ids[0]),
          withIntermediateDirectories: true)
        try verify(Scan(home: home).ids[1].isEmpty)
      case 4:
        do {
          try scan.apply(3) { _ in throw Problem("test") }
          fatalError()
        } catch {}
        let after = try Scan(home: home)
        precondition(after.ids == scan.ids)
        try verify(Data(contentsOf: idx) == scan.original)
        try verify(list(root).count == 2)
      default:
        try scan.apply(mode) {
          try fm.moveItem(at: $0, to: home.appendingPathComponent("test-trash"))
        }
        let after = try Scan(home: home)
        precondition(
          after.ids[mode].isEmpty && after.ids[3] == scan.ids[3].subtracting(scan.ids[mode]))
      }
      if mode == 5 {
        print("PASS", mode)
        continue
      }
      for i in [4, 5] { precondition(exists(cache.appendingPathComponent(ids[i] + ".json"))) }
      print("PASS", mode)
    }
  }
}
