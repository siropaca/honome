import assert from 'node:assert/strict'
import { test } from 'node:test'
import {
  type FindOptions,
  findLiterals,
  isAppCode,
  isScreen,
  maskSwift,
  scanSwift,
} from './check-literals.ts'

/**
 * The kinds and the code of what a source holds.
 * @param source - Swift source.
 * @param options - Whether the kana rule applies (on, as in app code, by default).
 * @returns One line per finding.
 */
function found(source: string, options?: FindOptions): string[] {
  return findLiterals(source, options).map(
    (f) => `${f.kind} ${f.line}:${f.column} ${f.code}`,
  )
}

/** As test code reads: the kana rule off. */
const inTests: FindOptions = { kanaRule: false }

test('words in views and modifiers are found', () => {
  assert.deepEqual(
    found(
      [
        'Text("日々")',
        '  Text(verbatim: "1.0")',
        'Button("保存") { save() }',
        '.navigationTitle("好み")',
        '.accessibilityLabel(Text("記録する"))',
        'let s = String(localized: "tabs.days")',
        'SwiftUI.Text(#"raw"#)',
        'Label("""',
        '  long',
        '  """, systemImage: "plus")',
      ].join('\n'),
    ),
    [
      'words 1:1 Text("',
      'words 2:3 Text(verbatim: "',
      'words 3:1 Button("',
      'words 4:1 .navigationTitle("',
      'words 5:21 Text("',
      'words 6:9 String(localized: "',
      'words 7:1 SwiftUI.Text(#"',
      'words 8:1 Label("',
    ],
  )
})

test('words in more views and types are found', () => {
  assert.deepEqual(
    found(
      [
        'Tab("日々", systemImage: "calendar", value: .days) {}',
        'NavigationLink("Days", value: day)',
        'ShareLink("Share", item: url)',
        'ProgressView("Loading")',
        'DatePicker("Date", selection: $date)',
        'GroupBox("Box") {}',
        'DisclosureGroup("More") {}',
        'let s = NSLocalizedString("days", comment: "")',
      ].join('\n'),
      inTests,
    ),
    [
      'words 1:1 Tab("',
      'words 2:1 NavigationLink("',
      'words 3:1 ShareLink("',
      'words 4:1 ProgressView("',
      'words 5:1 DatePicker("',
      'words 6:1 GroupBox("',
      'words 7:1 DisclosureGroup("',
      'words 8:9 NSLocalizedString("',
    ],
  )
})

test('words in more modifiers are found', () => {
  assert.deepEqual(
    found(
      [
        '.navigationBarTitle("Days")',
        '.accessibilityAction(named: "Open") { open() }',
        '.accessibilityInputLabels(["Days", Text(.tabsDays), "Diary"])',
        '.accessibilityInputLabels([',
        '  "List",',
        '  String(localized: "Calendar"),',
        '])',
        '.searchable(text: $query, prompt: "Search")',
      ].join('\n'),
      inTests,
    ),
    [
      'words 1:1 .navigationBarTitle("',
      'words 2:1 .accessibilityAction(named: "',
      'words 3:28 "Days"',
      'words 3:53 "Diary"',
      'words 5:3 "List"',
      'words 6:3 String(localized: "',
      'words 8:27 prompt: "',
    ],
  )
})

test('words after an argument label of any call are found', () => {
  assert.deepEqual(
    found(
      [
        'UIAlertController(title: "Title", message: "Message", preferredStyle: .alert)',
        'UIApplicationShortcutItem(type: developer, localizedTitle: "Open")',
        'MyRow(',
        '  label: "Days")',
      ].join('\n'),
      inTests,
    ),
    [
      'words 1:19 title: "',
      'words 1:35 message: "',
      'words 2:44 localizedTitle: "',
      'words 4:3 label: "',
    ],
  )
})

test('words assigned to a UIKit property are found', () => {
  assert.deepEqual(
    found(
      [
        'label.text = "Days"',
        'item.title = "Days"',
        'field.placeholder = "Name"',
        'view.accessibilityLabel = "Days"',
        'view.accessibilityHint = "Opens the day"',
        'view.accessibilityValue = "On"',
        'item.localizedTitle = "Open"',
        'navigationItem.prompt = "Pick one"',
        'alert.message = "Sure?"',
        'label.text += "s"',
      ].join('\n'),
      inTests,
    ).map((l) => l.split(' ').slice(0, 2).join(' ')),
    [
      'words 1:6',
      'words 2:5',
      'words 3:6',
      'words 4:5',
      'words 5:5',
      'words 6:5',
      'words 7:5',
      'words 8:15',
      'words 9:6',
      'words 10:6',
    ],
  )
})

