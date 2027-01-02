/// Checks a local clipboard write before the editor may discard its own copy of the text.
public enum PasteboardWrite {
  public static func succeeded(before: Int, after: Int, expected: String, readBack: String?) -> Bool
  {
    guard after > before, let readBack else { return false }
    return expected.utf8.elementsEqual(readBack.utf8)
  }
}
