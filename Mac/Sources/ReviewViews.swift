import AppKit
import SwiftUI

struct ReviewList: View {
  @ObservedObject var model: Model
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Your approval publishes one complete update.").foregroundStyle(.secondary)
        Spacer()
        Button("Refresh") { model.refreshLibrary() }.disabled(
          model.refreshing || model.loadingReviews)
      }
      if model.loadingReviews {
        Spacer()
        ProgressView("Opening suggestions…").frame(maxWidth: .infinity)
        Spacer()
      } else if model.reviews.isEmpty {
        ContentUnavailableView(
          "No suggestions yet", systemImage: "tray",
          description: Text(
            "When someone suggests a change in EmoteSwap, it appears here for your review."))
      } else {
        ScrollView {
          LazyVStack(spacing: 12) {
            ForEach(model.reviews) { item in
              ReviewCard(model: model, item: item)
            }
          }.padding(.trailing, 8)
        }
        HStack {
          Text(
            "Showing \(model.reviewOffset+1)–\(model.reviewOffset+model.reviews.count) of \(model.inboxFiles.count)"
          )
          .foregroundStyle(.secondary).font(.caption)
          Spacer()
          Button("Previous") { model.loadReviews(page: model.reviewOffset - 5) }.disabled(
            model.reviewOffset == 0)
          Button("Next") { model.loadReviews(page: model.reviewOffset + 5) }.disabled(
            model.reviewOffset + 5 >= model.inboxFiles.count)
        }
      }
    }
  }
}

struct ReviewCard: View {
  @ObservedObject var model: Model
  let item: ReviewItem
  @ViewBuilder private func thumbnail(_ m: Mapping?, _ empty: String) -> some View {
    VStack(spacing: 5) {
      if let m {
        Picture(image: model.preview(m), animate: m.animate).frame(width: 48, height: 48)
        Text(m.label).lineLimit(1).truncationMode(.middle).font(.caption)
      } else {
        Text(empty).font(.system(size: 32)).frame(height: 48)
        Text("Standard").font(.caption).foregroundStyle(.secondary)
      }
    }.frame(width: 84)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let request = item.suggestion, let current = model.subscription?.index {
        let old = current.items[request.slot]?.mapping
        let other = request.destination.flatMap { current.items[$0]?.mapping }
        let conflict = request.conflict(in: current)
        HStack(spacing: 10) {
          thumbnail(old, characters[request.slot] ?? "·")
          if request.kind != .rename {
            Image(systemName: request.otherBefore == nil ? "arrow.right" : "arrow.left.arrow.right")
              .foregroundStyle(.secondary)
            if let next = request.destination {
              thumbnail(other, characters[next] ?? "·")
            } else {
              thumbnail(item.picture, characters[request.slot] ?? "·")
            }
          }
          VStack(alignment: .leading, spacing: 6) {
            Text(request.title).font(.headline).lineLimit(2)
            Text(request.subtitle).font(.callout).foregroundStyle(.secondary)
            if let conflict {
              Label(conflict, systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.orange).fixedSize(
                  horizontal: false, vertical: true)
            }
          }
          Spacer()
        }
        HStack {
          Button("Decline…", role: .destructive) { model.decide(item, approve: false) }
          Spacer()
          if request.kind == .artwork {
            Button("Choose free slot…") { model.beginChoosing(.redirect, alternate: item) }
          }
          Button("Approve…") { model.decide(item, approve: true) }
            .buttonStyle(.borderedProminent).tint(accent).disabled(conflict != nil)
        }.disabled(!model.canPropose || !model.suggestionsWritable)
      } else {
        Label(
          "Couldn’t verify this submission. Check OneDrive and refresh.",
          systemImage: "exclamationmark.triangle"
        )
        .foregroundStyle(.orange)
      }
    }.frame(maxWidth: .infinity, alignment: .leading).padding(14).background(
      .background, in: RoundedRectangle(cornerRadius: 12)
    )
    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.13)))
  }
}
