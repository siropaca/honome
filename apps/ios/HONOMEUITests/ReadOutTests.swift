import XCTest

/// What VoiceOver reads on the shell (docs/ux/navigation.md, docs/tech/ios.md "テスト"): the tabs
/// by their names though they show symbols alone, the ＋ with its label and hint, the logo as
/// ほのめ (AGENTS.md "アプリの中の言葉"), and the heading of 日々 that is read out only. The words
/// are the app's own, from its String Catalog (packages/copy), compiled into this bundle too.
@MainActor
final class ReadOutTests: XCTestCase {
  private let tabNames = HONOMEApp.tabNames

  func testTabsAreReadByTheirNames() {
    let app = HONOMEApp.launch()
    for name in tabNames {
      let tab = app.tabButton(name)
      XCTAssertTrue(tab.exists, "no tab is read as \(name)")
      tab.tap()
      XCTAssertTrue(tab.isSelected, "\(name) is not chosen after a tap")
    }
  }

  /// Reads the recording button and its sole menu action before any camera is presented.
  func testAddButtonReadsTheRecordMenu() {
    let app = HONOMEApp.launch()
    let add = app.buttons["record.add"]
    XCTAssertTrue(add.waitForExistence(timeout: 10))
    XCTAssertEqual(add.label, String(localized: .stripAdd))
    add.tap()
    let shoot = app.buttons["record.shoot"]
    XCTAssertTrue(shoot.waitForExistence(timeout: 5))
    XCTAssertEqual(shoot.label, String(localized: .recordShoot))
    XCTAssertFalse(app.buttons["camera.close"].exists)
    XCTAssertFalse(app.sheets.firstMatch.exists)
  }

  func testLogoIsReadAsItsReading() {
    let app = HONOMEApp.launch()
    XCTAssertTrue(app.images[String(localized: .logo)].waitForExistence(timeout: 10))
  }

  func testEachFirstPageHasItsHeading() {
    let app = HONOMEApp.launch()
    let titles = [
      String(localized: .titlesDays), String(localized: .titlesLibrary),
      String(localized: .titlesFriends), String(localized: .titlesSearch),
    ]
    for (name, title) in zip(tabNames, titles) {
      app.tabButton(name).tap()
      let heading = app.scrollViews.descendants(matching: .any)[title]
      XCTAssertTrue(heading.waitForExistence(timeout: 5), "no heading \(title) on \(name)")
    }
  }

  /// Walks VoiceOver through the first page of 日々, from its first element to its last, and
  /// checks what it speaks: the logo, the heading, the ＋ and the tabs, and not the strip's words,
  /// which the ＋'s hint says again (the tests' own queries still find the hidden words, so only
  /// VoiceOver can tell). The heading 日々 is checked on its own line, read with the heading's
  /// trait: the tab of the same name would speak 日々 without it. The speech is attached to the
  /// result, to read in the test report. A silent app is checked against system Settings before
  /// the test can skip for a simulator-wide speech failure.
  func testVoiceOverSpeech() throws {
    let voiceOver = XCUIDevice.shared.voiceOverService
    if voiceOver.isEnabled { try voiceOver.disable() }
    addTeardownBlock { @MainActor in
      let service = XCUIDevice.shared.voiceOverService
      if service.isEnabled { try service.disable() }
    }
    let app = HONOMEApp.launch(["-uiTestFreshWindow"])
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    try enableVoiceOver(voiceOver)
    guard let first = try Self.firstSpeech(voiceOver, waitingForVoice: true) else {
      let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
      settings.activate()
      guard settings.wait(for: .runningForeground, timeout: 10),
        settings.navigationBars.firstMatch.waitForExistence(timeout: 10)
      else {
        XCTFail("VoiceOver did not speak an app element and the system speech check could not run.")
        return
      }
      if try Self.firstSpeech(voiceOver, waitingForVoice: false) != nil {
        XCTFail("VoiceOver spoke in system Settings but did not speak an app element.")
        return
      }
      guard settings.state == .runningForeground, voiceOver.isEnabled else {
        XCTFail("The system speech check was interrupted.")
        return
      }
      throw XCTSkip("VoiceOver spoke no screen elements in either the app or system Settings.")
    }
    let spoken = try Self.speakAll(voiceOver, from: first)
    let attachment = XCTAttachment(string: spoken.joined(separator: "\n"))
    attachment.name = "VoiceOver"
    attachment.lifetime = .keepAlways
    add(attachment)
    let all = spoken.joined(separator: "\n")
    for expected in [String(localized: .logo), String(localized: .stripAdd)] + tabNames {
      XCTAssertTrue(all.contains(expected), "VoiceOver did not speak \(expected):\n\(all)")
    }
    let heading = String(localized: .titlesDays)
    XCTAssertTrue(
      spoken.contains { Self.isHeading($0, named: heading) },
      "VoiceOver did not speak \(heading) as a heading:\n\(all)")
    XCTAssertFalse(all.contains(String(localized: .stripEmpty)), "the strip's words were spoken")
  }

