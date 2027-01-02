#if INTERNAL
  import HONOMEDesign
  import SwiftUI

  /// Stands in for iOS's photo picker in the patterns. The OS draws the real one, over the app.
  struct PickLibraryStandIn: View {
    let photos: [(key: String, image: UIImage?)]
    /// In the order they were chosen, which is the number on each.
    let chosen: [String]

    private static let gap: CGFloat = 2

    var body: some View {
      NavigationStack {
        ScrollView {
          LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: Self.gap), count: 3),
            spacing: Self.gap
          ) {
            ForEach(Array(photos.enumerated()), id: \.offset) { _, photo in
              Color.surface
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                  if let image = photo.image { Image(uiImage: image).resizable().scaledToFill() }
                }
                .clipped()
                .overlay(alignment: .bottomTrailing) {
                  if let index = chosen.firstIndex(of: photo.key) { number(index + 1) }
                }
            }
          }
        }
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button(role: .close) {}.tint(.primary) }
          ToolbarItem(placement: .principal) {
            Picker(Copy.photos, selection: .constant(0)) {
              Text(verbatim: Copy.photos).tag(0)
              Text(verbatim: Copy.collections).tag(1)
            }
            .pickerStyle(.segmented)
            .fixedSize()
          }
          ToolbarItem(placement: .confirmationAction) {
            Button(role: .confirm) {}.accessibilityIdentifier("picker.done")
          }
          ToolbarItem(placement: .bottomBar) { symbol("ellipsis") }
          ToolbarSpacer(.flexible, placement: .bottomBar)
          ToolbarItem(placement: .bottomBar) {
            VStack(spacing: 0) {
              Text(verbatim: Copy.chosen(chosen.count)).font(.footnote.weight(.semibold))
              HStack(spacing: Tokens.Space.space1) {
                Image(systemName: "location.fill")
                Text(verbatim: Copy.withPlaces)
              }
              .font(.caption2)
            }
            .fixedSize()
            .padding(.horizontal, Tokens.Space.space3)
          }
          ToolbarSpacer(.flexible, placement: .bottomBar)
          ToolbarItem(placement: .bottomBar) { symbol("magnifyingglass") }
        }
        .navigationBarTitleDisplayMode(.inline)
      }
      .tint(.gold)
    }

    private func symbol(_ name: String) -> some View {
      Button {
      } label: {
        Image(systemName: name)
      }
      .tint(.primary)
    }

    private func number(_ number: Int) -> some View {
      Image(systemName: "\(number).circle.fill")
        .symbolRenderingMode(.palette)
        .foregroundStyle(.white, .gold)
        .font(.title2)
        .background(.white, in: .circle.inset(by: -1))
        .padding(Tokens.Space.space2)
    }

    /// The words iOS shows, as they stand on iOS 27.
    private enum Copy {
      static let photos = "写真"  // check-literals: allow stand-in for the OS picker
      static let collections = "コレクション"  // check-literals: allow stand-in for the OS picker
      static let withPlaces = "位置情報を含む"  // check-literals: allow stand-in for the OS picker

      static func chosen(_ count: Int) -> String {
        "選択項目を表示（\(count)項目）"  // check-literals: allow stand-in for the OS picker
      }
    }
  }
#endif