test('a string with no text of its own is not words', () => {
  assert.deepEqual(
    found(
      [
        'Text("")',
        'Text(verbatim: "\\(build.number)")',
        'Text(verbatim: "\\(a) \\(b)")',
        'Text("\\t\\n \\0")',
        'label.text = ""',
        'Image("")',
        'Text(verbatim: "\\(name ?? "x")")',
      ].join('\n'),
      inTests,
    ),
    [],
  )
  assert.deepEqual(
    found(
      [
        'Text(verbatim: "\\(a) / \\(b)")',
        'Text(verbatim: "1.0")',
        'Text("\\u{41}")',
      ].join('\n'),
      inTests,
    ),
    [
      'words 1:1 Text(verbatim: "',
      'words 2:1 Text(verbatim: "',
      'words 3:1 Text("',
    ],
  )
})

test('a string inside an interpolation is a literal of its own', () => {
  assert.deepEqual(
    scanSwift('let s = "a\\("b\\("c")")d"').strings.map((s) => s.text),
    ['ad', 'b', 'c'],
  )
  assert.deepEqual(found('Text(verbatim: "\\(name ?? "日々")")'), [
    'words 1:27 "日々"',
  ])
})

test('the escapes of a string are read', () => {
  assert.deepEqual(
    scanSwift(
      [
        'let a = "\\"\\\\\\\'\\u{65E5}\\n"',
        'let b = #"\\n\\#u{3005}"#',
        'let c = """',
        '  one \\',
        '  two',
        '  """',
      ].join('\n'),
    ).strings.map((s) => s.text),
    ['"\\\'日\n', '\\n々', '\n  one   two\n  '],
  )
})

test('colors made from components are found', () => {
  assert.deepEqual(
    found(
      [
        'Color(red: 0.1, green: 0.2, blue: 0.3)',
        'Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 1)',
        'UIColor(white: 0.5, alpha: 1)',
        'let c = #colorLiteral(red: 1, green: 0, blue: 0, alpha: 1)',
        'Color(hue: 0.5, saturation: 1, brightness: 1)',
        'Color.Resolved(red: 1, green: 0, blue: 0)',
        '.foregroundStyle(.init(red: 1, green: 0, blue: 0))',
        'let h: Color = .init(hue: 0.5, saturation: 1, brightness: 1)',
        'let w: UIColor = .init(white: 0.5, alpha: 1)',
        'CIColor(red: 1, green: 0, blue: 0)',
        'Color.init(red: 1, green: 0, blue: 0)',
        'self.init(red: 1, green: 0, blue: 0, alpha: 1)',
      ].join('\n'),
    ).map((l) => l.split(' ').slice(0, 2).join(' ')),
    [
      'color 1:1',
      'color 2:1',
      'color 3:1',
      'color 4:9',
      'color 5:1',
      'color 6:1',
      'color 7:18',
      'color 8:16',
      'color 9:18',
      'color 10:1',
      'color 11:1',
      'color 12:5',
    ],
  )
})

test('colors and images named by a string are found', () => {
  assert.deepEqual(
    found(
      [
        'Color("gold")',
        'UIColor(named: "gold")',
        'Image("paperGrain")',
        'Image(decorative: "paperGrain")',
        'UIImage(named: "paperGrain")',
        'Label("Days", image: "calendar")',
      ].join('\n'),
      inTests,
    ),
    [
      'asset 1:1 Color("',
      'asset 2:1 UIColor(named: "',
      'asset 3:1 Image("',
      'asset 4:1 Image(decorative: "',
      'asset 5:1 UIImage(named: "',
      'words 6:1 Label("',
      'asset 6:15 image: "',
    ],
  )
})

test('what the String Catalog and the asset catalog give is not found', () => {
  assert.deepEqual(
    found(
      [
        'Text(.tabsDays)',
        'Text(tab.name)',
        'Text(verbatim: build.number)',
        'Text(date, format: .dateTime)',
        '.accessibilityLabel(Text(.logo))',
        '.foregroundStyle(.gold)',
        'Color.paper',
        'Image(systemName: "plus")',
        'Image(.paperGrain)',
        'UIImage(named: symbol.rawValue, in: .main, with: light)',
        'UIApplicationShortcutIcon(systemImageName: "hammer")',
        'MyText("x")',
        'view.Text("x")',
      ].join('\n'),
    ),
    [],
  )
})

