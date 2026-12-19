import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor extension Model {
  var roleName: String {
    if subscription?.index.seal == nil { return "Legacy" }
    return publisher ? "Publisher" : suggestionsWritable ? "Contributor" : "Viewer"
  }
  func enableApprovals() {
    guard subscription?.index.seal == nil, let session = subscription, let library = sharedFolder,
      libraryReady, !busy, !refreshing, folderWritable
    else { return }
    guard
      confirm(
        "Make this Mac the publisher?",
        "This signs the current \(session.index.active.count) emoji as one approved library. Connect a separate folder to accept suggestions. Only this Mac keeps the publishing key. Back it up privately. Older versions will stop syncing this library. Folder permissions stay the same.",
        "Enable approvals")
    else { return }
    sheet = nil
    busy = true
    status = "Verifying every shared image before enabling approvals…"
    Task { [self] in
      do {
        let index = try await Task.detached(priority: .userInitiated) {
          try library.enableApprovals(expected: session.index)
        }.value
        var current = session
        current.index = index
        current.trustedSigner = index.seal?.signer
        try Subscription.store(current)
        subscription = current
        publisher = true
        status = "Approvals enabled. This Mac publishes changes."
      } catch {
        status = "Check the shared library before continuing."
        message(error.localizedDescription)
      }
      busy = false
      refreshLibrary()
    }
  }

  private func selectionCurrent(_ id: String, _ index: ShelfIndex) -> Bool {
    guard let selectingFrom else { return false }
    return selectingFrom.uuid == index.uuid && selectingFrom.seal?.signer == index.seal?.signer
      && selectingFrom.items[id]?.hash == index.items[id]?.hash
  }
  func beginChoosing(_ kind: Sheet, moving source: Mapping? = nil, alternate: ReviewItem? = nil) {
    if sharedMode && !canPropose { return }
    moving = source
    redirectReview = alternate
    selectingFrom = subscription?.index
    search = ""
    slotGroup = ""
    cachedOnly = connected && !sharedMode
    animatedOnly = false
    suggestedOnly = false
    sheet = kind
  }
  func pickForLibrary(_ id: String) {
    guard canPropose, let index = subscription?.index else { return }
    if sheet == .slots && (!selectionCurrent(id, index) || index.items[id]?.mapping != nil) {
      message("The slot changed. Pick a free slot again.")
      return
    }
    modalAction = true
    defer { modalAction = false }
    let panel = NSOpenPanel()
    panel.title = "Artwork for " + pickerLabel(id)
    panel.allowedContentTypes = [.png, .jpeg, .gif, .webP, .heic]
    panel.message =
      publisher
      ? "Next, confirm the name before publishing."
      : "Next, confirm the name before sending your idea to the publisher."
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let item = try Mapping.store(
        id, index.items[id]?.mapping?.label ?? url.deletingPathExtension().lastPathComponent,
        safeFile(url, 16_000_000))
      editShared(item)
    } catch { message(error.localizedDescription) }
  }
  func editShared(_ mapping: Mapping, aliasOnly: Bool = false) {
    guard canPropose, let index = subscription?.index else { return }
    if aliasOnly && index.items[mapping.id]?.mapping != mapping {
      message("This emoji changed. Review the current artwork before renaming it.")
      return
    }
    let current = index.items[mapping.id]?.mapping
    let question = NSAlert()
    question.messageText =
      aliasOnly
      ? "Change the shared name?"
      : current == nil ? "Add a shared emoji?" : "Replace “\(current!.label)”?"
    let action =
      publisher
      ? "This updates the shared library for everyone."
      : "The publisher will review this suggestion. Everyone with access to the suggestions folder can see it."
    let details =
      aliasOnly
      ? "This changes the alias in EmoteSwap. Teams keeps the standard name."
      : "A resized image and this alias will be included in your request."
    question.informativeText = "\(pickerLabel(mapping.id))\n\(details) \(action)"
    if let img = preview(mapping) { question.icon = img }
    let input = NSTextField(string: mapping.label)
    input.frame = NSRect(x: 0, y: 0, width: 285, height: 25)
    question.accessoryView = input
    question.window.initialFirstResponder = input
    question.addButton(withTitle: sharedAction)
    question.addButton(withTitle: "Cancel")
    guard question.runModal() == .alertFirstButtonReturn else { return }
    var item = mapping
    item.alias = input.stringValue.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    guard Mapping.usable(item.alias) else {
      message(
        "Use up to 70 letters a–z, digits, hyphens or underscores. Start with a letter or digit.")
      return
    }
    guard !index.active.contains(where: { $0.label == item.label && $0.id != item.id }) else {
      message("That shared alias is already in use.")
      return
    }
    guard item != current else { return }
    sendEdit(aliasOnly ? .rename(mapping.id, item.alias) : .artwork(item), expected: index)
  }

  func deleteShared(_ m: Mapping) {
    guard canPropose, let index = subscription?.index, index.items[m.id]?.mapping == m else {
      return
    }
    let text =
      publisher
      ? "The shared image, alias and earlier versions for this slot will be removed. Other Macs restore their original Teams image on the next install. This also affects older chats and reactions."
      : "The request is visible to people with access to the suggestions folder. The emoji stays in place unless the publisher approves."
    guard
      confirm(
        publisher ? "Delete “\(m.label)” from the library?" : "Suggest removing “\(m.label)”?",
        text,
        publisher ? "Delete emoji" : "Submit suggestion")
    else { return }
    sendEdit(.remove(m.id), expected: index)
  }

  func confirmMove(_ target: String) {
    guard canPropose, let m = moving, let index = subscription?.index,
      let source = index.items[m.id]?.mapping,
      source == m, selectionCurrent(m.id, index), selectionCurrent(target, index)
    else {
      message("One of those slots changed. Select the emoji again.")
      sheet = nil
      return
    }
    let other = index.items[target]?.mapping
    let dest = pickerLabel(target)
    let origin = pickerLabel(m.id)
    var info = "“\(m.label)” moves to \(dest). "
    if let other {
      info += "“\(other.label)” moves to \(origin). "
    } else {
      info += "\(origin) returns to its standard artwork. "
    }
    if !publisher { info += "This goes to the publisher for approval. " }
    info += "Existing messages and reactions will reflect the change once installed."
    guard confirm(other == nil ? "Move “\(m.label)”?" : "Swap these emoji?", info, sharedAction)
    else { return }
    sendEdit(.move(m.id, target), expected: index)
  }
  func sendEdit(_ edit: RequestedEdit, expected: ShelfIndex, saved: (() -> Void)? = nil) {
    guard canPropose, subscription?.index == expected else { return }
    let owning = publisher
    libraryAction(
      owning ? "Publishing your change…" : "Preparing your suggestion…",
      success: owning
        ? "Published. OneDrive will deliver the new library."
        : "Saved to Suggestions. OneDrive will deliver your request.", saved: saved
    ) { library in
      if owning { return try library.publish(edit, against: expected) }
      _ = try library.submit(edit, against: expected)
      return nil
    }
  }

  func openInbox() {
    guard publisher else { return }
    guard suggestionsWritable else {
      sheet = .library
      return
    }
    showShared = true
    sheet = .inbox
    loadReviews(page: 0)
  }
  func loadReviews(page: Int) {
    guard let index = subscription?.index, let library = sharedFolder, publisher else { return }
    let start = min(max(0, page), max(0, (inboxFiles.count - 1) / 5 * 5))
    reviewOffset = start
    let files = Array(inboxFiles.dropFirst(start).prefix(5))
    let sequence = connectionSerial
    reviews = []
    loadingReviews = true
    Task { [self] in
      let rows = await Task.detached(priority: .utility) {
        files.map { file in
          autoreleasepool {
            (try? library.review(file, against: index))
              ?? ReviewItem(file: file, suggestion: nil, picture: nil)
          }
        }
      }.value
      guard connectionSerial == sequence, reviewOffset == start,
        files == Array(inboxFiles.dropFirst(start).prefix(5))
      else { return }
      reviews = rows
      loadingReviews = false
    }
  }
  func approveElsewhere(_ name: String) {
    guard let index = subscription?.index, selectionCurrent(name, index), index.items[name] == nil,
      let item = redirectReview
    else {
      message("This slot changed. Review the suggestion again.")
      sheet = nil
      return
    }
    decide(item, approve: true, redirect: name)
  }
  func decide(_ item: ReviewItem, approve: Bool, redirect: String? = nil) {
    guard publisher, canPropose, suggestionsWritable, let index = subscription?.index,
      let doc = item.suggestion
    else {
      return
    }
    if approve, let reason = doc.conflict(in: index, redirect: redirect) {
      message(reason)
      return
    }
    var what = doc.title + "\n" + doc.subtitle
    if let redirect {
      what += "\nUse the empty slot " + pickerLabel(redirect) + " instead."
    }
    if approve {
      what +=
        "\n\nThis publishes the change for everyone. Older messages and reactions will use the new assignments."
      if doc.kind == .remove { what += " All shared versions of this slot will be deleted." }
    } else {
      what += "\n\nOnly this suggestion will be removed. The approved library stays as it is."
    }
    guard
      confirm(
        approve ? "Approve suggestion?" : "Decline suggestion?", what,
        approve ? "Approve and publish" : "Decline")
    else { return }
    libraryAction(
      approve ? "Publishing the approved change…" : "Removing suggestion…",
      success: approve ? "Approved and published." : "Suggestion declined.", stayInReview: true
    ) { library in
      if approve { return try library.approve(item.file, against: index, redirect: redirect) }
      try library.decline(item.file, against: index)
      return nil
    }
  }
  private func libraryAction(
    _ text: String, success: String, stayInReview: Bool = false, saved: (() -> Void)? = nil,
    perform: @escaping @Sendable (SharedLibrary) throws -> SharedLibrary.PublicationResult?
  ) {
    guard let library = sharedFolder, canPropose else { return }
    sheet = stayInReview && sheet != nil ? .inbox : nil
    busy = true
    progress = 0
    status = text
    Task { [self] in
      do {
        let result = try await Task.detached(priority: .userInitiated) { try perform(library) }
          .value
        showShared = true
        status =
          result?.needsCleanup == true ? "Published. Check the folder for leftover files." : success
        if let result, var current = subscription {
          current.index = result.index
          try Subscription.store(current)
          subscription = current
          previews.removeAll()
          if current.autoApply { installPending = true }
        }
        saved?()
      } catch {
        status = "The change could not be confirmed. Checking the library…"
        message(error.localizedDescription)
      }
      busy = false
      refreshLibrary()
    }
  }
}
