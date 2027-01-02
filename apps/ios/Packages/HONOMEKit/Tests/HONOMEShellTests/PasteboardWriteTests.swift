import HONOMEShell
import Testing

struct PasteboardWriteTests {
  @Test func aNewWriteMustReadBackTheSameWords() {
    let words = "だし巻き\n熱いうちに"
    #expect(PasteboardWrite.succeeded(before: 2, after: 3, expected: words, readBack: words))
    #expect(!PasteboardWrite.succeeded(before: 2, after: 2, expected: words, readBack: words))
    #expect(!PasteboardWrite.succeeded(before: 2, after: 1, expected: words, readBack: words))
    #expect(!PasteboardWrite.succeeded(before: 2, after: 3, expected: words, readBack: nil))
    #expect(!PasteboardWrite.succeeded(before: 2, after: 3, expected: words, readBack: "だし巻き"))
    #expect(!PasteboardWrite.succeeded(before: 2, after: 3, expected: "が", readBack: "か\u{3099}"))
  }
}