test('code that only looks like words is not found', () => {
  assert.deepEqual(
    found(
      [
        'let s = flag ? title : "untitled"',
        'if item.title == "x" {}',
        'if item.title != "x" {}',
        '.accessibilityIdentifier("days")',
        'Logger(subsystem: "HONOME", category: "fonts")',
        'let url = folder.appending(path: "BuildHistory.json")',
      ].join('\n'),
    ),
    [],
  )
})

test('comments and the insides of strings are not read', () => {
  assert.deepEqual(
    found(
      [
        '// Text("in a comment")',
        '/* Color(red: 1, green: 1, blue: 1) /* nested */ Text("x") */',
        'let s = "Text(\\"in a string\\")"',
        'let t = #"Text("in a raw string")"#',
        'let u = """',
        '  Text("in a long string")',
        '  """',
        'let url = "https://example.com" // Text("after")',
        '// 日々 in a comment',
      ].join('\n'),
    ),
    [],
  )
})

test('interpolations are read as code', () => {
  assert.deepEqual(found('let s = "a \\(Text("b")) c"'), ['words 1:14 Text("'])
  assert.deepEqual(found('let s = "a \\(f(g(1))) Text(x"'), [])
})

test('the mask keeps the length and the line breaks', () => {
  const source = 'a /* b\nc */ "d\\(e)" // f\ng'
  const masked = maskSwift(source)
  assert.equal(masked.length, source.length)
  assert.equal(masked.split('\n').length, source.split('\n').length)
  assert.match(masked, /^a {5}\n {5}" {2}\(e\)" {5}\ng$/)
})

test('a quote in a regex literal does not open a string', () => {
  assert.deepEqual(
    found(
      [
        'let r = /"/; Text("Days")',
        String.raw`let q = #/"(\w+)"/#; Text("Days")`,
        'let m = #/',
        '  """ # three quotes',
        '  /#',
        'Text("Days")',
      ].join('\n'),
      inTests,
    ),
    ['words 1:14 Text("', 'words 2:22 Text("', 'words 6:1 Text("'],
  )
})

test('a regex literal is blanked out where an expression starts', () => {
  const masks: readonly (readonly [string, string])[] = [
    [String.raw`let r = /"(\w+)"/`, 'let r = /       /'],
    ['let r = ##/a/#b"/##', 'let r = ##/     /##'],
    ['if s.contains(/"a"/) {}', 'if s.contains(/   /) {}'],
    ['return /"/', 'return / /'],
    ['case /"/: break', 'case / /: break'],
    ['let r = try? /"/', 'let r = try? / /'],
    ['let r = /[/"]+/', 'let r = /     /'],
    [String.raw`let r = /\/"/`, 'let r = /   /'],
    ['/"/.firstMatch(in: s)', '/ /.firstMatch(in: s)'],
  ]
  for (const [source, masked] of masks) assert.equal(maskSwift(source), masked)
})

test('a slash that divides is not a regex literal', () => {
  for (const source of [
    'let q = a / b / c',
    'let h = w/2 + h/2',
    'let m = (a + b)/2/c',
    'let p = $0/2/3',
    'let s = x.reduce(1, /) + y.reduce(1, /)',
    'let t = a /b',
    'x /= 2; y /= 3',
  ])
    assert.equal(maskSwift(source), source)
  assert.equal(maskSwift('let a = 1 // b / c'), 'let a = 1         ')
  assert.equal(maskSwift('let a = 1 /* b / c */'), 'let a = 1            ')
})

test('the kana rule finds Japanese anywhere in app code', () => {
  const source = [
    '#Preview("日々") {}',
    'let t = "日々"',
    'Text(t)',
    'let k: LocalizedStringKey = "好み"',
    'Text(flag ? "はい" : "いいえ")',
    'func f(title: String = "記録") {}',
    'let plus = "＋"',
    'let dot = "・"',
    'let half = "ｱ"',
    'let escaped = "\\u{65E5}"',
    'let interpolated = "\\(count)品"',
    'let ascii = "Days"',
    'Text("日々")',
  ].join('\n')
  assert.deepEqual(found(source), [
    'words 1:10 "日々"',
    'words 2:9 "日々"',
    'words 4:29 "好み"',
    'words 5:13 "はい"',
    'words 5:20 "いいえ"',
    'words 6:24 "記録"',
    'words 7:12 "＋"',
    'words 8:11 "・"',
    'words 9:12 "ｱ"',
    'words 10:15 "\\u{65E5}"',
    'words 11:20 "\\(count)品"',
    'words 13:1 Text("',
  ])
  assert.deepEqual(found(source, inTests), ['words 13:1 Text("'])
})

