import Foundation
import Testing

/// Exercises the visible fixture selection when a different shop splits the meal.
@Test func recordingPatternMealSelection() throws {
  let ios = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
  let file = ios.appending(path: "HONOME/Internal/RecordPatterns.json")
  let scenes = try #require(
    JSONSerialization.jsonObject(with: Data(contentsOf: file))
      as? [String: [String: Any]])
  #expect(scenes["/preview/ladder"]?["selectedMeal"] as? String == "new")
  #expect(scenes["/preview/ladder"]?["hasJoinOption"] as? Bool == true)
  #expect(scenes["/preview/joining"]?["selectedMeal"] as? String == "join")
  #expect(scenes["/preview/whole"]?["selectedMeal"] as? String == "join")
  #expect(scenes["/preview/whole-alone"]?["selectedMeal"] as? String == "new")
}
