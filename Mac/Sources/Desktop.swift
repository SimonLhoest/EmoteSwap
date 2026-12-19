import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct DesktopView: View {
  @ObservedObject var model: Model
  var body: some View {
    DesktopSurface(model: model, tools: $model.tools)
      .frame(minWidth: 870, minHeight: 600)
      .sheet(isPresented: $model.tools) {
        VStack(spacing: 0) {
          HStack {
            Spacer()
            Button("Done") { model.tools = false }.disabled(model.busy)
          }.padding()
          MainView(model: model)
        }.frame(width: 870, height: 720)
      }
      .sheet(
        item: Binding(
          get: { model.tools ? nil : model.sheet }, set: { if !model.tools { model.sheet = $0 } })
      ) {
        SheetView(model: model, sheet: $0).disabled(model.busy)
      }
  }
}

struct DesktopSurface: NSViewRepresentable {
  @ObservedObject var model: Model
  @Binding var tools: Bool
  func makeCoordinator() -> DesktopBridge { DesktopBridge(model) { tools = true } }
  func makeNSView(context: Context) -> WKWebView { context.coordinator.start() }
  func updateNSView(_ view: WKWebView, context: Context) {
    context.coordinator.schedule()
  }
  static func dismantleNSView(_ view: WKWebView, coordinator: DesktopBridge) {
    view.configuration.userContentController.removeScriptMessageHandler(forName: "emote")
    view.stopLoading()
  }
}