test('the kana rule applies to app code, not to test code', () => {
  assert.equal(isAppCode('HONOME/Pages/TabHomePage.swift'), true)
  assert.equal(
    isAppCode('Packages/HONOMEKit/Sources/HONOMEShell/TabKey.swift'),
    true,
  )
  assert.equal(isAppCode('HONOMEUITests/ReadOutTests.swift'), false)
  assert.equal(
    isAppCode(
      'Packages/HONOMEKit/Tests/HONOMEShellTests/ShellModelTests.swift',
    ),
    false,
  )
  assert.equal(isAppCode('Packages/HONOMEKit/Package.swift'), false)
  assert.equal(isAppCode('../../packages/copy/HONOME/x.swift'), false)
})

test('an allow comment with a reason lets the findings of its line through', () => {
  assert.deepEqual(
    found(
      [
        'Text("Days") // check-literals: allow shown only in the development build',
        'let s = "日々" // check-literals: allow a sample for the scanner',
        'Text("Days") // check-literals: allow',
        'Text("Days") //check-literals: allow   ',
        'Text("x // check-literals: allow a string, not a comment")',
        'Text("Days")',
        '// check-literals: allow the line above is not let through',
      ].join('\n'),
    ),
    [
      'words 3:1 Text("',
      'allow 3:14 // check-literals: allow',
      'words 4:1 Text("',
      'allow 4:14 //check-literals: allow',
      'words 5:1 Text("',
      'words 6:1 Text("',
    ],
  )
})

test('what the shared parts decide is found in the screens only', () => {
  const kinds = (source: string) =>
    findLiterals(source, { partRule: true }).map((f) => f.kind)
  const cases: readonly [string, string][] = [
    ['view.glassEffect(.regular, in: .circle)', 'glass'],
    ['view.background(.regularMaterial)', 'glass'],
    ['Image(systemName: "xmark")', 'symbol'],
    ['UIImage(systemName: name)', 'symbol'],
    ['text.font(.system(size: 14))', 'font'],
    ['label.font = .systemFont(ofSize: 13)', 'font'],
    ['text.fontWeight(.semibold)', 'font'],
    ['view.opacity(0.6)', 'strength'],
    ['color.withAlphaComponent(0.12)', 'strength'],
    ['RoundedRectangle(cornerRadius: 14)', 'corner'],
    ['layer.cornerRadius = 3', 'corner'],
    ['view.shadow(color: .ink, radius: 8)', 'shadow'],
    ['ProgressView()', 'spinner'],
    ['DateFormatter()', 'date'],
    ['date.formatted(.dateTime.hour())', 'date'],
    ['TabView {}.tint(.gold)', 'tint'],
  ]
  for (const [source, kind] of cases) {
    assert.deepEqual(kinds(source), [kind], source)
    assert.deepEqual(findLiterals(source), [], source)
  }
})

test('values by name, and none and all, are left to the screens', () => {
  const source = [
    'view.opacity(shown ? 1 : 0).opacity(0).opacity(1)',
    'view.opacity(Tokens.Opacity.disabled)',
    'RoundedRectangle(cornerRadius: Tokens.Radius.card)',
    'RoundedRectangle(cornerRadius: 0)',
    'text.textStyle(Tokens.Typography.body)',
    'HonomeIcon(.close, size: .button)',
    '// view.glassEffect(.regular)',
    'view.opacity(0.35) // check-literals: allow the film of the welcome page alone',
  ].join('\n')
  assert.deepEqual(findLiterals(source, { partRule: true }), [])
})

test('the screens are the app without its parts and its development screens', () => {
  assert.equal(isScreen('HONOME/Records/ArrangeMeal.swift'), true)
  assert.equal(isScreen('HONOME/Parts/GlassPanel.swift'), false)
  assert.equal(isScreen('HONOME/Internal/PartsPage.swift'), false)
  assert.equal(isScreen('HONOMEUITests/DaysTests.swift'), false)
  assert.equal(
    isScreen('Packages/HONOMEKit/Sources/HONOMEDesign/Tokens.swift'),
    false,
  )
})