  /// Rejects stale enable announcements without assuming which app element speaks first.
  func testVoiceOverStartupNoticeIsNotElementSpeech() {
    XCTAssertNil(Self.elementUtterance("VoiceOver on"))
    XCTAssertNil(Self.elementUtterance(" VoiceOver オン。 "))
    XCTAssertNil(Self.elementUtterance(" "))
    XCTAssertEqual(Self.elementUtterance("Unknown label, button"), "Unknown label, button")
  }

  /// Waits for the same enable request to finish if XCTest's reply times out.
  private func enableVoiceOver(_ service: XCUIVoiceOverService) throws {
    do {
      try service.enable()
    } catch let error as NSError
      where error.domain == "com.apple.dt.XCTest.XCTFuture" && error.code == 1000
    {
      guard waitFor(timeout: 30, { service.isEnabled }) else { throw error }
    }
  }

  /// What VoiceOver says for a heading after its name, in the languages the simulators are set
  /// to (the maker's in Japanese, CI's in English).
  private static let headingTraits: Set<String> = ["見出し", "Heading"]

  /// Whether a line VoiceOver spoke is a heading of a name: the name, then the heading's trait,
  /// and nothing else (a tab of the same name adds "タブ" and its place in the bar).
  /// - Parameters:
  ///   - utterance: The line.
  ///   - name: The heading's name.
  /// - Returns: Whether it reads as the heading.
  private static func isHeading(_ utterance: String, named name: String) -> Bool {
    let words = utterance.split { $0 == " " || $0 == "," || $0 == "、" }.map(String.init)
    return words.count == 2 && words[0] == name && headingTraits.contains(words[1])
  }

  /// How long VoiceOver may take to speak for the first time, in seconds. On a simulator where
  /// VoiceOver has never been turned on, such as every simulator on CI, it has no voice: the
  /// simulator downloads its speech model (the asset com.apple.MobileAsset.TTSAXResourceModelAssets)
  /// when VoiceOver is first turned on, and VoiceOver speaks once the model is in, about two
  /// minutes later on CI. Where the model is in, VoiceOver speaks at once.
  private static let firstSpeechLimit: TimeInterval = 300

  /// Treats the enable announcement as service status, independent of the element's label.
  private static func elementUtterance(_ utterance: String) -> String? {
    let contents = utterance.trimmingCharacters(in: .whitespacesAndNewlines)
    let announcement = contents.lowercased().filter {
      !$0.isWhitespace && $0 != "." && $0 != "。"
    }
    guard !contents.isEmpty, announcement != "voiceoveron", announcement != "voiceoverオン"
    else { return nil }
    return contents
  }

  /// Waits for an element to speak. Moving focus requests fresh speech if the first result
  /// is a cached enable announcement or the voice is still loading.
  private static func firstSpeech(_ voiceOver: XCUIVoiceOverService, waitingForVoice: Bool) throws
    -> String?
  {
    let deadline = Date.now.addingTimeInterval(waitingForVoice ? firstSpeechLimit : 30)
    var moveFocus = !waitingForVoice
    repeat {
      do {
        let output = try (moveFocus ? voiceOver.moveForward() : voiceOver.currentSpeech())
        if let utterance = elementUtterance(output.utterance) { return utterance }
      } catch let error as XCUIVoiceOverService.Error where error.code == .noSpeech {
        // VoiceOver is reachable and returned no element speech.
      } catch let error as NSError
        where waitingForVoice && error.domain == "com.apple.dt.XCTest.XCTFuture"
        && error.code == 1000
      {
        // Allow a cold start to finish. A timeout during the system check still fails.
      }
      moveFocus = true
      RunLoop.current.run(until: .now.addingTimeInterval(1))
    } while Date.now < deadline
    return nil
  }

  /// Everything VoiceOver speaks on the screen, from the first element to the last. VoiceOver
  /// starts wherever it lands (and first says that it is on), so it is moved back to the first
  /// element before it walks forward.
  /// - Parameters:
  ///   - voiceOver: VoiceOver, turned on.
  ///   - first: What it spoke for the element it landed on.
  /// - Returns: The lines it spoke, one for each element.
  /// - Throws: When VoiceOver cannot be moved.
  private static func speakAll(_ voiceOver: XCUIVoiceOverService, from first: String) throws
    -> [String]
  {
    let most = 24
    var last = first
    for _ in 0..<most {
      let output = try voiceOver.moveBackward()
      if output.utterance == last { break }
      last = output.utterance
    }
    var spoken = [last]
    for _ in 0..<most {
      let output = try voiceOver.moveForward()
      if output.utterance == spoken.last { break }
      spoken.append(output.utterance)
    }
    return spoken
  }
}
