import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor extension Model {
  var sharedFolder: SharedLibrary? {
    guard let session = subscription, let url = libraryLease?.url else { return nil }
    return SharedLibrary(
      folder: url, id: session.index.uuid, suggestionsFolder: suggestionsLease?.url)
  }

  var libraryHint: String {
    guard let session = subscription else {
      return "Share emoji with your team through a OneDrive folder."
    }
    if syncProblem || !libraryReady { return syncNote }
    if session.suggestions != nil && !suggestionsWritable { return suggestionsNote }
    if publisher && !inboxFiles.isEmpty {
      return "\(inboxFiles.count) pending · Review suggestions to publish or decline them."
    }
    if !session.autoApply { return "Download only · choose Apply pack to install shared changes." }
    if !connected { return syncNote }
    if installPending && running {
      return "Updated in the picker · artwork installs when you quit Teams."
    }
    if installPending { return "Queued for automatic installation." }
    return syncNote
  }

  func loadSubscription() {
    do {
      guard let saved = try Subscription.load() else { return }
      removedSamples = Set(OldSamples.files.keys).intersection(saved.index.retired).subtracting(
        maps.map(\.id))
      subscription = saved
      showShared = true
      syncNote = "Reconnecting your library…"
      do {
        if saved.autoApply, let bookmark = saved.cache {
          let lease = try bookmark.open()
          _ = try Cache.validateFolder(lease.url)
          cacheLease = lease
          folder = lease.url
          connected = true
          status = "Saved cache connected. Checking your shared library…"
        }
      } catch {
        connected = false
        status = "Choose Cache again to grant access."
      }
      installPending = saved.autoApply
      refreshLibrary()
      if connected, running { scan(interactive: false) }
    } catch {
      syncProblem = true
      syncNote = "Reconnect your library under Sources."
    }
  }

  func rememberCache() {
    guard var connection = subscription, connection.autoApply else { return }
    do {
      connection.cache = try SavedFolder(folder)
      try Subscription.store(connection)
      subscription = connection
    } catch { syncNote = "This Mac may ask you to select Cache again after a restart." }
    installPending = true
    installAfter = Date().addingTimeInterval(2)
  }

  func setAutomatic(_ enabled: Bool) {
    guard var connection = subscription else { return }
    if enabled && !connection.autoApply {
      guard
        confirm(
          "Install updates from this library automatically?",
          connection.github != nil
            ? "Changes merged on GitHub will apply to past messages and reactions on this Mac. EmoteSwap remembers the selected cache and installs only while Teams is closed."
            : "Approved changes affect standard emoji in older messages and reactions too. In a legacy library, every folder editor can publish. EmoteSwap will remember the selected cache and install verified images only while Teams is closed.",
          "Trust and enable")
      else { return }
    }
    connection.autoApply = enabled
    connection.cache = enabled && connected ? try? SavedFolder(folder) : nil
    do {
      try Subscription.store(connection)
      subscription = connection
      installPending = enabled
      installAfter = Date().addingTimeInterval(2)
      if enabled { refreshLibrary() }
    } catch { message("Couldn’t save your preference on this Mac.") }
  }

  func connectLibrary() {
    guard !busy, !refreshing, subscription?.github == nil else { return }
    modalAction = true
    defer { modalAction = false }
    let panel = NSOpenPanel()
    panel.title = "Connect a shared emoji library"
    panel.message =
      "Choose the synced EmoteSwap folder containing EmoteSwap.library.json, or create an empty folder for a new library."
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.prompt = "Choose folder"
    let cloud = fm.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/CloudStorage", isDirectory: true)
    if let location = libraryLease?.url {
      panel.directoryURL = location.deletingLastPathComponent()
    } else if fm.fileExists(atPath: cloud.path) {
      panel.directoryURL = cloud
    }
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      try SharedLibrary.checkDirectory(url)
      let marker = url.appendingPathComponent(SharedLibrary.marker)
      let id: UUID
      var created = false
      if fm.fileExists(atPath: marker.path) {
        id = try SharedLibrary.identify(url)
      } else {
        guard subscription == nil else {
          message(
            "Choose the original library folder. If OneDrive is still syncing, wait for EmoteSwap.library.json."
          )
          return
        }
        guard
          confirm(
            "Create a new library here?",
            "Choose an empty shared folder. This Mac will be the publisher. A private signing key will be stored locally. If someone already created the library, cancel and wait for OneDrive to finish syncing.",
            "Create library")
        else { return }
        id = try SharedLibrary.initialize(url)
        let empty = SharedLibrary(folder: url, id: id)
        _ = try empty.enableApprovals(expected: ShelfIndex(uuid: id))
        created = true
      }
      if let old = suggestionsLease?.url { try SharedLibrary.independent(url, old) }
      if let current = subscription, current.index.uuid != id {
        message("This is a different library. Disconnect the current one before switching.")
        return
      }
      let folder = SharedLibrary(folder: url, id: id)
      let approval = try folder.currentRelease()
      let oldKey = subscription?.trustedSigner ?? subscription?.index.seal?.signer
      if let oldKey, oldKey != approval?.seal.signer {
        throw SwapError.message(
          "The saved publisher does not match. Your current connection has been preserved.")
      }
      if approval == nil && (try? PublisherKey.load(id)) != nil {
        throw SwapError.message(
          "This Mac has a publishing key. The signed library file is missing.")
      }
      let alert = NSAlert()
      alert.messageText = "Connect “" + url.lastPathComponent + "”?"
      var note: String
      if let approval {
        let owner = created || PublisherKey.matches(id, approval.seal)
        note =
          (owner
            ? "This Mac publishes approved emoji. Share the publisher code separately with teammates."
            : "Check this code with the publisher before connecting. Choose Can view for this folder. You can connect a separate suggestions folder later.")
          + "\n\nPublisher code\n" + approval.seal.fingerprint + "\n\n"
      } else {
        note =
          "Legacy library. Any folder editor can change shared images. The owner can enable approvals in Manage.\n\n"
      }
      alert.informativeText =
        note
        + "Shared emoji take priority over your personal pack. Auto-apply remembers the selected Teams cache and installs approved changes when Teams closes. Download only waits for Apply pack."
      alert.addButton(withTitle: "Connect and auto-apply")
      alert.addButton(withTitle: "Download only")
      alert.addButton(withTitle: "Cancel")
      let answer = alert.runModal()
      guard answer == .alertFirstButtonReturn || answer == .alertSecondButtonReturn else { return }
      let auto = answer == .alertFirstButtonReturn
      let link = Subscription(
        location: try SavedFolder(url),
        index: subscription?.index ?? ShelfIndex(uuid: id), autoApply: auto,
        cache: auto && connected ? try? SavedFolder(self.folder) : nil,
        trustedSigner: approval?.seal.signer, suggestions: subscription?.suggestions)
      try Subscription.store(link)
      connectionSerial += 1
      pendingAbsences = []
      subscription = link
      clearInboxState()
      appRelease = nil
      libraryLease = FolderLease(url)
      libraryReady = false
      syncProblem = false
      showShared = true
      installPending = auto
      installAfter = Date().addingTimeInterval(2)
      syncNote = "Checking the library…"
      sheet = nil
      refreshLibrary()
    } catch { message(error.localizedDescription) }
  }

  func disconnectLibrary() {
    guard !refreshing, !busy, subscription != nil else { return }
    guard
      confirm(
        "Disconnect this Mac?",
        "Stops automatic updates and removes shared aliases from your picker. Other people’s files and your personal pack stay intact. Applied images stay in Teams until you choose Restore originals.",
        "Disconnect")
    else { return }
    do { try Subscription.store(nil) } catch {
      message("The connection could not be removed.")
      return
    }
    connectionSerial += 1
    subscription = nil
    publisher = false
    clearInboxState()
    pendingAbsences = []
    removedSamples = []
    folderWritable = false
    appRelease = nil
    libraryLease = nil
    installPending = false
    showShared = false
    libraryReady = false
    syncProblem = false
    checkTime = nil
    sheet = nil
    previews.removeAll()
    syncNote = "Choose a synced folder once to follow a library."
  }

  func clearInboxState() {
    suggestionsLease = nil
    suggestionsNote = ""
    suggestionsWritable = false
    reviews = []
    inboxFiles = []
    redirectReview = nil
    reviewOffset = 0
    loadingReviews = false
  }

  func saveInbox(_ folder: URL?, initialize: Bool = false) throws {
    guard !refreshing, !busy, libraryReady, var current = subscription,
      let source = libraryLease?.url, current.index.seal != nil
    else {
      throw SwapError.message("Wait for the approved library to finish syncing.")
    }
    if let folder {
      let pair = SharedLibrary(folder: source, id: current.index.uuid, suggestionsFolder: folder)
      try pair.requireCurrent(current.index)
      let saved = try SavedFolder(folder)
      if initialize { try pair.createInbox(current.index) }
      _ = try pair.inboxURL(current.index, writing: true)
      current.suggestions = saved
    } else {
      current.suggestions = nil
    }
    try Subscription.store(current)
    connectionSerial += 1
    clearInboxState()
    subscription = current
    suggestionsLease = folder.map { FolderLease($0) }
    refreshLibrary()
  }

  func makeSiblingInbox() {
    guard publisher, let approved = libraryLease?.url, !busy, !refreshing, libraryReady else {
      return
    }
    let inbox = approved.deletingLastPathComponent().appendingPathComponent(
      approved.lastPathComponent + " Suggestions", isDirectory: true)
    modalAction = true
    defer { modalAction = false }
    do {
      try SharedLibrary.independent(approved, inbox)
      if !fm.fileExists(atPath: inbox.path) {
        try fm.createDirectory(at: inbox, withIntermediateDirectories: false)
      }
      try saveInbox(inbox, initialize: true)
      status = "Suggestions connected. OneDrive sharing permissions are unchanged."
    } catch { message(error.localizedDescription) }
  }

  func chooseInbox() {
    guard !busy, !refreshing, libraryReady, let approved = libraryLease?.url else { return }
    modalAction = true
    defer { modalAction = false }
    let panel = NSOpenPanel()
    panel.title = "Connect the suggestions folder"
    panel.message =
      publisher
      ? "Choose an empty synced folder or your existing suggestions folder. Keep it separate from the approved library."
      : "Choose the synced folder containing EmoteSwap.suggestions.json. You only need Can edit on this second folder."
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = publisher
    panel.directoryURL = approved.deletingLastPathComponent()
    panel.prompt = "Connect suggestions"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let make =
        publisher && !fm.fileExists(atPath: url.appendingPathComponent(InboxBinding.marker).path)
      if make
        && !confirm(
          "Set up the suggestions folder?",
          "This saves a signed identifier in “\(url.lastPathComponent)”. You still control sharing in OneDrive.",
          "Set up folder")
      {
        return
      }
      try saveInbox(url, initialize: make)
      status = "Suggestions connected. The approved library stays separate."
    } catch { message(error.localizedDescription) }
  }

  func disconnectInbox() {
    do {
      try saveInbox(nil)
      status = "Suggestions disconnected. Library updates remain enabled."
    } catch { message(error.localizedDescription) }
  }
  // Only a local, explicit button click may request a normal quit. Never
  // force a close or relaunch on an unattended library update.
  func requestTeamsRestart() {
    #if !EMOTESWAP_TEST
      guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.microsoft.teams2").first,
        let url = app.bundleURL, app.terminate() else {
        status = "Quit Teams with ⌘Q. Reopen it once the images are installed."
        return
      }
      restartRequest = url
      installationIssue = ""
      installPending = true
      restartTimeout = Date().addingTimeInterval(30)
      status = "Waiting for Teams to close…"
    #endif
  }

  func finishRestart() {
    guard let url = restartRequest else { return }
    restartRequest = nil
    #if !EMOTESWAP_TEST
      guard !teamsRunning(), Bundle(url: url)?.bundleIdentifier == "com.microsoft.teams2" else { return }
      NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] _, error in
        if error != nil {
          DispatchQueue.main.async { self?.status = "Open Teams from Applications to continue." }
        }
      }
    #endif
  }

  func syncTick(teamsJustClosed: Bool) {
    guard let sub = subscription else { return }
    let now = Date()
    if teamsJustClosed, sub.autoApply {
      installationIssue = ""
      installAfter = now.addingTimeInterval(2)
      installPending = true
      if sub.github == nil {nextCheck = now}
    }
    guard !busy, !refreshing, !modalAction, NSApp.modalWindow == nil else { return }
    if restartRequest != nil && !running && (!connected || !libraryReady || !sub.autoApply) {
      installationIssue = "Check your library and Teams cache, then try again."
      finishRestart()
      return
    }
    if now >= nextCheck && restartRequest == nil {
      refreshLibrary()
      return
    }
    guard sub.autoApply, installPending, connected, !running, libraryReady, now >= installAfter,
      sheet != .slots, sheet != .redirect, sheet != .reassign, sheet != .inbox
    else { return }
    applySharedChanges()
  }

  func refreshLibrary() {
    guard !refreshing, let connection = subscription else { return }
    if connection.github != nil { refreshGitHub(); return }
    checkRelease()
    let serial = connectionSerial
    refreshing = true
    nextCheck = Date().addingTimeInterval(15)
    let lease = libraryLease
    let oldInbox = suggestionsLease
    let confirming = pendingAbsences
    Task { [self] in
      defer { if serial == connectionSerial { refreshing = false } }
      do {
        let (access, update, owns, writable, inbox) = try await Task.detached(priority: .utility) {
          guard let location = connection.location else {throw GitHubLibrary.invalid}
          let access = try lease ?? location.open()
          let folder = SharedLibrary(folder: access.url, id: connection.index.uuid)
          let updated = try folder.refresh(previous: connection.index, confirming: confirming)
          let seal = updated.index.seal
          let owns = PublisherKey.matches(folder.id, seal)
          if let key = connection.trustedSigner ?? connection.index.seal?.signer {
            guard key == seal?.signer || (updated.issues > 0 && connection.index.seal == nil) else {
              throw SwapError.message("Publisher changed. Verify the code before connecting.")
            }
          } else if seal != nil && !owns {
            throw SwapError.message(
              "Approvals are now enabled. Reconnect and verify the publisher code.")
          }
          let inbox = InboxStatus.read(
            connection.suggestions, oldLease: oldInbox, folder: access.url, index: updated.index,
            publisher: owns)
          return (access, updated, owns, folder.writable, inbox)
        }.value
        guard serial == connectionSerial, var current = subscription else { return }
        libraryLease = access
        publisher = owns
        folderWritable = writable
        suggestionsLease = inbox.lease
        suggestionsNote = inbox.note
        suggestionsWritable = inbox.ready
        if inboxFiles != inbox.files {
          inboxFiles = inbox.files
          if sheet == .inbox { loadReviews(page: reviewOffset) }
        }
        pendingAbsences = update.issues == 0 && !update.more ? update.pendingAbsences : []
        if current.index != update.index {
          current.index = update.index
          if let key = update.index.seal?.signer { current.trustedSigner = key }
          try Subscription.store(current)
          subscription = current
          previews.removeAll()
          if current.autoApply { installPending = true }
        } else if !update.changed.isEmpty {
          // A missing local copy can be recovered without a new revision.
          previews.removeAll()
          if current.autoApply { installPending = true }
        }
        checkTime = Date()
        nextCheck = Date().addingTimeInterval(15)
        libraryReady =
          update.issues == 0 && !update.more && update.conflicts.isEmpty && pendingAbsences.isEmpty
        syncProblem = update.issues > 0 || !update.conflicts.isEmpty
        if !pendingAbsences.isEmpty {
          nextCheck = Date().addingTimeInterval(3)
          syncNote = "Confirming a removal with the synced folder…"
        } else if update.more {
          libraryReady = false
          nextCheck = Date().addingTimeInterval(1)
          syncNote = "Loading more shared emoji…"
        } else if update.issues > 0 {
          syncNote = "Waiting for complete artwork. Keeping your last verified library."
          nextCheck = Date().addingTimeInterval(8)
        } else if !update.conflicts.isEmpty {
          syncNote =
            "Simultaneous edits to " + update.conflicts.sorted().joined(separator: ", ")
            + ". Installation is paused until the owner resolves them."
        } else if !update.changed.isEmpty {
          syncNote = "Updated \(update.changed.count) shared emoji."
        } else {
          syncNote =
            update.index.seal == nil
            ? "Legacy library · Enable approvals in Manage."
            : (owns
              ? "Up to date · You approve changes on this Mac."
              : inbox.ready
                ? "Up to date · Suggestions go to the publisher."
                : "Up to date · Read-only library.")
        }
      } catch {
        libraryReady = false
        syncProblem = true
        pendingAbsences = []
        syncNote =
          (error as? SwapError)?.localizedDescription
          ?? "Folder unavailable. Keeping saved emoji. Check OneDrive."
        appRelease = nil
        libraryLease = nil
        nextCheck = Date().addingTimeInterval(30)
      }
    }
  }

  func applySharedChanges() {
    guard let connection = subscription, connection.autoApply, connection.github != nil || sharedFolder != nil,
      libraryReady, !busy, !refreshing, connected, !teamsRunning()
    else { return }
    let library = sharedFolder
    let dir = folder
    let vivid = fullQuality
    let fill = prepareSizes
    let demos = removedSamples.subtracting(maps.map(\.id))
    busy = true
    progress = 0
    installationIssue = ""
    status = "Installing emoji and checking the saved images…"
    Task { [self] in
      defer {
        busy = false
        progress = 0
        finishRestart()
      }
      do {
        let output = try await Task.detached(priority: .userInitiated) { [weak self] in
          try SharedInstall.perform(
            folder: dir, library: library, index: connection.index, removedSamples: demos,
            fullQuality: vivid, prepareSizes: fill
          ) {
            [weak self] i, n in
            DispatchQueue.main.async { [weak self] in self?.progress = Double(i) / Double(max(1, n))
            }
          }
        }.value
        result = output.inventory
        names = result.names
        rows = Dictionary(grouping: result.candidates, by: { $0.slot.name })
        originals.removeAll()
        hasBackup = fm.fileExists(atPath: archive.appendingPathComponent("receipts.json").path)
        let applied = output.outcome
        if applied.skipped.isEmpty { removedSamples = [] }
        let incomplete = connection.github != nil &&
          !result.isInstalled(connection.index, fullQuality: vivid, prepareSizes: fill)
        installPending = teamsRunning() && (!applied.skipped.isEmpty || incomplete)
        if !installPending && (incomplete || !applied.skipped.isEmpty) {
          installationIssue = result.candidates.isEmpty
            ? "Open Teams, sign in and open the emoji picker once. Then quit Teams and leave EmoteSwap running."
            : "Some images still need updating. Open Travel and places in Teams once, then quit Teams. Check the image details below."
        }
        lastUpdate = "Shared · " + applied.summary
        var message = "\(applied.changed) shared files updated"
        if applied.prepared > 0 { message += " · \(applied.prepared) sizes prepared" }
        if applied.full > 0 { message += " · \(applied.full) full color" }
        if applied.compact > 0 { message += " · \(applied.compact) compact" }
        if !applied.missing.isEmpty {
          message += " · \(applied.missing.count) still need to load in Teams"
        }
        if !applied.skipped.isEmpty {
          message += " · \(applied.skipped.count) skipped · check Report"
        }
        status = message
        if sheet == .report { report = diagnostic() }
        try? diagnostic().write(
          to: home.appendingPathComponent("Last check.txt"), atomically: true, encoding: .utf8)
      } catch {
        if teamsRunning() {
          installPending = true
          status = "Teams reopened. Updates will retry when you quit."
        } else if error is SharedInstall.EmptyCache {
          installPending = false
          status = error.localizedDescription
          installationIssue = status
        } else {
          installPending = true
          installAfter = Date().addingTimeInterval(60)
          status = connection.github == nil ? "Automatic install paused. Check the cache and OneDrive. Will retry." : "Check the Teams cache connection. EmoteSwap will retry when Teams is closed."
          installationIssue = status
        }
      }
    }
  }

}

