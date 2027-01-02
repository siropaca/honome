#if INTERNAL
  import HONOMEDesign
  import HONOMEInternal
  import SwiftUI

  /// An index and side-by-side specimens of the building blocks used by the app.
  struct PartsPage: View {
    @State private var path: [PartsRoute]
    @State private var alertHost = UIViewController()
    @State private var nameFields = RecordNameFields()
    @State private var nameID = UUID()
    @State private var pickNameID = UUID()
    private let samplePhoto: UIImage?

    /// Opens the index or enters a category with the index available on the back path.
    init(start: PartsRoute) {
      _path = State(initialValue: start == .index ? [] : [start])
      samplePhoto = Self.loadPhoto()
    }

    var body: some View {
      NavigationStack(path: $path) {
        page(.index)
          .navigationDestination(for: PartsRoute.self) { page($0) }
      }
    }

    /// Renders the selected category over the app's paper.
    private func page(_ route: PartsRoute) -> some View {
      ScrollView {
        VStack(alignment: .leading, spacing: Tokens.Space.space5) {
          switch route {
          case .index: index
          case .buttons: buttons
          case .marks: marks
          case .rows: rows
          }
        }
        .frame(maxWidth: Tokens.Layout.controlMaxWidth)
        .padding(Tokens.Layout.screenMargin)
        .frame(maxWidth: .infinity)
      }
      .background { PaperBackground().ignoresSafeArea() }
      .navigationTitle(route.title)
      .navigationBarTitleDisplayMode(.inline)
      .accessibilityIdentifier("parts.page" + route.rawValue)
    }

    private var index: some View {
      ForEach(PartsRoute.allCases.filter { $0 != .index }, id: \.self) { route in
        NavigationLink(value: route) {
          VStack(spacing: 0) {
            HStack {
              Text(verbatim: route.title).textStyle(Tokens.Typography.name)
                .foregroundStyle(.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
              Chevron().foregroundStyle(.inkSecondary)
            }
            .frame(minHeight: Tokens.Touch.buttonHeight)
            PaperRule()
          }
          .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("parts.link" + route.rawValue)
      }
    }

    private var buttons: some View {
      Group {
        comparison("RoundGlassButton · " + Copy.normal) { ground in
          RoundGlassButton(icon: .close, ground: ground.buttonGround) {}
            .accessibilityIdentifier("parts.round.normal." + ground.rawValue)
        }
        comparison("RoundGlassButton · " + Copy.disabled) { ground in
          RoundGlassButton(icon: .back, ground: ground.buttonGround) {}
            .disabled(true)
            .accessibilityIdentifier("parts.round.disabled." + ground.rawValue)
        }
        comparison("RoundGlassButton · " + Copy.filled) { ground in
          RoundGlassButton(icon: .check, ground: ground.buttonGround, appearance: .filled) {}
            .accessibilityIdentifier("parts.round.filled." + ground.rawValue)
        }
        comparison("RoundGlassButton · " + Copy.on) { ground in
          RoundGlassButton(icon: .flash, ground: ground.buttonGround, appearance: .on) {}
            .accessibilityIdentifier("parts.round.on." + ground.rawValue)
        }
        comparison("RoundGlassFace · Menu") { ground in
          Menu {
            DishMenuRows(edit: {}, withOthers: {}, apart: {}, remove: {})
          } label: {
            RoundGlassFace(icon: .more, ground: ground.buttonGround)
          }
          .accessibilityIdentifier("parts.round.menu." + ground.rawValue)
        }
        section("RecordWayRows") {
          HStack {
            AddButton(
              stripHeight: Tokens.Touch.touchLeast + AddButton.inset,
              ways: RecordWayRows(origin: .strip, choose: { _ in }))
            Menu {
              RecordWayRows(origin: .earlierMeal, choose: { _ in })
            } label: {
              Label {
                Text(.mealAdd)
              } icon: {
                HonomeIcon(.plus, size: .row)
              }
            }
            .menuOrder(.fixed)
            .foregroundStyle(.gold)
          }
        }
        wideExample(.filled, name: "filled", title: Copy.save, icon: .camera)
        wideExample(.quiet, name: "quiet", title: Copy.cancel)
        wideExample(.destructive, name: "destructive", title: Copy.remove)
        wideExample(.photo, name: "photo", title: Copy.retake)
        comparison("WideButton · " + Copy.waiting) { ground in
          WideButton(title: Text(verbatim: Copy.save), waiting: true) {}
            .accessibilityIdentifier("parts.wide.waiting." + ground.rawValue)
        }
        comparison("InkTextButton · gold / shu") { ground in
          VStack(spacing: 0) {
            InkTextButton(title: Text(verbatim: Copy.edit), icon: .edit) {}
              .accessibilityIdentifier("parts.ink.gold." + ground.rawValue)
            InkTextButton(title: Text(verbatim: Copy.remove), tone: .shu) {}
              .accessibilityIdentifier("parts.ink.shu." + ground.rawValue)
            InkTextButton(title: Text(verbatim: Copy.edit)) {}
              .disabled(true)
              .accessibilityIdentifier("parts.ink.disabled." + ground.rawValue)
          }
        }
        comparison("PressStyle · fill / words") { ground in
          VStack(spacing: Tokens.Space.space2) {
            Button(action: {}) {
              Text(verbatim: Copy.filled)
                .foregroundStyle(.paper)
                .padding(Tokens.Space.space2)
                .background(.ink, in: .capsule)
            }
            .buttonStyle(PressStyle.fill)
            .accessibilityIdentifier("parts.press.fill." + ground.rawValue)
            Button(action: {}) { Text(verbatim: Copy.words).foregroundStyle(.ink) }
              .buttonStyle(PressStyle.words)
              .accessibilityIdentifier("parts.press.words." + ground.rawValue)
          }
        }
      }
    }

    private var marks: some View {
      Group {
        comparison("Chevron · right / down") { ground in
          HStack(spacing: Tokens.Space.space3) {
            Chevron().accessibilityIdentifier("parts.chevron.right." + ground.rawValue)
            Chevron(direction: .down).accessibilityIdentifier(
              "parts.chevron.down." + ground.rawValue)
          }
          .foregroundStyle(.ink)
        }
        comparison("MoreDots") { ground in
          MoreDots().foregroundStyle(.ink)
            .accessibilityIdentifier("parts.more." + ground.rawValue)
        }
        comparison("Spinner") { ground in
          Spinner(staticFixture: LaunchOptions.freezesPatternMotion)
            .accessibilityIdentifier("parts.spinner." + ground.rawValue)
        }
        comparison("ZoomMark") { ground in
          ZoomMark().frame(minHeight: 80, alignment: .bottomTrailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityIdentifier("parts.zoom." + ground.rawValue)
        }
        comparison("SheetGrabber") { ground in
          SheetGrabber().accessibilityIdentifier("parts.grabber." + ground.rawValue)
        }
        section("HonomeIcon") {
          LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 130))], spacing: Tokens.Space.space3
          ) {
            ForEach(HonomeIconName.allCases, id: \.self) { icon in
              VStack(spacing: Tokens.Space.space1) {
                HStack(spacing: 0) {
                  ForEach(SampleGround.allCases, id: \.self) { ground in
                    HonomeIcon(icon, size: .row)
                      .foregroundStyle(.ink)
                      .frame(maxWidth: .infinity)
                      .frame(height: Tokens.Touch.touchLeast)
                      .background { surface(ground) }
                  }
                }
                Text(verbatim: icon.rawValue).textStyle(Tokens.Typography.footnote)
                  .foregroundStyle(.inkSecondary)
              }
              .accessibilityIdentifier("parts.icon." + icon.rawValue)
            }
          }
        }
      }
    }

    private var rows: some View {
      Group {
        section("EmptyPhotoFrame") {
          EmptyPhotoFrame()
        }
        section("DishNameField") {
          NameSample()
          PaperRule()
        }
        section("KeptWordsAlert") {
          VStack(alignment: .leading, spacing: Tokens.Space.space2) {
            InkTextButton(title: Text(.dishDiscardAsk)) {
              alertHost.present(KeptWordsAlert.discard(resume: {}, discard: {}), animated: true)
            }
            InkTextButton(title: Text(.dishFailed)) {
              alertHost.present(
                KeptWordsAlert.failed(
                  words: String(localized: .writeExample), message: .dishFailedNote, retry: {},
                  copyFailed: {}, close: {}),
                animated: true)
            }
          }
          .background { AlertHost(controller: alertHost) }
        }
        comparison("RecordMealControl", stacked: true) { ground in
          RecordMealControl(
            title: .mealNow, count: 3, joins: true,
            ground: ground == .photo ? .photo : .page, select: { _ in })
        }
        comparison("PhotoPrint · PhotoOverflowCount") { _ in
          PhotoPrint(image: samplePhoto.map { Image(uiImage: $0) })
            .overlay { PhotoOverflowCount(count: 3) }
            .frame(width: 124, height: 124)
        }
        comparison("PhotoPlaceholder", stacked: true) { ground in
          HStack(spacing: Tokens.Space.space2) {
            ForEach(
              [DaysPhoto.State.waiting, .offline, .down, .elsewhere, .lost], id: \.rawValue
            ) { state in
              PhotoPrint(state: state, name: Copy.heading)
                .frame(width: 54, height: 54)
            }
          }
          .environment(\.colorScheme, ground == .paper ? .light : .dark)
        }
        comparison("DishSlip", stacked: true) { ground in
          HStack(spacing: Tokens.Space.space2) {
            DishSlip(name: nil, width: 44)
            DishSlip(name: String(localized: .placeField), width: 108)
          }
          .environment(\.colorScheme, ground == .paper ? .light : .dark)
        }
        section("RecordPlaceLine") {
          RecordPlaceLine(
            id: "parts.placeLine", place: .init(name: Copy.heading, kind: .shop), change: {})
        }
        section("ArrangeEntry") {
          ArrangeEntry(id: "parts.arrangeEntry") {}
        }
        section("RecordDishEntry") {
          RecordDishEntry(width: Tokens.Layout.controlMaxWidth) { side in
            EmptyPhotoFrame(width: side)
          } name: { _ in
            RecordNameEntry(
              id: "parts.dishEntry", fields: nameFields, fieldKey: .init(.write, nameID),
              name: "", focused: false, showsExample: true,
              editable: false, freezesMotion: true, change: { _ in }, focusChanged: { _ in },
              markedNameChanged: { _ in }, menu: { EmptyView() })
          }
        }
        section("RecordPickDishRow") {
          RecordPickDishRow(
            dish: .init(print: .init(id: pickNameID, image: samplePhoto?.cgImage)),
            nameFields: nameFields,
            width: Tokens.Layout.controlMaxWidth, focused: false, editable: false,
            freezesMotion: true,
            actions: .init(menu: .init(withOthers: {}, leaveOut: {})))
        }
        section("SpreadSummaryRow") {
          ForEach([false, true], id: \.self) { opened in
            SpreadSummaryRow(
              name: String(localized: .placeField), opened: opened,
              bindingInset: Tokens.Layout.screenMargin, open: {}
            ) {
              let side = SpreadSummaryRow<EmptyView>.pictureSide
              PhotoPrint(image: samplePhoto.map { Image(uiImage: $0) })
                .frame(width: side, height: side)
            }
          }
        }
        section("PhotoNoteRow") {
          PhotoNoteRow(
            words: String(localized: .pickRecorded),
            action: ("parts.photoNote", .pickShowRecord, {})
          ) {
            let side = PhotoNoteRow<EmptyView>.leadSide
            PhotoPrint(image: samplePhoto.map { Image(uiImage: $0) })
              .frame(width: side, height: side)
          }
        }
        section("SecondPhotoPrint") {
          PhotoPrint(image: samplePhoto.map { Image(uiImage: $0) })
            .frame(width: 124, height: 124)
            .overlay(alignment: .bottomLeading) {
              SecondPhotoPrint(
                photos: (0..<3).map { _ in .init(id: UUID(), image: samplePhoto?.cgImage) })
            }
        }
        section("DishCardPhotoChoice") {
          ForEach([nil, .loading, .failed], id: \.self) {
            (wait: DishCardPhotoChoice.Wait?) in
            DishCardPhotoChoice(wait: wait) {}.frame(height: 2 * Tokens.EmptyPhotoFrame.side)
          }
        }
        comparison("MealHeading") { _ in
          MealHeading(
            when: String(localized: .mealToday), place: String(localized: .placeNone), muted: true)
        }
        comparison("GlassPanel · page / photo") { ground in
          glassLabel(ground == .photo ? .photo : .page)
            .accessibilityIdentifier("parts.glass.panel." + ground.rawValue)
        }
        comparison("GlassPanel · photoNotice") { ground in
          glassLabel(.photoNotice)
            .accessibilityIdentifier("parts.glass.notice." + ground.rawValue)
        }
        comparison("TopToast", stacked: true) { ground in
          TopToast(
            notice: AppNotice(message: .stripRemoved),
            ground: ground == .photo ? .photoNotice : .page, close: {}
          )
          .environment(\.colorScheme, ground == .paper ? .light : .dark)
        }
        comparison("PaperRule") { ground in
          VStack(spacing: Tokens.Space.space2) {
            PaperRule()
            PaperRule(strong: true)
          }
          .accessibilityIdentifier("parts.rule." + ground.rawValue)
        }
        comparison("SectionHeading") { ground in
          SectionHeading(title: Text(verbatim: Copy.heading))
            .accessibilityIdentifier("parts.heading." + ground.rawValue)
        }
        comparison("NoticeRow · " + Copy.normal, stacked: true) { ground in
          NoticeRow(icon: .info, title: Copy.noticeTitle, note: Copy.noticeNote)
            .accessibilityIdentifier("parts.notice.normal." + ground.rawValue)
        }
        comparison("NoticeRow · " + Copy.opens, stacked: true) { ground in
          NoticeRow(icon: .wifiOff, title: Copy.noticeTitle, note: Copy.noticeNote, open: {})
            .accessibilityIdentifier("parts.notice.open." + ground.rawValue)
        }
        comparison("NoticeRow · " + Copy.caution, stacked: true) { ground in
          NoticeRow(icon: .caution, title: Copy.noticeTitle, note: Copy.noticeNote, caution: true)
            .accessibilityIdentifier("parts.notice.caution." + ground.rawValue)
        }
        comparison("OpeningRow") { ground in
          OpeningRow(action: {}) {
            Text(verbatim: Copy.settings).textStyle(Tokens.Typography.body)
          }
          .accessibilityIdentifier("parts.opening." + ground.rawValue)
        }
        comparison("RailPlace · page") { ground in
          railExample(ground: ground, placement: .page(edge: .trailing, safeTop: 0))
            .accessibilityIdentifier("parts.rail.page." + ground.rawValue)
        }
        comparison("RailPlace · Duo") { ground in
          railExample(ground: ground, placement: .duo)
            .accessibilityIdentifier("parts.rail.duo." + ground.rawValue)
        }
      }
    }

    /// Shows an enabled and disabled action in the same style on both grounds.
    private func wideExample(
      _ kind: WideButton.Kind, name: String, title: String, icon: HonomeIconName? = nil
    ) -> some View {
      comparison("WideButton · " + name) { ground in
        VStack(spacing: Tokens.Space.space2) {
          WideButton(title: Text(verbatim: title), kind: kind, icon: icon, tight: true) {}
            .accessibilityIdentifier("parts.wide." + name + ".normal." + ground.rawValue)
          WideButton(title: Text(verbatim: title), kind: kind, icon: icon, tight: true) {}
            .disabled(true)
            .accessibilityIdentifier("parts.wide." + name + ".disabled." + ground.rawValue)
        }
      }
    }

    /// Puts the same short message in each treatment of the glass panel.
    private func glassLabel(_ ground: GlassPanel.Ground) -> some View {
      Text(verbatim: Copy.noticeTitle)
        .textStyle(Tokens.Typography.footnote)
        .foregroundStyle(.ink)
        .multilineTextAlignment(.center)
        .padding(Tokens.Space.space2)
        .modifier(GlassPanel(ground: ground))
    }

    /// Draws the preferred edge or the rail with a reserved region over the upper button slot.
    private func railExample(ground: SampleGround, placement: RailPlace.Placement) -> some View {
      GeometryReader { geometry in
        let regions: [CGRect] =
          if case .duo = placement {
            [CGRect(x: geometry.size.width - 72, y: 132, width: 64, height: 36)]
          } else {
            []
          }
        ForEach(regions, id: \.origin.y) { region in
          RoundedRectangle(cornerRadius: Tokens.Radius.radiusSlip)
            .fill(.ink)
            .frame(width: region.width, height: region.height)
            .position(x: region.midX, y: region.midY)
        }
        if let center = RailPlace.center(
          in: geometry.size, placement: placement, occlusions: regions
        ) {
          RoundGlassFace(icon: .close, ground: ground.buttonGround)
            .position(center)
        }
      }
      .frame(height: railExampleHeight(placement))
    }

    /// Gives each diagram enough room to show the control at its actual offset.
    private func railExampleHeight(_ placement: RailPlace.Placement) -> CGFloat {
      switch placement {
      case .page: 52
      case .duo: 220
      }
    }

    /// Groups a specimen under its Swift type name and labels its two backgrounds.
    private func comparison<Content: View>(
      _ title: String, stacked: Bool = false,
      @ViewBuilder content: @escaping (SampleGround) -> Content
    ) -> some View {
      section(title) {
        let layout =
          stacked
          ? AnyLayout(VStackLayout(spacing: Tokens.Space.space2))
          : AnyLayout(HStackLayout(alignment: .top, spacing: Tokens.Space.space2))
        layout {
          ForEach(SampleGround.allCases, id: \.self) { ground in
            VStack(alignment: .leading, spacing: Tokens.Space.space1) {
              Text(verbatim: ground.title).textStyle(Tokens.Typography.footnote)
                .foregroundStyle(.inkSecondary)
              content(ground)
                .frame(maxWidth: .infinity, minHeight: Tokens.Touch.touchLeast)
                .padding(Tokens.Space.space2)
                .background { surface(ground) }
            }
          }
        }
      }
    }

    /// Labels the group with the name used by callers in Swift.
    private func section<Content: View>(
      _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
      VStack(alignment: .leading, spacing: Tokens.Space.space2) {
        Text(verbatim: title).textStyle(Tokens.Typography.heading).foregroundStyle(.ink)
        content()
      }
    }

    /// Fills a sample with paper or a crop of the bundled pattern photograph.
    private func surface(_ ground: SampleGround) -> some View {
      GeometryReader { geometry in
        if ground == .photo, let samplePhoto {
          Image(uiImage: samplePhoto)
            .resizable()
            .scaledToFill()
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        } else {
          PaperBackground()
        }
      }
      .clipShape(.rect(cornerRadius: Tokens.Radius.radiusPhoto))
      .allowsHitTesting(false)
    }

    /// Loads an existing record fixture, falling back to an already bundled film still.
    private static func loadPhoto() -> UIImage? {
      let url =
        Bundle.main.url(forResource: "record-fixture-print-ramen", withExtension: "jpg")
        ?? Bundle.main.url(forResource: "days-ramen", withExtension: "jpg", subdirectory: "Film")
      return url.flatMap { UIImage(contentsOfFile: $0.path) }
    }
  }

  private struct NameSample: UIViewRepresentable {
    func makeUIView(context: Context) -> DishNameField {
      let field = DishNameField()
      field.configure(placeholder: .dishNameAdd, returnKey: .done)
      field.isEditable = false
      field.isSelectable = false
      return field
    }

    func updateUIView(_ field: DishNameField, context: Context) {
      field.updateStyle(at: context.environment.dynamicTypeSize)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: DishNameField, context: Context)
      -> CGSize?
    {
      guard let width = proposal.width else { return nil }
      return CGSize(
        width: width, height: uiView.lineHeight(at: context.environment.dynamicTypeSize))
    }
  }

  private struct AlertHost: UIViewControllerRepresentable {
    let controller: UIViewController

    func makeUIViewController(context: Context) -> UIViewController { controller }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
  }

  private enum SampleGround: String, CaseIterable {
    case paper
    case photo

    var title: String {
      switch self {
      case .paper: "紙の上"  // check-literals: allow internal component gallery
      case .photo: "写真の上"  // check-literals: allow internal component gallery
      }
    }

    var buttonGround: RoundGlassFace.Ground { self == .photo ? .photo : .page }
  }

  extension PartsRoute {
    fileprivate var title: String {
      switch self {
      case .index: "部品の一覧"  // check-literals: allow internal component gallery
      case .buttons: "ボタン"  // check-literals: allow internal component gallery
      case .marks: "記号と目印"  // check-literals: allow internal component gallery
      case .rows: "面と行"  // check-literals: allow internal component gallery
      }
    }
  }

  private enum Copy {
    static let normal = "ふつう"  // check-literals: allow internal component gallery
    static let disabled = "無効"  // check-literals: allow internal component gallery
    static let filled = "塗り"  // check-literals: allow internal component gallery
    static let on = "オン"  // check-literals: allow internal component gallery
    static let waiting = "待ち"  // check-literals: allow internal component gallery
    static let words = "言葉"  // check-literals: allow internal component gallery
    static let opens = "開く"  // check-literals: allow internal component gallery
    static let caution = "注意"  // check-literals: allow internal component gallery
    static let edit = "編集する"  // check-literals: allow internal component gallery
    static let save = "保存"  // check-literals: allow internal component gallery
    static let cancel = "外さない"  // check-literals: allow internal component gallery
    static let remove = "記録から外す"  // check-literals: allow internal component gallery
    static let retake = "撮り直す"  // check-literals: allow internal component gallery
    static let heading = "記録の見返し"  // check-literals: allow internal component gallery
    static let noticeTitle = "同期のお知らせ"  // check-literals: allow internal component gallery
    static let noticeNote = "つながり次第、自動で同期します。"  // check-literals: allow internal component gallery
    static let settings = "同期"  // check-literals: allow internal component gallery
  }
#endif
