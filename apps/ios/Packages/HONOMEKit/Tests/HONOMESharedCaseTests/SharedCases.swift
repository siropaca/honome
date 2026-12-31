import Foundation
import Testing

/// A JSON value of a shared case: what goes in, or what must come out.
enum JSONValue: Sendable, Equatable, Codable, CustomStringConvertible {
  case null
  case bool(Bool)
  case number(Double)
  case string(String)
  case array([JSONValue])
  case object([String: JSONValue])

  /// Reads any JSON value.
  /// - Parameter decoder: The decoder.
  init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() {
      self = .null
    } else if let value = try? container.decode(Bool.self) {
      self = .bool(value)
    } else if let value = try? container.decode(Double.self) {
      self = .number(value)
    } else if let value = try? container.decode(String.self) {
      self = .string(value)
    } else if let value = try? container.decode([JSONValue].self) {
      self = .array(value)
    } else {
      self = .object(try container.decode([String: JSONValue].self))
    }
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .null: try container.encodeNil()
    case .bool(let value): try container.encode(value)
    case .number(let value): try container.encode(value)
    case .string(let value): try container.encode(value)
    case .array(let value): try container.encode(value)
    case .object(let value): try container.encode(value)
    }
  }

  var description: String {
    switch self {
    case .null: "null"
    case .bool(let value): String(value)
    case .number(let value): String(value)
    case .string(let value): "\"\(value)\""
    case .array(let values): "[\(values.map(\.description).joined(separator: ", "))]"
    case .object(let entries):
      "{\(entries.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", "))}"
    }
  }

  /// Reads a number of an object.
  /// - Parameter key: The name of the number.
  /// - Returns: The number.
  func number(_ key: String) throws -> Double {
    guard case .object(let entries) = self, case .number(let value)? = entries[key]
    else { throw SharedCaseError.notANumber(key) }
    return value
  }

  /// Reads a whole number of an object.
  /// - Parameter key: The name of the number.
  /// - Returns: The number.
  func int(_ key: String) throws -> Int {
    guard case .object(let entries) = self, case .number(let value)? = entries[key],
      let whole = Int(exactly: value)
    else { throw SharedCaseError.notANumber(key) }
    return whole
  }

  /// Whether a key named `in` is used anywhere: it is a reserved word in Kotlin, so cases never
  /// use it (docs/tech/README.md "共有の事例").
  var usesIn: Bool {
    switch self {
    case .array(let values): values.contains { $0.usesIn }
    case .object(let entries): entries.contains { $0.key == "in" || $0.value.usesIn }
    default: false
    }
  }
}

/// What is wrong with a case.
enum SharedCaseError: Error, CustomStringConvertible {
  case notANumber(String)
  case noWorkspace
  case readerPending

  var description: String {
    switch self {
    case .notANumber(let key): "input.\(key) is not a number of the kind asked for"
    case .noWorkspace: "no folder with pnpm-workspace.yaml above \(#filePath)"
    case .readerPending: "the shared case reader has not been implemented yet"
    }
  }
}

/// One case: what goes in and what must come out.
struct SharedCase: Sendable, Decodable, CustomTestStringConvertible {
  /// The function the case is for, from its file.
  var function = ""
  let name: String
  let input: JSONValue
  let expected: JSONValue

  private enum CodingKeys: String, CodingKey {
    case name, input, expected
  }

  var testDescription: String { "\(function): \(name)" }
}

/// One file of cases, all for one function (packages/<package>/cases/<function>.json).
struct CaseFile: Sendable, Decodable, CustomTestStringConvertible {
  /// Where the file is, from the repository's root.
  var path = ""
  let function: String
  var cases: [SharedCase]
  /// Whether a key named `in` is used anywhere in the file.
  var usesIn = false

  private enum CodingKeys: String, CodingKey {
    case function, cases
  }

  var testDescription: String { path }
}

/// The shared cases of the rules: every file in every package's cases folder, the cases the
/// TypeScript, Swift and Kotlin implementations all pass (docs/tech/README.md "共有の事例").
enum SharedCases {
  /// The root of the repository: the folder with pnpm-workspace.yaml above this file.
  /// - Parameter file: A file in the repository.
  /// - Returns: The folder.
  static func workspaceRoot(from file: String = #filePath) throws -> URL {
    var folder = URL(filePath: file).deletingLastPathComponent()
    while folder.path != "/" {
      if FileManager.default.fileExists(
        atPath: folder.appending(path: "pnpm-workspace.yaml").path)
      {
        return folder
      }
      folder = folder.deletingLastPathComponent()
    }
    throw SharedCaseError.noWorkspace
  }

  /// Reads every case file of every package.
  /// - Returns: The files, in the order of their paths.
  static func load() throws -> [CaseFile] {
    let root = try workspaceRoot()
    let packages = root.appending(path: "packages")
    let manager = FileManager.default
    var files: [CaseFile] = []
    for package in try manager.contentsOfDirectory(atPath: packages.path).sorted() {
      let folder = packages.appending(path: package).appending(path: "cases")
      guard let names = try? manager.contentsOfDirectory(atPath: folder.path) else { continue }
      for name in names.sorted() where name.hasSuffix(".json") {
        let data = try Data(contentsOf: folder.appending(path: name))
        var file = try JSONDecoder().decode(CaseFile.self, from: data)
        file.path = "packages/\(package)/cases/\(name)"
        file.usesIn = try JSONDecoder().decode(JSONValue.self, from: data).usesIn
        let function = file.function
        file.cases = file.cases.map { found in
          var named = found
          named.function = function
          return named
        }
        files.append(file)
      }
    }
    return files
  }

  /// Every file, or none when they cannot be read (`load` then fails its own test).
  static let files: [CaseFile] = (try? load()) ?? []
}