@MainActor extension Model {
  func refreshGitHub() {
    guard !refreshing, !busy else {return}
    let old = subscription
    let switching = old?.github == nil
    refreshing = true
    let serial = connectionSerial
    Task {
      defer { refreshing = false }
      do {
        let (index,rev) = try await Task.detached(priority:.utility) {
          let data = try await GitHubLibrary.download("manifest.json", limit:1_000_000)
          return try await GitHubLibrary.load(data,previous:old) { path in
            try await GitHubLibrary.download(path,limit:16_000_000)
          }
        }.value
        guard serial == connectionSerial else {return}
        let auto = subscription?.autoApply ?? true
        let cache = try subscription?.cache ?? (auto && connected ? SavedFolder(folder) : nil)
        let next = Subscription(location:nil,github:rev,index:index,autoApply:auto,cache:cache)
        if old?.github != rev || old?.index != index {
          try Subscription.store(next)
          subscription = next
          libraryLease = nil
          if switching { appRelease = nil }
          publisher = false
          folderWritable = false
          clearInboxState()
          pendingAbsences = []
          showShared = true
          previews.removeAll()
          installPending = auto
          installationIssue = ""
          if running { reconcileGitHubInstall() }
          installAfter = Date().addingTimeInterval(2)
        }
        checkTime = Date()
        nextCheck = Date().addingTimeInterval(300)
        libraryReady = true
        syncProblem = false
        syncNote = "GitHub · \(index.items.count) emoji ready."
        if switching {
          connectionSerial += 1
          nextReleaseCheck = .distantPast
          status = syncNote
        }
        checkRelease()
      } catch {
        if switching {
          message("Couldn’t load the GitHub library. Check your connection and try again. Your settings are unchanged.")
        } else {
          nextCheck = Date().addingTimeInterval(90)
          libraryReady = false
          syncProblem = true
          syncNote = "GitHub sync paused. Keeping the last library. Retry with Refresh."
        }
      }
    }
  }
}
