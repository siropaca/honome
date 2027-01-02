import HONOMEDesign
import SwiftUI

/// The projected meal and the choice to start a new one.
struct RecordMealControl: View {
  let title: LocalizedStringResource
  let count: Int?
  let joins: Bool
  var ground: GlassPanel.Ground = .photo
  let select: (Bool) -> Void

  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.colorScheme) private var colorScheme

  private var selectionOpacity: Double {
    ground == .page && colorScheme == .light
      ? Tokens.Opacity.selectedOnLightPaperGlass : Tokens.Opacity.selectedOnGlass
  }

  var body: some View {
    if let count {
      HStack(spacing: 0) {
        side(title, count: count, selected: joins, new: false)
        side(.mealFresh, selected: !joins, new: true)
      }
      .padding(Tokens.Space.space1)
      .modifier(GlassPanel(ground: ground))
    } else {
      Self.fixedTitle(Text(.mealFresh), ground: ground)
    }
  }

  /// `opens` adds the arrow of a title that opens what can be done with its meal.
  static func fixedTitle(_ title: Text, ground: GlassPanel.Ground, opens: Bool = false)
    -> some View
  {
    HStack(spacing: Tokens.Space.space1) {
      title
        .lineLimit(1)
        .textStyle(
          Tokens.Typography.footnoteStrong, placeCap: Tokens.Typography.compactControlTextCap)
      if opens { Chevron(direction: .down) }
    }
    .padding(.horizontal, Tokens.Space.space4)
    .frame(minHeight: Tokens.Touch.touchLeast)
    .modifier(GlassPanel(ground: ground))
  }

  /// Shows the ordinal as one text run and keeps it readable when large type hides it.
  private func side(
    _ title: LocalizedStringResource, count: Int? = nil, selected: Bool, new: Bool
  ) -> some View {
    let token = selected ? Tokens.Typography.footnoteBold : Tokens.Typography.footnoteMedium
    let cap = Tokens.Typography.compactControlTextCap
    return Button {
      select(new)
    } label: {
      Group {
        if let count, textSize <= .large {
          JapaneseCounter.display(
            RecordWords.line(
              [String(localized: title), RecordWords.count(count, .mealDishOrder)], separator: " "),
            pointSize: token.size * token.scale(at: textSize, placeCap: cap))
        } else {
          Text(title)
        }
      }
      .lineLimit(1)
      .textStyle(token, placeCap: cap)
      .foregroundStyle(selected ? Color.ink : .inkSecondary)
      .padding(.horizontal, Tokens.Space.space3)
      .frame(height: Tokens.Touch.touchLeast - 2 * Tokens.Space.space1)
      .background(
        selected ? Color.ink.opacity(selectionOpacity) : .clear, in: Capsule())
    }
    .buttonStyle(PressStyle.words)
    .accessibilityIdentifier(new ? "record.meal.new" : "record.meal.join")
  }
}

/// The existing place, a muted empty place, or an active measurement.
struct RecordPlaceLabel: View {
  let name: String
  let locating: Bool
  let empty: Bool
  var staticFixture = false

  var body: some View {
    HStack(spacing: Tokens.Layout.iconLabelGap) {
      if locating {
        Spinner(staticFixture: staticFixture)
      } else {
        HonomeIcon(.pin, size: .row).foregroundStyle(.gold)
      }
      Text(verbatim: name)
        .lineLimit(1)
        .textStyle(
          locating ? Tokens.Typography.subhead : Tokens.Typography.name,
          placeCap: Tokens.Typography.compactControlTextCap
        )
        .foregroundStyle(locating ? Color.inkSecondary : empty ? .inkPlaceholder : .ink)
      Chevron(direction: .down)
    }
    .padding(.horizontal, Tokens.Space.space4)
    .frame(height: Tokens.Touch.touchLeast)
    .modifier(GlassPanel(ground: .photo))
  }
}

/// The location explanation shown before the first photo and system question.
struct RecordFirstShot: View {
  let fresh: Bool
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    VStack(spacing: 0) {
      if fresh {
        let token = Tokens.Typography.name
        JapaneseCounter.display(
          String(localized: .cameraFirst),
          pointSize: token.size
            * token.scale(at: textSize, placeCap: Tokens.Typography.compactControlTextCap),
          compactInlineNumber: true
        )
        .textStyle(token, placeCap: Tokens.Typography.compactControlTextCap)
      }
      Text(.cameraFirstNote)
        .textStyle(Tokens.Typography.caption, placeCap: Tokens.Typography.compactControlTextCap)
        .fixedSize(horizontal: false, vertical: true)
    }
    .multilineTextAlignment(.center)
    .padding(.horizontal, Tokens.Space.space3)
    .padding(.vertical, Tokens.Space.space2)
    .modifier(GlassPanel(ground: .photo))
  }
}

