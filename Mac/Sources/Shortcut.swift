import AppKit
import Carbon.HIToolbox
import SwiftUI

// A single user-enabled shortcut. No Accessibility, input tap, synthetic
// keystrokes or observation of the characters typed in Microsoft Teams.
@MainActor
final class AliasWindow: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
  override func cancelOperation(_ sender: Any?) { orderOut(nil) }
  override func resignKey() {
    super.resignKey()
    if isVisible { orderOut(nil) }
  }
}

@MainActor
final class PickerShortcut: NSObject {
  private weak var model: Model?
  private var registration: EventHotKeyRef?
  private var handler: EventHandlerRef?
  private var panel: AliasWindow?
  private static let appSignature = UInt32(0x456D_5377)
  private static weak var current: PickerShortcut?
  static let preference = "UseTeamsAliasShortcut"
  private var enabled = false
  private var isTeamsActive: Bool {
    NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.microsoft.teams2"
  }

  init(_ model: Model) {
    self.model = model
    super.init()
  }

  func setEnabled(_ desired: Bool) {
    guard desired != enabled else { return }
    enabled = desired
    let center = NSWorkspace.shared.notificationCenter
    if enabled {
      center.addObserver(
        self, selector: #selector(didActivate(_:)),
        name: NSWorkspace.didActivateApplicationNotification, object: nil)
    } else {
      center.removeObserver(self, name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }
    refresh()
  }

  @objc private func didActivate(_ notification: Notification) { refresh() }
  private func refresh() {
    guard enabled, isTeamsActive else {
      Self.current = nil
      if let registration {
        UnregisterEventHotKey(registration)
        self.registration = nil
      }
      if let handler {
        RemoveEventHandler(handler)
        self.handler = nil
      }
      panel?.orderOut(nil)
      return
    }
    if registration != nil { return }
    var hotkey = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let status = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, _ in
        guard let event else { return OSStatus(eventNotHandledErr) }
        var key = EventHotKeyID()
        let status = GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
          MemoryLayout<EventHotKeyID>.size, nil, &key)
        guard status == noErr, key.signature == UInt32(0x456D_5377), key.id == 1 else {
          return OSStatus(eventNotHandledErr)
        }
        MainActor.assumeIsolated { PickerShortcut.current?.showPicker() }
        return noErr
      }, 1, &hotkey, nil, &handler)
    let id = EventHotKeyID(signature: Self.appSignature, id: 1)
    guard status == noErr,
      RegisterEventHotKey(
        UInt32(kVK_ANSI_E), UInt32(controlKey | shiftKey), id, GetApplicationEventTarget(), 0,
        &registration) == noErr
    else {
      model?.toggleShortcut(false)
      model?.status = "The Teams shortcut is unavailable. Use the menu bar smile instead."
      return
    }
    Self.current = self
  }

  private func showPicker() {
    guard enabled, isTeamsActive, let model, !model.busy else { return }
    if let panel, panel.isVisible {
      panel.orderOut(nil)
      return
    }
    let width = 355.0
    let height = CGFloat(min(285, max(1, (model.personalAndShared.count + 3) / 4) * 90) + 142)
    let screen =
      (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
      ?? NSRect(x: 0, y: 0, width: 900, height: 700)
    let frame = NSRect(
      x: round(screen.midX - width / 2), y: round(screen.midY - height / 2), width: width,
      height: height)
    let p = AliasWindow(
      contentRect: frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered,
      defer: false)
    p.isReleasedWhenClosed = false
    p.level = .floating
    p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = true
    p.hidesOnDeactivate = false
    p.becomesKeyOnlyIfNeeded = false
    let contents = QuickPicker(model: model, onPick: { [weak p] in p?.orderOut(nil) })
      .frame(width: width, height: height, alignment: .top)
      .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
    let view = NSHostingView(rootView: contents)
    view.sizingOptions = []
    p.contentView = view
    self.panel = p
    p.makeKeyAndOrderFront(nil)
  }
}
