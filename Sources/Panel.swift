import AppKit
import SwiftUI

let names = ["清理无效缓存", "删除已归档会话", "删除 30 天未更新的会话", "清空默认工作区的会话"]
let details = [
  "仅清理没有原始记录和工作区引用的缓存及其归档标记", "仅处理默认工作区中已归档的会话", "按会话日志最后修改时间计算，保留置顶会话", "包括已归档和置顶会话，保留项目文件",
]
class Store: ObservableObject {
  @Published var mode = 0
  @Published var scan: Scan?
  @Published var note = ""
  @Published var busy = false
}
struct Panel: View {
  @StateObject private var store = Store()
  var mode: Int {
    get { store.mode }
    nonmutating set { store.mode = newValue }
  }
  var scan: Scan? {
    get { store.scan }
    nonmutating set { store.scan = newValue }
  }
  var note: String {
    get { store.note }
    nonmutating set { store.note = newValue }
  }
  var busy: Bool {
    get { store.busy }
    nonmutating set { store.busy = newValue }
  }
  var count: Int { scan?.ids[mode].count ?? 0 }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("默认工作区").font(.headline)
        Spacer()
        Button {
          refresh()
        } label: {
          Image(systemName: "arrow.clockwise")
        }.buttonStyle(.borderless).help("重新扫描").accessibilityLabel("重新扫描").disabled(busy)
      }
      VStack(spacing: 0) {
        ForEach(0..<4, id: \.self) { i in
          Button {
            mode = i
            note = ""
          } label: {
            HStack(spacing: 10) {
              Image(systemName: mode == i ? "largecircle.fill.circle" : "circle").foregroundStyle(
                mode == i ? Color.accentColor : Color.secondary)
              Text(["无效缓存", "已归档会话", "30 天未更新（保留置顶）", "全部会话（含置顶）"][i])
              Spacer()
              Text("\(scan?.ids[i].count ?? 0)").monospacedDigit().foregroundStyle(.secondary)
            }.padding(.horizontal, 12).frame(height: 36).contentShape(Rectangle()).background(
              mode == i ? Color.accentColor.opacity(0.10) : Color.clear)
          }.buttonStyle(.plain).disabled(busy).help(details[i])
          if i < 3 { Divider().padding(.leading, 36) }
        }
      }.background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .clipShape(RoundedRectangle(cornerRadius: 10)).overlay(
          RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
      Text(note.isEmpty ? "清理会重启正在运行的 DSH，请先结束任务。\n文件移至废纸篓，保留记忆中枢和项目文件。" : note).font(.callout)
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(
          minHeight: 34, alignment: .leading
        ).textSelection(.enabled)
      HStack {
        Spacer()
        Button("关闭") { NSApp.terminate(nil) }.disabled(busy).keyboardShortcut(.cancelAction)
        Button(
          busy ? "清理中…" : count == 0 ? "无需清理" : mode == 0 ? "清理缓存（\(count)）" : "移到废纸篓（\(count)）"
        ) { run() }.buttonStyle(.borderedProminent).tint(mode == 0 ? Color.accentColor : Color.red)
          .disabled(count == 0 || busy)
      }
    }.padding(18).frame(width: 370).onAppear {
      refresh()
      NSApp.activate(ignoringOtherApps: true)
    }
  }
  func refresh() {
    do {
      scan = try Scan(home: fm.homeDirectoryForCurrentUser)
      note = ""
    } catch {
      scan = nil
      note = error.localizedDescription
    }
  }
  func run() {
    guard let before = scan, count > 0 else { return }
    let choice = mode
    let target = before.ids[mode]
    if mode != 0 {
      let a = NSAlert()
      a.alertStyle = .warning
      a.messageText = names[mode] + "？"
      a.informativeText = "将移走 \(count) 条会话及对应缓存。\n" + details[mode] + "。请确认 DSH 没有正在执行的任务。"
      a.addButton(withTitle: "取消")
      a.addButton(withTitle: "移到废纸篓")
      a.buttons[0].keyEquivalent = "\r"
      a.buttons[1].hasDestructiveAction = true
      guard a.runModal() == .alertSecondButtonReturn else { return }
    }
    busy = true
    note = "正在核对会话，请稍候…"
    Task { @MainActor in
      let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.deepseek.dsh")
      let url = apps.first?.bundleURL
      var message = ""
      do {
        for app in apps { try check(app.terminate(), "无法正常退出 DSH，请手动退出后重试。") }
        for _ in 0..<80 {
          if apps.allSatisfy({ $0.isTerminated }) { break }
          try await Task.sleep(nanoseconds: 200_000_000)
        }
        try check(
          NSRunningApplication.runningApplications(withBundleIdentifier: "com.deepseek.dsh")
            .isEmpty, "DSH 仍在运行，未清理。")
        let fresh = try Scan(home: fm.homeDirectoryForCurrentUser)
        try check(fresh.ids[choice] == target, "会话列表有变化，已重新扫描，请再次确认。")
        var folder = ""
        try fresh.apply(choice) { src in
          var end: NSURL?
          try fm.trashItem(at: src, resultingItemURL: &end)
          folder = end?.lastPathComponent ?? src.lastPathComponent
        }
        message = "已清理 \(target.count) 项。原文件及索引备份位于废纸篓。\n" + folder
      } catch { message = error.localizedDescription }
      if let url, apps.allSatisfy({ $0.isTerminated }) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        do {
          _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        } catch { message += " 请手动打开 DSH。" }
      }
      refresh()
      note = message
      busy = false
    }
  }
}
@main struct Cleaner: App {
  var body: some Scene {
    Window("DSH 清理助手", id: "main") { Panel() }.windowResizability(.contentSize)
  }
}
