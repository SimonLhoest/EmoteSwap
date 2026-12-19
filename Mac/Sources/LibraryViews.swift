import AppKit
import SwiftUI

struct LibraryBar: View {
  @ObservedObject var model: Model
  var body: some View {
    HStack(spacing: 12) {
      ZStack {
        RoundedRectangle(cornerRadius: 10).fill(Color.teal.opacity(0.13))
        Image(systemName: model.syncProblem ? "exclamationmark.icloud" : "person.2.fill")
          .font(.system(size: 16, weight: .medium))
          .foregroundStyle(model.syncProblem ? Color.orange : Color.teal)
      }.frame(width: 36, height: 36)
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 7) {
          Text(model.subscription == nil ? "Shared library" : "Shared · " + model.roleName).font(
            .headline)
          if model.subscription != nil {
            if model.refreshing {
              Text("Checking…").font(.caption).foregroundStyle(.secondary)
            } else if let last = model.checkTime {
              Text("Checked " + last.formatted(date: .omitted, time: .shortened)).font(.caption)
                .foregroundStyle(.secondary)
            }
          }
        }
        Text(model.libraryHint).font(.callout).foregroundStyle(.secondary).lineLimit(2)
      }
      Spacer()
      if model.publisher && model.suggestionsWritable {
        Button {
          model.openInbox()
        } label: {
          Label("Suggestions \(model.inboxFiles.count)", systemImage: "tray")
        }
      } else if model.subscription?.index.seal != nil && !model.suggestionsWritable {
        Button(model.publisher ? "Set up inbox…" : "Connect suggestions…") {
          if model.publisher { model.sheet = .library } else { model.chooseInbox() }
        }.disabled(!model.libraryReady || model.refreshing)
      }
      if model.subscription != nil {
        Button {
          model.refreshLibrary()
        } label: {
          Image(systemName: "arrow.clockwise")
        }.disabled(model.refreshing).help("Check the synced folder now")
      }
      Button(model.subscription == nil ? "Connect library…" : "Manage…") { model.sheet = .library }
    }
    .padding(.horizontal, 6)
  }
}
struct LibraryOptions: View {
  @ObservedObject var model: Model
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 19) {
        if let connection = model.subscription {
          VStack(alignment: .leading, spacing: 6) {
            Label("Approved library · \(model.sharedCount) emoji", systemImage: "person.2.fill")
              .font(
                .title3.bold())
            Text(model.syncNote).foregroundStyle(.secondary).fixedSize(
              horizontal: false, vertical: true)
            if let url = model.libraryLease?.url {
              Text(url.path).font(.caption.monospaced()).textSelection(.enabled).lineLimit(3)
            }
            HStack {
              Button("Check now") { model.refreshLibrary() }.disabled(model.refreshing)
              if let folder = model.libraryLease?.url {
                Button("Show folder") { NSWorkspace.shared.open(folder) }
              }
              Button("Reconnect…") { model.connectLibrary() }.disabled(model.refreshing)
            }.padding(.top, 5)
          }
          if let seal = connection.index.seal {
            Divider()
            VStack(alignment: .leading, spacing: 7) {
              Label("Suggestions folder", systemImage: "tray").font(.headline)
              if connection.suggestions != nil {
                if let path = model.suggestionsLease?.url {
                  Text(path.path).font(.caption.monospaced()).textSelection(.enabled).lineLimit(3)
                }
                Text(model.suggestionsNote).foregroundStyle(
                  model.suggestionsWritable ? Color.secondary : Color.orange)
                HStack {
                  Button("Reconnect suggestions…") { model.chooseInbox() }
                  if let path = model.suggestionsLease?.url {
                    Button("Show suggestions") { NSWorkspace.shared.open(path) }
                  }
                  Button("Disconnect suggestions") { model.disconnectInbox() }
                }
              } else {
                if model.publisher, let url = model.libraryLease?.url {
                  Text(
                    "Create “" + url.lastPathComponent
                      + " Suggestions” next to the library. You’ll choose who can edit it in OneDrive."
                  ).fixedSize(horizontal: false, vertical: true)
                  HStack {
                    Button("Create suggestions folder") { model.makeSiblingInbox() }.buttonStyle(
                      .borderedProminent
                    ).tint(accent)
                    Button("Choose another folder…") { model.chooseInbox() }
                  }
                } else {
                  Text(
                    "Optional. Connect the separate folder with Can edit to propose new emoji and changes. You can follow the library without it."
                  ).fixedSize(horizontal: false, vertical: true)
                  Button("Connect suggestions…") { model.chooseInbox() }
                }
              }
            }.disabled(!model.libraryReady || model.refreshing)
            Divider()
            VStack(alignment: .leading, spacing: 6) {
              Text(model.roleName + " · Release \(seal.generation)").font(.headline)
              Text(
                model.publisher
                  ? "Only this Mac can publish. Send this code separately so colleagues can verify their first connection."
                  : "The approved library only needs Can view. Verify this code with the publisher."
              )
              HStack {
                Text(seal.fingerprint).font(.system(.caption, design: .monospaced)).textSelection(
                  .enabled)
                Button("Copy code") {
                  NSPasteboard.general.clearContents()
                  NSPasteboard.general.setString(seal.fingerprint, forType: .string)
                }
              }
              if model.publisher {
                Text(
                  "Give colleagues Can view on the approved library. Grant Can edit only on the separate suggestions folder."
                ).font(.callout).fixedSize(horizontal: false, vertical: true)
                Text(
                  "Your private key is in ~/Library/Application Support/EmoteSwap/Publisher keys. Never share that folder."
                ).font(.caption).foregroundStyle(.secondary)
              }
            }
          } else {
            Text(
              "Only the owner should enable approvals. This Mac will publish the library. Set up the separate suggestions folder afterwards."
            )
            Button("Enable approvals on this Mac…") { model.enableApprovals() }
              .disabled(!model.libraryReady || model.refreshing || !model.folderWritable)
          }
          Divider()
          Toggle(
            "Auto-apply when Teams closes",
            isOn: Binding(
              get: { model.subscription?.autoApply ?? false }, set: { model.setAutomatic($0) }
            )
          ).toggleStyle(.switch).font(.headline)
          Text(
            connection.autoApply
              ? "Only shared changes install automatically. Full color prepares six image sizes for compatible emoji."
              : "Updates appear in the picker. Use Apply pack to install shared and personal images together."
          )
          .foregroundStyle(.secondary)
          if !model.connected && connection.autoApply {
            Button("Choose Cache…") {
              model.sheet = nil
              model.choose()
            }
          }
          Text(
            "Shared assignments take priority. Personal emoji stay on your Mac unless you submit or publish them."
          )
          Button("Disconnect this Mac…") { model.disconnectLibrary() }.disabled(model.refreshing)
        } else {
          Text("Connect once, then add emoji together.").font(.title3.bold())
          Label(
            "Open your team’s shared folder in OneDrive or SharePoint. Sync it so you can select the actual folder in Finder.",
            systemImage: "1.circle")
          Label(
            "Choose the folder containing EmoteSwap.library.json. For a new group, choose an empty shared folder.",
            systemImage: "2.circle")
          Label(
            "Connect the Teams cache and leave EmoteSwap running in the menu bar. Contributors can suggest changes. The publisher reviews them in Suggestions.",
            systemImage: "3.circle")
          HStack {
            Button("Choose synced folder…") { model.connectLibrary() }.buttonStyle(
              .borderedProminent
            ).tint(accent).controlSize(.large)
            Link(
              "OneDrive setup",
              destination: URL(
                string:
                  "https://support.microsoft.com/en-us/onedrive/sync/sharepoint-training/sync-sharepoint-files-and-folders"
              )!)
          }
          if model.syncProblem { Text(model.syncNote).foregroundStyle(.orange) }
        }
        Text(
          "EmoteSwap checks this folder every 15 seconds while it is open. OneDrive handles delivery and access. It can take longer for a change to reach another computer."
        )
        .font(.callout).foregroundStyle(.secondary)
      }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 6)
    }
  }
}
