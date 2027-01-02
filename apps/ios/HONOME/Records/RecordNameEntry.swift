import HONOMEDesign
import SwiftUI

/// The name of a dish being recorded: its label, field and example. What can be done with the dish
/// stands at the end of the label's line.
struct RecordNameEntry<Menu: View>: View {
  let id: String
  let fields: RecordNameFields
  let fieldKey: RecordNameFields.Key
  let name: String
  let focused: Bool
  /// The example stays while the field is empty or being written in.
  let showsExample: Bool
  /// Keeps the example's room while it is hidden, so that what is below stays where it is.
  var reservesExample = false
  var editable = true
  let freezesMotion: Bool
  /// The room for the whole entry, when the page has no more to scroll.
  var maximumHeight: CGFloat = .infinity
  let change: (String) -> Void
  let focusChanged: (Bool) -> Void
  let markedNameChanged: (String?) -> Void
  /// Goes to the next name from the keyboard, when there is one.
  var next: (() -> Void)?
  @ViewBuilder let menu: Menu
  @State private var labelHeight: CGFloat = 0
  @State private var exampleHeight: CGFloat = 0

  var body: some View {
    VStack(alignment: .leading, spacing: Tokens.Space.space1) {
      Text(.writeName)
        .textStyle(Tokens.Typography.footnote)
        .foregroundStyle(.inkSecondary)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { labelHeight = $0 }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Reaches past the line without moving the field away from its label.
        .overlay(alignment: .trailing) { menu }
      RecordWriteNameInput(
        id: id, fields: fields, fieldKey: fieldKey, name: name, focused: focused,
        editable: editable, freezesMotion: freezesMotion,
        maximumHeight: maximumHeight - labelHeight - Tokens.Line.hairline - 2
          * Tokens.Space.space1
          - (showsExample || reservesExample ? exampleHeight + Tokens.Space.space1 : 0),
        change: change, focusChanged: focusChanged, markedNameChanged: markedNameChanged,
        next: next
      )
      .frame(maxWidth: .infinity)
      PaperRule()
      if showsExample || reservesExample {
        Text(.writeExample)
          .textStyle(Tokens.Typography.caption)
          .foregroundStyle(.inkSecondary)
          .fixedSize(horizontal: false, vertical: true)
          .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { exampleHeight = $0 }
          .opacity(showsExample ? 1 : 0)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