@MainActor
final class DesktopBridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
  let m: Model
  let tools: () -> Void
  private let token = UUID().uuidString
  private weak var browser: WKWebView?
  private var ready = false
  private var page = ""
  private var draft: (Data, Bool)?
  private var pending: String?
  private var scheduled = false
  private var queueIDs = [String]()
  private var reviewPictures = [String: String]()
  private var revision: String { m.subscription?.github?.hash ?? m.subscription?.index.seal?.hash ?? "" }
  init(_ model: Model, tools: @escaping () -> Void) {
    m = model
    self.tools = tools
  }

  func start() -> WKWebView {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.userContentController.add(self, name: "emote")
    let web = WKWebView(frame: .zero, configuration: config)
    browser = web
    web.navigationDelegate = self
    web.uiDelegate = self
    do {
      let root = Bundle.main.resourceURL!
      func read(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
      }
      let html = try read("app.html")
        .replacingOccurrences(of: "@@SCRIPT@@", with: read("app.js"))
        .replacingOccurrences(of: "@@TOKEN@@", with: token)
        .replacingOccurrences(
          of: "@@BRAND@@",
          with: Data(contentsOf: root.appendingPathComponent("brand.png")).base64EncodedString()
        )
        .replacingOccurrences(
          of: "@@CATALOG@@", with: read("Slots.json").replacingOccurrences(of: "<", with: "\\u003c")
        )
      page = html
      web.loadHTMLString(html, baseURL: nil)
    } catch { web.loadHTMLString("Missing interface files. Reinstall EmoteSwap.", baseURL: nil) }
    return web
  }
  func webView(
    _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    decisionHandler(
      action.targetFrame?.isMainFrame == true && action.request.url?.absoluteString == "about:blank"
        ? .allow : .cancel)
  }
  func webView(
    _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
    initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void
  ) {
    guard frame.isMainFrame, let window = webView.window else {
      completionHandler(nil)
      return
    }
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [
      .png, .jpeg, .gif, .webP, UTType(filenameExtension: "apng") ?? .png,
    ]
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.beginSheetModal(for: window) { answer in
      completionHandler(answer == .OK ? panel.urls : nil)
    }
  }
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    ready = false
    draft = nil
    pending = nil
    webView.loadHTMLString(page, baseURL: nil)
  }
  func send(_ type: String, _ text: String = "", _ extra: [String: Any] = [:]) {
    var event = extra
    event["Type"] = type
    event["Text"] = text
    browser?.callAsyncJavaScript(
      "window.EmoteReceive(event)", arguments: ["event": event], in: nil, in: .page,
      completionHandler: nil)
  }
  func schedule() {
    guard ready, !scheduled else { return }
    scheduled = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
      self?.scheduled = false
      self?.update()
    }
  }
  func update() {
    guard ready else { return }
    let index = m.subscription?.index
    let maps = inPickerOrder(index?.active ?? []).filter { catalogue[$0.id] != nil }
    let github = m.subscription?.github != nil
    let signed = m.libraryReady && (github || index?.seal != nil) && !m.syncProblem
    let files = m.inboxFiles.map(\.id)
    if files != queueIDs {
      queueIDs = files
      if m.publisher && m.suggestionsWritable && m.sheet != .inbox {
        DispatchQueue.main.async { [weak self] in
          guard let self else { return }
          m.loadReviews(page: m.reviewOffset)
        }
      }
    }
    let reviews = m.reviews.map { row -> [String: Any] in
      let doc = row.suggestion
      return [
        "ID": row.id, "Title": doc?.title ?? "Cannot verify this request",
        "Detail": doc?.subtitle ?? "Check the suggestions folder.",
        "Valid": doc != nil, "Art": doc?.kind == .artwork,
        "Warning": index.flatMap { doc?.conflict(in: $0) } ?? "",
        "Image": reviewPictures[row.id] ?? "",
      ]
    }
    let missingPreviews = m.reviews.filter { $0.picture != nil && reviewPictures[$0.id] == nil }
    reviewPictures = reviewPictures.filter { pair in m.reviews.contains { $0.id == pair.key } }
    for row in missingPreviews {
      reviewPictures[row.id] = ""
      images([row.id: row.picture!], play: false, review: true)
    }
    var v: [String: Any] = [
      "AppUpdate": signed ? (m.appRelease?.tag ?? "") : "",
      "GitHub": github,
      "Approved": github ? "GitHub · SimonLhoest/EmoteSwap" : m.libraryLease?.url.lastPathComponent ?? (index == nil ? "" : "Shared library"),
      "Publisher": index?.seal?.fingerprint ?? "", "Revision": revision,
      "Inbox": m.suggestionsLease?.url.lastPathComponent ?? "", "InboxNote": m.suggestionsNote,
      "Role": index == nil ? "macOS" : m.roleName, "Owner": m.publisher,
      "Pending": files.count, "Reviews": reviews, "Offset": m.reviewOffset,
      "Loading": m.loadingReviews,
      "Signed": signed, "Ready": signed && (m.publisher ? m.folderWritable : m.suggestionsWritable),
      "Stopped": !m.running, "Auto": m.subscription?.autoApply == true, "CanAuto": index != nil,
      "Restarting": m.restartRequest != nil,
      "InstallIssue": m.installationIssue,
      "Refreshing": m.refreshing,
      "Progress": min(100, max(0, Int(m.progress * 100))),
      "PendingInstall": m.installPending, "Busy": m.busy, "Status": m.status, "Connected": m.connected, "Backup": m.hasBackup,
      "Problem": m.syncProblem ? m.syncNote : "",
      "Notice": signed && m.installPending && m.connected && !m.busy && m.restartRequest == nil
        && m.installationIssue.isEmpty ? m.libraryHint : "",
      "Items": maps.map {
        ["Slot": $0.id, "Alias": $0.label, "Moving": $0.animate] as [String: Any]
      },
    ]
    if m.connected {
      let keys = Set(maps.map(\.id))
      let expected = Dictionary(uniqueKeysWithValues: maps.map { ($0.id, $0) })
      var coverage = [String: String]()
      var installed = 0
      var motion = 0
      var incomplete = 0
      var remaining = [String: Int]()
      let animated = Set(maps.filter(\.animate).map(\.id))
      for key in keys {
        let rows = m.rows[key] ?? []
        let edges = Set(rows.map { $0.shape.edge })
        if !edges.isEmpty {
          coverage[key] = edges.sorted().map(String.init).joined(separator: ", ")
        }
        let changed = rows.filter { row in
          guard let index, let map = expected[key] else { return false }
          return m.result.current(row.keyHash, map: map, owner: index.uuid, fullQuality: m.fullQuality)
        }
        let outstanding = max(rows.count - changed.count, m.fullQuality && m.prepareSizes
          ? m.result.missingVariants(rows, id: key) : 0)
        if outstanding > 0 { remaining[key] = outstanding }
        if rows.isEmpty || outstanding > 0 { incomplete += 1 }
        installed += changed.count
        if animated.contains(key) && changed.contains(where: { m.result.moving.contains($0.keyHash) }) { motion += 1 }
      }
      v["Result"] =
        [
          "Layout": "Teams cache", "Matched": coverage.count, "Available": keys.count,
          "Current": installed, "Motion": motion, "Coverage": coverage,
          "Missing": Array(keys.subtracting(coverage.keys)), "Incomplete": incomplete,
          "Remaining": remaining, "Skipped": m.result.skipped, "Locked": m.result.denied,
          "Summary":
            "\(incomplete) emoji with missing or original images · \(m.result.skipped) skipped · \(m.result.denied) unreadable",
        ] as [String: Any]
    }
    send("state", "", ["View": v])
    if let action = pending, !m.busy && !m.refreshing && m.restartRequest == nil {
      pending = nil
      send("done", action)
    }
  }

  func images(_ mappings: [String: Mapping], play: Bool, review: Bool = false) {
    let rev = revision
    Task { [weak self] in
      let output = await Task.detached(priority: .userInitiated) {
        mappings.compactMapValues { map -> String? in
          autoreleasepool {
            guard
              let data = try? Artwork(map.read(fullQuality: play)).portablePNG(
                animate: play && map.animate, edge: 96, frameLimit: 300)
            else { return nil }
            return "data:image/png;base64," + data.base64EncodedString()
          }
        }
      }.value
      guard let self, revision == rev else { return }
      if review {
        reviewPictures.merge(output) { _, new in new }
        schedule()
      } else {
        send("images", play ? "play" : "", ["Images": output, "Revision": rev])
      }
    }
  }
  func userContentController(
    _ controller: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    guard message.frameInfo.isMainFrame, message.webView === browser,
      let cmd = message.body as? [String: Any], cmd["Token"] as? String == token,
      let action = cmd["Action"] as? String
    else { return }
    func field(_ key: String) -> String { cmd[key] as? String ?? "" }
    let slot = field("Slot")
    let index = m.subscription?.index
    let current = field("Release") == revision
    func copy(_ s: String) {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(s, forType: .string)
      send("toast", "Copied")
    }
    switch action {
    case "open":
      ready = true
      pending = action
      update()
      return
    case "images":
      guard current, let names = cmd["Slots"] as? [String], names.count <= 24 else { return }
      let play = cmd["Animate"] as? Bool == true
      guard !play || names.count == 1 else { return }
      var batch = [String: Mapping]()
      for name in names { batch[name] = index?.items[name]?.mapping }
      images(batch, play: play)
      return
    case "copy":
      if let map = index?.items[slot]?.mapping {
        m.copy(map)
        send("toast", m.copied)
      }
      return
    case "discard":
      draft = nil
      return
    case "path":
      m.copyPath()
      send("toast", "Cache path copied")
      return
    case "copyReport":
      copy(m.diagnostic())
      return
    case "copyMissing":
      m.showShared = true
      m.copyTest(onlyMissing: true)
      send("toast", m.status)
      return
    case "reviews":
      if m.publisher { m.loadReviews(page: cmd["Offset"] as? Int ?? 0) }
      return
    case "tools":
      if !m.busy && m.restartRequest == nil { tools() }
      return
    case "manage":
      if !m.busy && m.restartRequest == nil { m.sheet = .library }
      return
    default: break
    }
    guard !m.busy, m.restartRequest == nil, pending == nil else {
      send("error", "Please wait for the current task.")
      send("done", action)
      return
    }
    pending = action
    defer { schedule() }
    switch action {
    case "getUpdate":
      guard current, m.libraryReady, !m.syncProblem, let release = m.appRelease, field("Code") == release.tag else {
        send("error","Update changed. Check again.")
        return
      }
      do {
        let path = try release.stage()
        NSWorkspace.shared.activateFileViewerSelecting([path])
        send("toast","Quit EmoteSwap, unzip the selected file and run Setup.")
      } catch { send("error","Could not prepare the update. Check local storage.") }
    case "refresh":
      m.nextReleaseCheck = .distantPast
      m.refreshLibrary()
      if m.publisher { m.loadReviews(page: m.reviewOffset) }
    case "github": m.refreshGitHub()
    case "connect": m.connectLibrary()
    case "inbox": m.chooseInbox()
    case "unlinkInbox": m.disconnectInbox()
    case "disconnect": m.disconnectLibrary()
    case "choose": m.choose()
    case "restartTeams":
      guard current, m.libraryReady, !m.refreshing, m.connected, m.running,
        m.restartRequest == nil, m.subscription?.autoApply == true, m.subscription?.github != nil
      else { send("error", "Check Teams setup and try again."); return }
      m.requestTeamsRestart()
    case "scan": if m.connected { m.scan() }
    case "auto": m.setAutomatic(cmd["Enabled"] as? Bool == true)
    case "apply", "restore":
      guard !m.running, m.connected, current,
        action == "restore" || (m.libraryReady && !m.refreshing && !m.syncProblem)
      else {
        send("error", "Check Teams and refresh the library first.")
        return
      }
      m.run(restore: action == "restore")
    case "picture":
      draft = nil
      guard field("Image").utf8.count <= 21_333_336, let data = Data(base64Encoded: field("Image")),
        data.count <= 16_000_000
      else {
        send("error", "Choose an image up to 16 MB.")
        return
      }
      let animate = cmd["Animate"] as? Bool == true
      m.busy = true
      m.status = "Preparing preview…"
      Task {
        do {
          let png = try await Task.detached {
            try Artwork(data).portablePNG(animate: animate, edge: 128, frameLimit: 300)
          }.value
          draft = (data, animate)
          send("draft", "data:image/png;base64," + png.base64EncodedString())
        } catch { send("error", error.localizedDescription) }
        m.busy = false
        schedule()
      }
    case "suggest":
      guard current, let index, m.canPropose, catalogue[slot] != nil else {
        send("error", "Refresh and check the latest assignments.")
        return
      }
      do {
        let edit: RequestedEdit
        let alias = field("Alias").trimmingCharacters(in: .whitespacesAndNewlines)
        switch field("Kind") {
        case "artwork":
          guard let draft else {
            send("error", "Select an image first.")
            return
          }
          edit = .artwork(try Mapping.store(slot, alias, draft.0, draft.1))
        case "rename": edit = .rename(slot, alias)
        case "remove": edit = .remove(slot)
        case "move": edit = .move(slot, field("Dest"))
        default: return
        }
        m.sendEdit(edit, expected: index) { [weak self] in self?.send("submitted") }
      } catch { send("error", error.localizedDescription) }
    case "approve", "decline", "redirect":
      guard current, m.publisher, m.canPropose, m.suggestionsWritable,
        let row = m.reviews.first(where: { $0.id == field("ID") }), m.inboxFiles.contains(row.file)
      else {
        send("error", "Refresh the inbox before reviewing.")
        return
      }
      m.showShared = true
      if action == "redirect" {
        m.beginChoosing(.redirect, alternate: row)
      } else {
        m.decide(row, approve: action == "approve")
      }
    default: send("error", "Unknown request.")
    }
  }
}
