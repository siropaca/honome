import SwiftUI

enum DaysExample {
  static let content = try? JSONDecoder().decode(
    [DaysDate].self, from: Data(DaysExampleData.json.utf8))

  private static let photos: [String: UIImage] = {
    let names = ["latte", "ramen", "tea", "toast", "fruit", "yogurt"]
    return Dictionary(
      uniqueKeysWithValues: names.compactMap { name in
        guard
          let url = Bundle.main.url(
            forResource: "days-" + name, withExtension: "jpg", subdirectory: "Film"),
          let image = UIImage(contentsOfFile: url.path)
        else { return nil }
        return (name, image)
      })
  }()

  static func image(_ photo: DaysPhoto, print: Bool) -> UIImage? {
    photos[photo.id]
  }
}
