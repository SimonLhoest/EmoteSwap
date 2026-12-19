import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum Sheet: String, Identifiable {
  case slots, report, guide, library, reassign, inbox, redirect
  var id: String { rawValue }
}
@MainActor final class Model: ObservableObject {
  @Published var appRelease: AppRelease?
  var checkingRelease = false
  var nextReleaseCheck = Date.distantPast
  func checkRelease() {
    if subscription?.github != nil {
      guard !checkingRelease, Date() >= nextReleaseCheck else {return}
      let serial = connectionSerial
      checkingRelease = true
      nextReleaseCheck = Date().addingTimeInterval(3600)
      Task {
        defer {checkingRelease = false}
        do {
          let offer = try await AppRelease.github()
          if serial == connectionSerial, subscription?.github != nil {appRelease = offer}
        } catch { nextReleaseCheck = Date().addingTimeInterval(300) }
      }
      return
    }
    guard !checkingRelease, let lease = libraryLease, subscription?.index.seal != nil else { return }
    let serial = connectionSerial
    checkingRelease = true
    Task {
      defer { checkingRelease = false }
      let update = await Task.detached(priority:.utility) {
        try? AppRelease.check(lease.url)
      }.value
      guard serial == connectionSerial else { return }
      if appRelease?.hash != update?.hash || appRelease?.tag != update?.tag { appRelease = update }
    }
  }
  @Published var subscription: Subscription?
  @Published var tools = false
  @Published var showShared = false
  @Published var listQuery = ""
  @Published var refreshing = false
  @Published var syncNote = "Choose a synced folder once to follow a library."
  @Published var checkTime: Date?
  @Published var installPending = false
  @Published var installationIssue = ""
  func reconcileGitHubInstall() {
    guard let sub = subscription, sub.github != nil, sub.autoApply, connected,
      result.inspected > 0 else { return }
    installPending = !result.isInstalled(sub.index, fullQuality: fullQuality, prepareSizes: prepareSizes)
    if !installPending { installationIssue = "" }
  }
  @Published var restartRequest: URL?
  var restartTimeout: Date = .distantPast
  @Published var libraryReady = false
  @Published var syncProblem = false
  var pendingAbsences = Set<String>()
  var removedSamples = Set<String>()
  @Published var publisher = false
  @Published var folderWritable = false
  @Published var suggestionsWritable = false
  @Published var suggestionsNote = ""
  var suggestionsLease: FolderLease?
  @Published var inboxFiles = [SuggestionFile]()
  @Published var reviews = [ReviewItem]()
  @Published var reviewOffset = 0
  @Published var loadingReviews = false
  @Published var moving: Mapping?
  var redirectReview: ReviewItem?
  var selectingFrom: ShelfIndex?
  var canPropose: Bool {
    libraryReady && !refreshing && !busy && subscription?.index.seal != nil
      && (publisher ? folderWritable : suggestionsWritable)
  }
  var sharedAction: String { publisher ? "Publish" : "Submit suggestion" }
  var libraryLease: FolderLease?
  var cacheLease: FolderLease?
  var nextCheck = Date.distantPast
  var installAfter = Date.distantPast
  var connectionSerial = 0
  var modalAction = false
  var personalAndShared: [Mapping] { subscription?.index.merged(with: maps) ?? maps }
  var displayedMaps: [Mapping] {
    showShared ? inPickerOrder(subscription?.index.active ?? []) : maps
  }
  var visibleMaps: [Mapping] {
    let query = listQuery.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " :"))
    if query.isEmpty { return displayedMaps }
    return displayedMaps.filter {
      $0.label.contains(query) || $0.id.contains(query)
        || slotTitle($0.id).lowercased().contains(query) || $0.glyph == query
    }
  }
  var sharedMode: Bool { showShared && subscription != nil }
  var sharedCount: Int { subscription?.index.items.values.filter { $0.mapping != nil }.count ?? 0 }
  var missingGlyphs: [String] {
    guard connected else { return [] }
    return displayedMaps.filter { rows[$0.id] == nil }.compactMap(\.glyph)
  }
  @Published var maps = [Mapping]()
  @Published var search = ""
  @Published var slotGroup = ""
  @Published var aliasFilter = ""
  @Published var copied = ""
  @Published var animatedOnly = false
  @Published var cachedOnly = true
  @Published var suggestedOnly = false
  var filteredNames: [String] {
    let known = namesInGroup[slotGroup] ?? teamsOrder
    let all =
      known + (sharedMode || !slotGroup.isEmpty ? [] : names.filter { catalogue[$0] == nil })
    let cached = Set(names)
    let needle = search.lowercased().filter { !" :_-()".contains($0) }
    return all.filter { name in
      if cachedOnly && !cached.contains(name) { return false }
      if suggestedOnly && !suggestions.contains(name) { return false }
      let used = subscription?.index.items[name]?.mapping
      if sharedMode {
        guard catalogue[name] != nil else { return false }
        if sheet == .reassign {
          if moving?.id == name { return false }
        } else if used != nil {
          return false
        }
      }
      if animatedOnly && (catalogue[name]?.frames ?? 1) < 2 { return false }
      return needle.isEmpty || name.filter { !"_-".contains($0) }.contains(needle)
        || slotTitle(name).lowercased().filter { !" :_-()".contains($0) }.contains(needle)
        || characters[name] == needle
        || (sheet == .reassign
          && used?.label.filter { !"_-".contains($0) }.contains(needle) == true)
    }
  }
  var filteredMaps: [Mapping] {
    let term = aliasFilter.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " :"))
    let all = personalAndShared
    if term.isEmpty { return all }
    return all.filter {
      $0.label.contains(term) || $0.id.contains(term)
        || slotTitle($0.id).lowercased().contains(term) || $0.glyph == term
    }.sorted {
      $0.label == term && $1.label != term
    }
  }
  @Published var result = Results()
  @Published var running = teamsRunning()
  @Published var status = "Scan the folder to find images Teams has already downloaded."
  @Published var busy = false
  @Published var progress = 0.0
  @Published var connected = false
  @Published var sheet: Sheet?
  @Published var report = ""
  @Published var lastUpdate = ""
  @Published var hasBackup = false
  @Published var shortcutEnabled = false
  @Published var fullQuality = !UserDefaults.standard.bool(forKey: "PreferCompactImages")
  @Published var prepareSizes = !UserDefaults.standard.bool(forKey: "ExistingSizesOnly")
  func setPrepareSizes(_ enabled: Bool) {
    guard !busy, prepareSizes != enabled else { return }
    prepareSizes = enabled
    #if !EMOTESWAP_TEST
      UserDefaults.standard.set(!enabled, forKey: "ExistingSizesOnly")
    #endif
    if subscription?.autoApply == true {
      installPending = true
      installAfter = Date().addingTimeInterval(2)
    }
    status =
      enabled
      ? "All supported sizes will be prepared on the next install."
      : "Only existing sizes will be updated."
  }
  func setQuality(_ enabled: Bool) {
    guard !busy, fullQuality != enabled else { return }
    fullQuality = enabled
    #if !EMOTESWAP_TEST
      UserDefaults.standard.set(!enabled, forKey: "PreferCompactImages")
    #endif
    if subscription?.autoApply == true {
      installPending = true
      installAfter = Date().addingTimeInterval(2)
    }
    status = (enabled ? "Full color" : "Compact") + " selected for the next install."
  }
  private lazy var shortcut = PickerShortcut(self)
  func toggleShortcut(_ enabled: Bool) {
    shortcutEnabled = enabled
    #if !EMOTESWAP_TEST
      UserDefaults.standard.set(enabled, forKey: PickerShortcut.preference)
      shortcut.setEnabled(enabled)
    #endif
  }
  var folder = teamsCache
  var rows = [String: [Candidate]]()
  var names = [String]()
  var timer: Timer?
  var originals = [String: NSImage]()
  var previews = [String: NSImage]()
  func preview(_ m: Mapping) -> NSImage? {
    let key = m.motion ?? m.asset
    if let pic = previews[key] { return pic }
    guard let data = try? m.read(fullQuality: true), let pic = NSImage(data: data) else {
      return nil
    }
    previews[key] = pic
    return pic
  }
  init() {
    do {
      if fm.fileExists(atPath: mappingFile.path) {
        let saved = try JSONDecoder().decode([Mapping].self, from: Data(contentsOf: mappingFile))
        guard saved.allSatisfy({ $0.valid }), Set(saved.map { $0.id }).count == saved.count,
          saved.count <= 40
        else { throw SwapError.message("Pack data could not be verified.") }
        maps = saved
      } else {
        try save()
      }
      hasBackup = fm.fileExists(atPath: archive.appendingPathComponent("receipts.json").path)
    } catch { status = error.localizedDescription }
    #if !EMOTESWAP_TEST
      if UserDefaults.standard.bool(forKey: PickerShortcut.preference) { toggleShortcut(true) }
      loadSubscription()
    #endif
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        let current = teamsRunning()
        let closed = self.running && !current
        if self.running != current {
          self.running = current
          if closed, self.connected, !self.busy, self.subscription?.autoApply != true {
            self.scan(interactive: false)
          }
        }
        if self.restartRequest != nil && current && !self.busy && Date() >= self.restartTimeout {
          self.restartRequest = nil
          self.status = "Teams is still running. Quit it with ⌘Q when you’re ready."
        }
        self.syncTick(teamsJustClosed: closed)
      }
    }
  }
  func save() throws {
    try fm.createDirectory(at: home, withIntermediateDirectories: true)
    try JSONEncoder().encode(maps).write(to: mappingFile, options: .atomic)
  }
  func message(_ s: String) {
    let a = NSAlert()
    a.messageText = "EmoteSwap"
    a.informativeText = s
    a.runModal()
  }
  func confirm(_ title: String, _ s: String, _ action: String) -> Bool {
    let a = NSAlert()
    a.messageText = title
    a.informativeText = s
    a.addButton(withTitle: action)
    a.addButton(withTitle: "Cancel")
    return a.runModal() == .alertFirstButtonReturn
  }
  func choose() {
    guard !busy else { return }
    modalAction = true
    defer { modalAction = false }
    let panel = NSOpenPanel()
    panel.title = "Connect the Teams emoji cache"
    panel.message =
      subscription?.autoApply == true
      ? "Click Connect Cache to allow EmoteSwap to update Teams emoji images. This folder is remembered on this Mac."
      : "Connect the Cache folder to scan the Teams emoji images. Open the disclosure arrow if you need the exact path."
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.prompt = "Connect Cache"
    let field = NSHostingView(
      rootView: VStack(alignment: .leading, spacing: 9) {
        Text(teamsCache.path + "/").font(.system(.caption, design: .monospaced)).textSelection(
          .enabled
        )
        .fixedSize(horizontal: false, vertical: true)
        HStack {
          Button("Copy path") { self.copyPath() }
          Text("Then press ⇧⌘G, paste with ⌘V and press Return.").foregroundStyle(.secondary)
        }
      }.frame(width: 530, alignment: .leading).padding(6))
    field.frame = NSRect(origin: .zero, size: field.fittingSize)
    panel.accessoryView = field
    panel.isAccessoryViewDisclosed = false
    panel.directoryURL = teamsCache
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      _ = try Cache.validateFolder(url)
      folder = url
      cacheLease = FolderLease(url)
      rememberCache()
      scan()
    } catch {
      if confirm(
        "Choose the Teams Cache folder",
        "Click Copy Path, then press ⇧⌘G in the chooser, paste with ⌘V and press Return.",
        "Copy Path and Retry")
      {
        copyPath()
        choose()
      }
    }
  }
  func copyPath() {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(teamsCache.path + "/", forType: .string)
  }
  func copy(_ m: Mapping) {
    let s = m.glyph ?? "(" + m.id + ")"
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
    copied = "Copied " + s + " for " + m.label
    status =
      copied
      + (catalogue[m.id]?.shared == true
        ? ". Shared character. Choose by name in Teams to target this slot."
        : ". Paste into a chat to try it.")
  }
  func copyTest(onlyMissing: Bool = false) {
    let list = onlyMissing ? missingGlyphs : displayedMaps.compactMap { $0.glyph }
    guard !list.isEmpty else {
      message(
        "These choices have no known Unicode character. Select them in the Teams picker by name.")
      return
    }
    NSPasteboard.general.clearContents()
    let batch = list.prefix(40)
    NSPasteboard.general.setString(batch.joined(separator: " "), forType: .string)
    status =
      "Copied \(batch.count)" + (list.count > batch.count ? " of \(list.count)" : "")
      + " emoji. Paste into a Teams self-chat draft to load the images."
  }
  func show(_ text: String) {
    report = text
    sheet = .report
    try? text.write(
      to: home.appendingPathComponent("Last check.txt"), atomically: true, encoding: .utf8)
  }
  func sizes(_ name: String) -> String {
    let edges = Set((rows[name] ?? []).map { $0.shape.edge }).sorted().map { String($0) }
    return !connected
      ? "Awaiting scan" : edges.isEmpty ? "Not cached yet" : edges.joined(separator: " · ") + " px"
  }
  func localStatus(_ name: String) -> String {
    guard connected, let sizes = rows[name], !sizes.isEmpty else { return "" }
    let count = sizes.filter { result.altered.contains($0.keyHash) }.count
    return count == 0 ? "Original" : "\(count)/\(sizes.count) local"
  }
  func diagnostic() -> String {
    let formats = result.formats.keys.sorted().map { "\($0) \(result.formats[$0]!)" }.joined(
      separator: " · ")
    var sections = [String]()
    if !personalAndShared.isEmpty {
      let pack = personalAndShared.map { $0.id + "   " + sizes($0.id) + "   " + localStatus($0.id) }
        .joined(
          separator: "\n")
      sections.append("Your pack\n" + pack)
    }
    if !lastUpdate.isEmpty { sections.append("Last action · " + lastUpdate) }
    if !result.coverage.isEmpty {
      var detail = [String]()
      for slot in result.coverage.keys.sorted() {
        let rows = result.coverage[slot, default: []].sorted()
        detail.append(slot + "\n" + rows.joined(separator: "\n"))
      }
      sections.append("Available sizes for current selections\n" + detail.joined(separator: "\n"))
    }
    sections.append(
      "Entire cache, including other emoji\n" + result.summary
        + (formats.isEmpty ? "" : "\n" + formats))
    return sections.joined(separator: "\n\n")
  }
  func scan(interactive: Bool = true) {
    guard !busy else { return }
    busy = true
    progress = 0
    status = "Looking for standard emoji images…"
    let dir = folder
    let observing = Set(personalAndShared.map(\.id))
    Task { [self] in
      do {
        let found = try await Task.detached(priority: .userInitiated) { [weak self] in
          try Cache.scan(folder: dir, observing: observing) { [weak self] i, n in
            DispatchQueue.main.async { [weak self] in self?.progress = Double(i) / Double(max(1, n))
            }
          }
        }.value
        result = found
        names = found.names
        rows = Dictionary(grouping: found.candidates, by: { $0.slot.name })
        originals.removeAll()
        connected = true
        status = "Found \(names.count) emoji and \(found.candidates.count) PNGs."
        if found.inspected == 0 || found.candidates.isEmpty {
          installationIssue = SharedInstall.EmptyCache().localizedDescription
          status = installationIssue
          installPending = false
        } else {
          installationIssue = ""
          reconcileGitHubInstall()
        }
        try? diagnostic().write(
          to: home.appendingPathComponent("Last check.txt"), atomically: true, encoding: .utf8)
      } catch {
        connected = false
        status = "Allow the Cache folder and try again."
        if interactive { message(error.localizedDescription) }
      }
      busy = false
      progress = 0
    }
  }
  func run(restore: Bool, only: String? = nil) {
    guard !busy, connected else { return }
    guard !teamsRunning() else {
      message("Quit Teams completely with ⌘Q and wait a few seconds first.")
      return
    }
    let pack = maps
    let shared = subscription?.index
    let vivid = fullQuality
    let fill = prepareSizes
    let demos = removedSamples.subtracting(maps.map(\.id))
    if !restore, shared != nil, subscription?.github == nil {
      guard libraryReady, !refreshing, let source = sharedFolder, let shared else {
        message("Wait for the shared library to finish syncing.")
        return
      }
      do { try source.requireCurrent(shared) } catch {
        message(error.localizedDescription)
        return
      }
    }
    if !restore, subscription?.github != nil, (!libraryReady || refreshing || syncProblem) {
      message("Wait for a complete GitHub sync before installing.")
      return
    }
    let matches = personalAndShared.filter { rows[$0.id] != nil }
    if !restore && matches.isEmpty && !(vivid && fill && !result.candidates.isEmpty) && (shared == nil || !hasBackup) {
      message("Insert one standard smiley in a Teams draft, clear it and scan again.")
      return
    }
    let restoreNote =
      only.map { "Restore the saved images for " + $0 + " only. Your pack stays available." }
      ?? "Restore all previously replaced emoji that still match your local backups. Your pack stays available."
    var note =
      restore
      ? restoreNote
      : "The selected emoji and any removed library slots will be updated. This affects local appearances across chats, including old messages and any cached skin tones. The original images are backed up. Keep Teams closed until the update finishes."
    if restore, subscription?.autoApply == true {
      note += " Automatic installation will pause until you turn it back on."
    }
    if !restore && vivid {
      note += " Full color uses more space. Use EmoteSwap 2.2 or later to restore."
    }
    if !restore && vivid && fill {
      note += " EmoteSwap will prepare unseen emoji and missing sizes using the local Teams emoji cache."
    }
    if !restore, let shared {
      note +=
        " This includes shared emoji and restores removed images previously installed by this library."
      if !shared.active.isEmpty { note += " Shared slots take priority over your personal pack." }
    }
    guard
      confirm(
        restore ? "Restore original emoji?" : "Apply \(personalAndShared.count) local replacements?", note,
        restore ? "Restore" : "Apply")
    else { return }
    if restore, subscription?.autoApply == true {
      setAutomatic(false)
      guard subscription?.autoApply != true else { return }
    }
    let slots = result.candidates.filter { only == nil || $0.slot.name == only }
    let dir = folder
    busy = true
    progress = 0
    status = restore ? "Restoring original PNGs…" : "Fitting your artwork into the cached sizes…"
    Task { [self] in
      do {
        let (outcome, updated) = try await Task.detached(priority: .userInitiated) { [weak self] in
          let progressHandler: (Int, Int) -> Void = {
            [weak self] i, n in
            DispatchQueue.main.async { [weak self] in self?.progress = Double(i) / Double(max(1, n))
            }
          }
          let outcome =
            try restore
            ? change(folder: dir, slots: slots, maps: [], restore: true, progress: progressHandler)
            : installPack(
              folder: dir, slots: slots, personal: pack, shared: shared,
              removedSamples: demos, fullQuality: vivid, prepareSizes: fill,
              progress: progressHandler
            )
          return (
            outcome,
            try? Cache.scan(
              folder: dir,
              observing: Set((shared?.merged(with: pack) ?? pack).map(\.id)).union(demos))
          )
        }.value
        if let found = updated {
          rows = Dictionary(grouping: found.candidates, by: { $0.slot.name })
          result = found
          names = found.names
        } else {
          connected = false
        }
        lastUpdate = (restore ? "Restore" : "Apply") + "\n" + outcome.summary
        if !restore, shared == subscription?.index { installPending = false }
        hasBackup = fm.fileExists(atPath: archive.appendingPathComponent("receipts.json").path)
        status =
          "\(outcome.changed) updated · \(outcome.identical) unchanged · \(outcome.skipped.count) skipped"
        originals.removeAll()
        show(diagnostic())
      } catch {
        status = error.localizedDescription
        message(status)
      }
      busy = false
      progress = 0
    }
  }
  func picture(_ id: String) -> NSImage? {
    if let img = originals[id] { return img }
    guard
      let c = rows[id]?.filter({ $0.shape.frames == 1 }).min(by: { $0.shape.edge < $1.shape.edge }),
      let e = try? verifiedRead(c), let img = NSImage(data: e.png)
    else { return nil }
    originals[id] = img
    return img
  }
  func changePicture(_ id: String) {
    if sharedMode {
      if sheet == .reassign {
        confirmMove(id)
        return
      }
      if sheet == .redirect {
        approveElsewhere(id)
        return
      }
      pickForLibrary(id)
      return
    }
    if maps.count >= 40 && !maps.contains(where: { $0.id == id }) {
      message("Choose up to 40 slots in a pack.")
      return
    }
    let panel = NSOpenPanel()
    panel.title = "Choose a replacement for " + pickerLabel(id)
    panel.allowedContentTypes = [.png, .jpeg, .gif, .webP, .heic]
    panel.canChooseFiles = true
    panel.message =
      "Choose a local image up to 16 MB. Its filename becomes your local alias. Small square images work best."
    guard panel.runModal() == .OK, let file = panel.url else { return }
    do {
      let bytes = try safeFile(file, 16_000_000)
      let map = try Mapping.store(id, file.deletingPathExtension().lastPathComponent, bytes)
      if let i = maps.firstIndex(where: { $0.id == id }) { maps[i] = map } else { maps.append(map) }
      try save()
      status = "Pack saved locally. Apply it with Teams closed."
      sheet = nil
    } catch { message(error.localizedDescription) }
  }
  func rename(_ m: Mapping) {
    let a = NSAlert()
    a.messageText = "Local alias for " + pickerLabel(m.id)
    a.informativeText = "This is the name inside EmoteSwap. Teams keeps the standard name."
    let field = NSTextField(string: m.label)
    field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
    a.accessoryView = field
    a.addButton(withTitle: "Save")
    a.addButton(withTitle: "Cancel")
    a.window.initialFirstResponder = field
    guard a.runModal() == .alertFirstButtonReturn else { return }
    let text = field.stringValue.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    guard Mapping.usable(text) else {
      message("Use letters a–z, digits, hyphens or underscores.")
      return
    }
    if let i = maps.firstIndex(of: m) {
      maps[i].alias = text
      persist()
    }
  }
  func persist() { do { try save() } catch { message(error.localizedDescription) } }
  func remove(_ m: Mapping) {
    if confirm(
      "Remove " + m.label + " from this pack?",
      "This changes the pack only. Use Restore originals, then Apply to undo any previously applied images for removed slots.",
      "Remove")
    {
      maps.removeAll { $0.id == m.id }
      persist()
    }
  }
  func safeFile(_ u: URL, _ limit: Int) throws -> Data {
    let attrs = try u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
    guard attrs.isRegularFile == true, let s = attrs.fileSize, s <= limit else {
      throw SwapError.message("File too large or unreadable.")
    }
    return try Data(contentsOf: u)
  }
  func share() {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "My emoji pack.json"
    panel.allowedContentTypes = [.json]
    panel.message =
      "Includes names, aliases and fresh 160-pixel PNGs made from your artwork. Animations use up to 72 frames. Your original files, camera metadata and Teams cache stay private."
    if panel.runModal() == .OK, let url = panel.url {
      let pack = maps
      busy = true
      progress = 0
      status = "Preparing images for sharing…"
      Task { [self] in
        defer { busy = false }
        do {
          let data = try await Task.detached(priority: .userInitiated) { try makeSharePack(pack) }
            .value
          try data.write(to: url, options: .atomic)
          status = "Exported \(pack.count) emoji to \(url.lastPathComponent)."
        } catch {
          status = "Could not export pack."
          message(error.localizedDescription)
        }
      }
    }
  }
  func load() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    if panel.runModal() == .OK, let url = panel.url {
      do {
        let pack = try JSONDecoder().decode(SharePack.self, from: safeFile(url, 42_000_000))
        guard
          confirm(
            "Load this pack?",
            "This replaces the current list of mappings. Export your pack first if you need it. Already applied PNGs remain until restored.",
            "Load")
        else { return }
        maps = try pack.unpack()
        try save()
      } catch { message(error.localizedDescription) }
    }
  }
}
