import AppKit
import SwiftUI

let accent = Color(red: 0.31, green: 0.26, blue: 0.85)
final class FittedImageView: NSImageView {
  override var intrinsicContentSize: NSSize {
    NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
  }
}
struct Picture: NSViewRepresentable {
  let image: NSImage?
  let animate: Bool
  func makeNSView(context: Context) -> NSImageView {
    let v = FittedImageView()
    v.imageScaling = .scaleProportionallyUpOrDown
    v.imageFrameStyle = .none
    v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    v.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    return v
  }
  func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSImageView, context: Context) -> CGSize?
  {
    proposal.replacingUnspecifiedDimensions(by: CGSize(width: 40, height: 40))
  }
  func updateNSView(_ v: NSImageView, context: Context) {
    if v.image !== image { v.image = image }
    v.animates = animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  }
}
struct Row: View {
  @ObservedObject var model: Model
  let m: Mapping
  var body: some View {
    HStack(spacing: 16) {
      HStack(spacing: 10) {
        if let original = m.glyph {
          Text(original).font(.system(size: 29)).frame(width: 42)
        } else {
          Picture(image: model.picture(m.id), animate: false).frame(width: 40, height: 40)
        }
        VStack(alignment: .leading, spacing: 4) {
          Text(slotTitle(m.id)).font(.body.weight(.medium)).lineLimit(2).help(m.id)
          Text(model.sizes(m.id)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
          if !model.localStatus(m.id).isEmpty {
            Text(model.localStatus(m.id)).font(.caption2.weight(.medium)).foregroundStyle(
              .secondary)
          }
        }
        Spacer()
      }.frame(width: 210)
      Image(systemName: "arrow.right").font(.body.bold()).foregroundStyle(.secondary)
      Button {
        model.changePicture(m.id)
      } label: {
        HStack(spacing: 14) {
          Picture(image: model.preview(m), animate: m.animate).frame(width: 48, height: 48)
          VStack(alignment: .leading, spacing: 4) {
            Text(m.label).lineLimit(1).font(.body.bold())
            Text(
              model.sharedMode
                ? (model.publisher
                  ? "Change shared image…"
                  : model.suggestionsWritable ? "Suggest a new image…" : "Shared image")
                : model.subscription?.index.items[m.id]?.mapping != nil
                  ? "Shared version takes priority" : "Choose image…"
            ).font(.caption).foregroundStyle(.secondary).lineLimit(1)
          }
          Spacer()
        }.contentShape(Rectangle())
      }.buttonStyle(.plain).disabled(model.sharedMode && !model.canPropose)
      Button {
        model.copy(m)
      } label: {
        Label("Copy", systemImage: "doc.on.doc")
      }.help("Copy the original emoji for Teams")
      Menu {
        if model.sharedMode {
          Group {
            Button(model.publisher ? "Change image…" : "Suggest new image…") {
              model.changePicture(m.id)
            }
            Button(model.publisher ? "Edit shared alias…" : "Suggest name…") {
              model.editShared(m, aliasOnly: true)
            }
            Button(model.publisher ? "Move or swap…" : "Suggest move or swap…") {
              model.beginChoosing(.reassign, moving: m)
            }
            Divider()
            Button(
              model.publisher ? "Delete from library…" : "Suggest deletion…", role: .destructive
            ) { model.deleteShared(m) }
          }.disabled(!model.canPropose)
        } else {
          Button("Change image…") { model.changePicture(m.id) }
          Button("Edit local alias…") { model.rename(m) }
          Toggle(
            "Use animation when available",
            isOn: Binding(
              get: { m.animate },
              set: { v in
                if let i = model.maps.firstIndex(of: m) {
                  model.maps[i].animate = v
                  model.persist()
                }
              }))
          if model.subscription != nil {
            Button(model.publisher ? "Publish to shared library…" : "Suggest to library…") {
              model.editShared(m)
            }.disabled(!model.canPropose)
          }
          Divider()
          Button("Remove from personal pack…") { model.remove(m) }
        }
        Button("Restore this emoji…") { model.run(restore: true, only: m.id) }.disabled(
          !model.connected || model.running || !model.hasBackup)
      } label: {
        Image(systemName: "ellipsis.circle")
      }.menuStyle(.borderlessButton).fixedSize()
    }.padding(.horizontal, 16).padding(.vertical, 13).background(
      .background, in: RoundedRectangle(cornerRadius: 12)
    )
    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.14)))
  }
}
struct SheetView: View {
  @ObservedObject var model: Model
  let sheet: Sheet
  var isSlotPicker: Bool { sheet == .slots || sheet == .reassign || sheet == .redirect }
  var heading: String {
    switch sheet {
    case .slots: return "Pick a standard emoji"
    case .guide: return "How it works"
    case .library: return "Shared library"
    case .report: return "Cache report"
    case .reassign:
      return (model.publisher ? "Move or swap " : "Suggest a move for ")
        + (model.moving?.label ?? "")
    case .redirect: return "Choose a free slot"
    case .inbox: return "Suggestions · \(model.inboxFiles.count)"
    }
  }
  var explanation: String {
    switch sheet {
    case .redirect:
      return "Pick an empty slot for this suggestion. You’ll confirm before publishing."
    case .reassign:
      return "Pick a free slot to move. Choose an occupied slot to swap the two images."
    default:
      return model.sharedMode
        ? "Choose an unused slot, then select an image and a name."
        : "Choose a slot, then select your replacement image. The original name stays in Teams."
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(heading).font(.title2.bold()).lineLimit(1)
        Spacer()
        Button(sheet == .redirect ? "Back" : "Done") {
          if sheet == .redirect { model.openInbox() } else { model.sheet = nil }
        }.keyboardShortcut(.defaultAction)
      }
      if sheet == .library {
        LibraryOptions(model: model)
      } else if sheet == .inbox {
        ReviewList(model: model)
      } else if isSlotPicker {
        HStack {
          TextField("Name or emoji", text: $model.search).textFieldStyle(.roundedBorder)
          Picker("Category", selection: $model.slotGroup) {
            Text("All categories").tag("")
            Divider()
            ForEach(emojiGroups, id: \.self) { Text($0).tag($0) }
          }.labelsHidden().frame(width: 158)
          Toggle("Cached", isOn: $model.cachedOnly)
          Toggle("Suggested", isOn: $model.suggestedOnly).help(
            "Hand-picked slots with distinct Unicode characters")
          Toggle("Animated slots", isOn: $model.animatedOnly)
        }
        Text(explanation).font(.callout).foregroundStyle(.secondary)
        let selection = model.filteredNames
        ScrollView {
          if selection.isEmpty {
            ContentUnavailableView(
              "No matching emoji", systemImage: "magnifyingglass",
              description: Text(
                "Try a shorter name or clear the filters. Turn off Cached to see the full list."
              ))
          }
          LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 6), spacing: 9
          ) {
            ForEach(selection, id: \.self) { name in
              Button {
                model.changePicture(name)
              } label: {
                VStack {
                  if let icon = characters[name] {
                    Text(icon).font(.system(size: 30)).frame(height: 40)
                  } else if let image = model.picture(name) {
                    Image(nsImage: image).resizable().scaledToFit().frame(
                      width: 40, height: 40)
                  } else {
                    Image(systemName: "face.smiling").font(.largeTitle).frame(height: 40)
                  }
                  Text(slotTitle(name)).font(.caption).lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.center)
                  if sheet == .reassign {
                    Text(model.subscription?.index.items[name]?.mapping?.label ?? "Free")
                      .font(.caption.weight(.medium)).foregroundStyle(
                        model.subscription?.index.items[name]?.mapping == nil
                          ? Color.secondary : accent
                      ).lineLimit(1)
                  } else {
                    Text(
                      !model.connected
                        ? "Awaiting scan" : model.rows[name] == nil ? "Not cached" : "Cached"
                    ).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                  }
                }.frame(maxWidth: .infinity).padding(.vertical, 10).background(
                  .quaternary, in: RoundedRectangle(cornerRadius: 8))
              }.buttonStyle(.plain).help(
                slotTitle(name) + " · " + model.sizes(name)
                  + (catalogue[name]?.shared == true
                    ? " · Shared character. Pick by name in Teams." : ""))
            }
          }
        }
      } else if sheet == .report {
        Text(
          "Local counts show verified swaps on disk. Full color prepares six supported sizes when a matching Teams image is available."
        ).foregroundStyle(.secondary)
        ScrollView {
          Text(model.report).font(.system(.body, design: .monospaced)).textSelection(.enabled)
            .frame(
              maxWidth: .infinity, alignment: .leading)
        }
        Button("Open Microsoft Teams") {
          model.sheet = nil
          NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Microsoft Teams.app"))
        }
      } else {
        ScrollView {
          Text(
            """
            1. Choose Cache and scan. If the picker opens elsewhere, click Copy path below, then use ⇧⌘G and ⌘V in the picker.

            2. Connect your synced folder and verify the publisher code with the owner. If a slot is completely missing, use Copy missing and paste into a Teams self-chat draft to load the artwork.

            3. Quit Teams with ⌘Q. Auto-apply updates the shared emoji. Apply pack includes your personal choices. Full color prepares 20, 30, 40, 50, 60 and 100 px sizes where Teams has a compatible image for the slot.

            4. Open Teams and use the standard emoji. People without your pack see the original. Updates also affect old messages and reactions.

            5. Use Shared to add an emoji or the ••• menu to rename, move, swap or delete. To contribute, use Manage → Connect suggestions. The approved library only needs Can view. Share Can edit separately on the suggestions folder. Only the publisher can approve them. The publisher can choose a different free slot when suggestions conflict.

            6. Keep EmoteSwap running in the menu bar. It checks connected folders every 15 seconds. OneDrive delivery can take longer. Restore originals undoes matching local replacements and pauses automatic updates.

            Use the smile in the menu bar to search for a local alias and copy the matching character. Teams keeps the standard name. If two slots share a character, select the exact name in Teams.

            For keyboard access, enable the picker shortcut in Pack. With Teams active, press ⌃⇧E, type a local alias, then press Return to copy the first match. Press ⌘V in Teams to paste. Esc closes the picker.

            Full color uses more space to keep animation timing and transparency. Unrecognized layouts and very large images can fall back to Compact. Check Report after applying. Use version 2.2 or later to restore prepared sizes.
            """
          ).lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading)
        }
        Button("Copy path") { model.copyPath() }
      }
    }.padding(24).frame(
      width: isSlotPicker ? 710 : sheet == .inbox ? 635 : 600,
      height: isSlotPicker || sheet == .inbox ? 520 : 480)
  }
}
struct MainView: View {
  @ObservedObject var model: Model
  var body: some View {
    VStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 20) {
        HStack(spacing: 13) {
          Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
          VStack(alignment: .leading, spacing: 3) {
            Text("EmoteSwap").font(.system(size: 25, weight: .bold, design: .rounded))
            Text("Emoji for Microsoft Teams").foregroundStyle(.secondary)
          }
          Spacer()
          Picker(
            "Quality", selection: Binding(get: { model.fullQuality }, set: { model.setQuality($0) })
          ) {
            Text("Full color").tag(true)
            Text("Compact").tag(false)
          }.pickerStyle(.segmented).fixedSize()
            .help(
              "Full color keeps frame timing when possible. Compact uses the original file size. The next install uses this setting."
            )
          HStack {
            Circle().fill(model.running ? Color.orange : Color.green).frame(width: 8, height: 8)
            Text(model.running ? "Teams running" : "Teams closed").font(.callout.weight(.medium))
          }
          Button {
            model.sheet = .guide
          } label: {
            Image(systemName: "questionmark.circle").font(.title3)
          }.buttonStyle(.plain)
        }
        HStack(spacing: 12) {
          Image(systemName: model.connected ? "checkmark.circle.fill" : "folder").foregroundStyle(
            model.connected ? Color.mint : Color.secondary
          ).font(.title2)
          VStack(alignment: .leading, spacing: 4) {
            Text(model.connected ? "Teams cache connected" : "Connect your Teams cache").font(
              .headline)
            Text(model.status).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            if model.busy { ProgressView(value: model.progress) }
          }
          Spacer()
          if model.connected {
            if !model.missingGlyphs.isEmpty {
              Button("Copy missing") { model.copyTest(onlyMissing: true) }
                .help(
                  "Copy up to 40 missing emoji from this list. Paste in a Teams self-chat draft to load their images."
                )
            }
            Button("Report") { model.show(model.diagnostic()) }
            Button("Rescan") { model.scan() }
          } else {
            Button("Copy path") { model.copyPath() }
            Button("Choose Cache…") { model.choose() }.buttonStyle(.borderedProminent).tint(accent)
          }
        }.padding(14).background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
        LibraryBar(model: model)
        HStack {
          if model.subscription != nil {
            Picker("View", selection: $model.showShared) {
              Text("Shared \(model.sharedCount)").tag(true)
              Text("Personal \(model.maps.count)").tag(false)
            }.labelsHidden().pickerStyle(.segmented).fixedSize()
          } else {
            Text("Personal pack · \(model.maps.count)").font(.title3.bold())
          }
          Spacer()
          TextField("Filter emoji", text: $model.listQuery).textFieldStyle(.roundedBorder).frame(
            minWidth: 88, maxWidth: 168)
          Button {
            model.copyTest()
          } label: {
            Image(systemName: "doc.on.doc")
          }.disabled(model.displayedMaps.isEmpty).help("Copy test emoji for this list")
          Menu("Pack") {
            Toggle(
              "Open picker in Teams with ⌃⇧E",
              isOn: Binding(get: { model.shortcutEnabled }, set: { model.toggleShortcut($0) }))
            Divider()
            Button("Copy test emoji") { model.copyTest() }.disabled(model.displayedMaps.isEmpty)
            Button("Import personal pack…") {
              model.showShared = false
              model.load()
            }
            Button("Export personal pack…") { model.share() }.disabled(model.maps.isEmpty)
            Toggle(
              "Prepare all supported sizes",
              isOn: Binding(get: { model.prepareSizes }, set: { model.setPrepareSizes($0) })
            ).disabled(!model.fullQuality)
            Divider()
            Button("Choose Cache again…") { model.choose() }
            Button("Show backups") { NSWorkspace.shared.open(archive) }.disabled(!model.hasBackup)
          }.fixedSize()
          Button {
            model.beginChoosing(.slots)
          } label: {
            Label(
              model.sharedMode
                ? (model.publisher ? "Add shared emoji" : "Suggest emoji") : "Add slot",
              systemImage: "plus")
          }.disabled(model.sharedMode && !model.canPropose)
            .buttonStyle(.borderedProminent).tint(accent)
        }
      }.padding(.horizontal, 24).padding(.vertical, 16)
        .onChange(of: model.showShared) { _, _ in model.listQuery = "" }
      ScrollView {
        LazyVStack(spacing: 9) {
          ForEach(model.visibleMaps) { m in Row(model: model, m: m) }
          if model.visibleMaps.isEmpty {
            if !model.listQuery.isEmpty {
              Text("No matching emoji").padding(20)
            } else if model.sharedMode {
              ContentUnavailableView(
                "No shared emoji yet", systemImage: "person.2",
                description: Text(
                  "Use the add or suggest button above, or pick an item from Personal."))
            } else {
              Text("Add a slot or import a personal pack to get started.").padding(20)
            }
          }
        }.padding(.horizontal, 24).padding(.bottom, 16)
      }
      Divider()
      HStack(spacing: 14) {
        VStack(alignment: .leading, spacing: 4) {
          Text(
            model.subscription?.autoApply == true
              ? (!model.connected
                ? "Choose Cache once to enable automatic installs."
                : model.running
                  ? "Shared changes install when you quit Teams with ⌘Q."
                  : model.installPending
                    ? "Keep Teams closed until the update finishes."
                    : "Open Teams to use your emoji.")
              : model.running
                ? "Quit Teams with ⌘Q before applying."
                : "Open Teams after applying to check the result."
          ).font(.callout.weight(.medium)).lineLimit(2)
          Text("Everyone without the pack sees the original emoji.").font(.caption).foregroundStyle(
            .secondary)
        }
        Spacer()
        Button("Restore originals") { model.run(restore: true) }.disabled(
          !model.connected || model.running || !model.hasBackup)
        Button("Apply pack") { model.run(restore: false) }.buttonStyle(.borderedProminent).tint(
          accent
        )
        .controlSize(.large).disabled(
          !model.connected || model.running
            || (model.personalAndShared.isEmpty && (model.subscription == nil || !model.hasBackup))
            || (model.subscription != nil && (!model.libraryReady || model.refreshing))
        )
      }.padding(.horizontal, 24).padding(.vertical, 16)
    }.frame(minWidth: 785, minHeight: 566).disabled(model.busy)
      .sheet(item: $model.sheet) { kind in SheetView(model: model, sheet: kind).disabled(model.busy)
      }
  }
}
struct QuickPicker: View {
  @ObservedObject var model: Model
  var onPick: (() -> Void)? = nil
  @FocusState private var searching: Bool
  @Environment(\.openWindow) var openWindow
  func select(_ map: Mapping) {
    model.copy(map)
    onPick?()
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("EmoteSwap").font(.title3.bold())
        Spacer()
        if let onPick {
          Button("Close") { onPick() }.keyboardShortcut(.cancelAction)
        } else {
          Button("Edit pack") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
          }
        }
      }
      TextField("Find by alias or emoji", text: $model.aliasFilter).textFieldStyle(.roundedBorder)
        .focused($searching)
        .onSubmit { if let first = model.filteredMaps.first { select(first) } }
        .onExitCommand { onPick?() }
      ScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
          ForEach(model.filteredMaps) { m in
            Button {
              select(m)
            } label: {
              VStack {
                Picture(image: model.preview(m), animate: m.animate).frame(
                  width: 38, height: 38)
                Text(m.label).lineLimit(1).font(.caption)
              }.frame(maxWidth: .infinity).padding(.vertical, 8).background(
                .quaternary, in: RoundedRectangle(cornerRadius: 10))
            }.help(m.label + " · " + slotTitle(m.id)).buttonStyle(.plain)
          }
        }
        if model.filteredMaps.isEmpty { Text("No matching emoji").foregroundStyle(.secondary) }
      }.frame(
        height: min(
          285,
          CGFloat(
            max(
              1,
              ((onPick == nil ? model.filteredMaps.count : model.personalAndShared.count) + 3) / 4
            ) * 90)))
      Divider()
      HStack {
        Text(model.copied.isEmpty ? "Return copies the first match · ⌘V to paste" : model.copied)
          .font(
            .caption
          ).foregroundStyle(.secondary).lineLimit(1)
        Spacer()
        if onPick == nil { Button("Quit") { NSApp.terminate(nil) }.disabled(model.busy || model.restartRequest != nil) }
      }
    }.padding(16).frame(width: 355)
      .onAppear {
        model.aliasFilter = ""
        model.copied = ""
        searching = true
      }
  }
}
@main struct EmoteSwap: App {
  @StateObject private var model = Model()
  var body: some Scene {
    Window("EmoteSwap 2.8.1", id: "main") { DesktopView(model: model) }
      .defaultSize(width: 1080, height: 770)
      .commands {
        CommandGroup(replacing: .newItem) {}
        CommandGroup(replacing: .appTermination) {
          Button("Quit EmoteSwap") { NSApp.terminate(nil) }
            .keyboardShortcut("q").disabled(model.busy || model.restartRequest != nil)
        }
      }
    MenuBarExtra("EmoteSwap", systemImage: "face.smiling.inverse") { QuickPicker(model: model) }
      .menuBarExtraStyle(.window)
  }
}