/// A preview notice with a secondary line or an action beside the message.
struct RecordPhotoNotice: View {
  let title: LocalizedStringResource
  var detail: String? = nil
  var action: LocalizedStringResource? = nil
  var perform: () -> Void = {}

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: Tokens.Space.space3) {
        lines
        actionButton
      }
      .fixedSize(horizontal: true, vertical: false)
      VStack(spacing: 0) {
        lines
        actionButton
      }
    }
    .padding(.horizontal, Tokens.Space.space4)
    .frame(minHeight: Tokens.Touch.touchLeast)
    .modifier(GlassPanel(ground: .photoNotice))
  }

  private var lines: some View {
    VStack(spacing: 0) {
      Text(title)
      if let detail { Text(verbatim: detail).foregroundStyle(.inkSecondary) }
    }
    .textStyle(Tokens.Typography.footnote)
    .multilineTextAlignment(.center)
    .padding(.vertical, Tokens.Space.space2)
  }

  @ViewBuilder private var actionButton: some View {
    if let action {
      InkTextButton(title: Text(action), action: perform)
    }
  }
}

/// Uses the name step with the bold Mincho face used in the strip.
struct RecordStripName: View {
  let text: Text
  var muted = false
  var body: some View {
    text.textStyle(
      Tokens.Typography.name, placeCap: Tokens.Typography.stripTextCap,
      leading: Tokens.Typography.StripLeading.lines, face: .minchoBold
    )
    .foregroundStyle(muted ? Color.inkPlaceholder : .ink)
    .lineLimit(1)
  }
}

/// The two place tiles share a border, a check, and the same icon and type positions.
struct RecordPlaceTileLabel: View {
  let name: Text
  let icon: HonomeIconName
  let selected: Bool
  var waiting = false
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let stacked = textSize.isAccessibilitySize
    let gap = Tokens.Space.scaled(Tokens.Space.space3, at: textSize)
    let inset = Tokens.Space.scaled(Tokens.Space.space4, at: textSize)
    Group {
      if stacked {
        HStack(spacing: gap) {
          mark
          title.frame(maxWidth: .infinity, alignment: .leading)
          if selected { HonomeIcon(.check, size: .row) }
        }
        .padding(.vertical, Tokens.Space.space1)
        .frame(minHeight: Tokens.Touch.buttonHeight)
      } else {
        VStack(alignment: .leading, spacing: gap) {
          HStack {
            mark
            Spacer(minLength: 0)
            if selected { HonomeIcon(.check, size: .row) }
          }
          title
        }
        .padding(.vertical, inset)
        .frame(minHeight: Tokens.Touch.buttonHeight + 2 * Tokens.Space.space4)
      }
    }
    .padding(.horizontal, inset)
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(
      RoundedRectangle(cornerRadius: Tokens.Radius.radiusField)
        .strokeBorder(selected ? Color.ink : .rule, lineWidth: Tokens.Line.hairline)
    )
    .contentShape(.rect)
  }

  private var mark: some View {
    HonomeIcon(icon, size: .button)
      .foregroundStyle(selected ? Color.ink : .inkSecondary)
  }

  private var title: some View {
    name.textStyle(Tokens.Typography.name).lineLimit(1)
      .foregroundStyle(waiting ? Color.inkSecondary : .ink)
  }
}

/// Rows share the mock’s shop icon, checked state, secondary line and separator.
struct RecordShopRow: View {
  let name: Text
  let icon: HonomeIconName
  var selected = false
  var detail: LocalizedStringResource? = nil
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    HStack(spacing: Tokens.Space.scaled(Tokens.Space.space3, at: textSize)) {
      HonomeIcon(icon, size: .button)
        .foregroundStyle(.inkSecondary)
      VStack(alignment: .leading, spacing: 0) {
        name.textStyle(Tokens.Typography.name)
        if let detail {
          Text(detail).textStyle(Tokens.Typography.caption).foregroundStyle(.inkSecondary)
        }
      }
      Spacer()
      if selected { HonomeIcon(.check, size: .row) }
    }
    .padding(.vertical, Tokens.Space.scaled(Tokens.Space.space2, at: textSize))
    .frame(maxWidth: .infinity, minHeight: Tokens.Touch.buttonHeight, alignment: .leading)
    .contentShape(.rect)
    .overlay(alignment: .bottom) { PaperRule() }
  }
}
