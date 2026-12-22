import Combine
import Foundation

struct DictionaryRule: Identifiable, Codable, Equatable {
  let id: UUID
  let originals: [String]
  let replacement: String
}

@MainActor final class PersonalDictionary: ObservableObject {
  static let shared = PersonalDictionary()
  @Published private(set) var rules: [DictionaryRule] = []
  @Published private(set) var problem: String?
  private let file: URL
  private var matcher = Matcher()
  private var readable = true

  init(directory: URL = URL.applicationSupportDirectory.appending(path: "yap")) {
    file = directory.appending(path: "dictionary.json")
    do {
      let saved = try JSONDecoder().decode([DictionaryRule].self, from: Data(contentsOf: file))
      matcher = try Matcher(saved)
      rules = saved
    } catch CocoaError.fileReadNoSuchFile {
      // No rules yet.
    } catch {
      readable = false
      problem = "Couldn’t read the dictionary. Your saved file hasn’t been changed."
    }
  }

  func apply(_ text: String) -> String { matcher.apply(text) }

  @discardableResult
  func save(originals: [String], replacement: String, id: UUID? = nil) -> String? {
    let target = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
    let variants = originals.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
      .filter { !$0.isEmpty }
    guard !variants.isEmpty, !target.isEmpty else {
      return "Enter a spoken phrase and its replacement."
    }
    if let id, !rules.contains(where: { $0.id == id }) {
      return "This rule no longer exists."
    }

    // Adding a pronunciation keeps existing variants. Editing replaces the edited set.
    var next = rules.filter { $0.id != id }
    let index = next.firstIndex { $0.replacement == target }
    let existing = index.map { next.remove(at: $0) }
    var seen = Set<String>()
    let merged = ((existing?.originals ?? []) + variants).filter { seen.insert(Self.key($0)).inserted }
    for rule in next {
      if let conflict = rule.originals.first(where: { seen.contains(Self.key($0)) }) {
        return "“\(conflict)” already becomes “\(rule.replacement)”. Edit that rule instead."
      }
    }
    let rule = DictionaryRule(id: existing?.id ?? id ?? UUID(), originals: merged, replacement: target)
    let position = index ?? rules.firstIndex { $0.id == id } ?? next.count
    next.insert(rule, at: position)
    return persist(next)
  }

  @discardableResult
  func remove(_ id: UUID) -> String? {
    persist(rules.filter { $0.id != id })
  }

  private func persist(_ next: [DictionaryRule]) -> String? {
    guard readable else { return problem }
    do {
      let compiled = try Matcher(next)
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(next).write(to: file, options: .atomic)
      matcher = compiled
      rules = next
      problem = nil
    } catch {
      problem = "Couldn’t save the dictionary. Your changes haven’t been applied."
    }
    return problem
  }

  private nonisolated static func key(_ phrase: String) -> String {
    phrase.split(whereSeparator: \.isWhitespace).joined(separator: " ")
      .folding(options: .caseInsensitive, locale: nil)
  }

  // One pass over the original speech. Prefer the longest variant at each position,
  // and append replacements literally so they never trigger another rule.
  private struct Matcher {
    private var regex: NSRegularExpression?
    private var replacements: [String: String] = [:]

    init() {}

    init(_ rules: [DictionaryRule]) throws {
      guard !rules.isEmpty else { return }
      let phrases = rules.flatMap { rule in
        rule.originals.map { phrase in
          replacements[key(phrase)] = rule.replacement
          return phrase
        }
      }
      let alternatives = phrases.sorted { $0.utf16.count > $1.utf16.count }.map { phrase in
        NSRegularExpression.escapedPattern(for: phrase).replacingOccurrences(of: " ", with: #"[\p{Zs}\t]+"#)
      }.joined(separator: "|")
      regex = try NSRegularExpression(
        pattern: #"(?<![\w\p{N}])(?:"# + alternatives + #")(?![\w\p{N}])"#,
        options: .caseInsensitive)
    }

    func apply(_ text: String) -> String {
      guard let regex else { return text }
      var result = ""
      var start = text.startIndex
      for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
        guard let range = Range(match.range, in: text),
          let target = replacements[key(String(text[range]))]
        else { continue }
        result += text[start..<range.lowerBound]
        result += target
        start = range.upperBound
      }
      guard start != text.startIndex else { return text }
      result += text[start...]
      return result
    }
  }

  static func check() {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let dictionary = PersonalDictionary(directory: directory)
    precondition(dictionary.save(originals: ["  "], replacement: "word") != nil)
    precondition(dictionary.save(originals: ["Yap"], replacement: "yappy") == nil)
    precondition(dictionary.save(originals: ["YAP", "yap pee"], replacement: "yappy") == nil)
    precondition(dictionary.rules.count == 1 && dictionary.rules[0].originals.count == 2)
    precondition(dictionary.save(originals: ["Yap  Pee"], replacement: "other") != nil)
    precondition(dictionary.save(originals: ["Yappy"], replacement: "dog") == nil)
    precondition(dictionary.apply("🐕 YAP  pee, Yap! yapping yappy") == "🐕 yappy, yappy! yapping dog")
    let id = dictionary.rules[0].id
    precondition(dictionary.save(originals: ["C++"], replacement: "$1", id: id) == nil)
    let reopened = PersonalDictionary(directory: directory)
    precondition(reopened.rules == dictionary.rules)
    precondition(reopened.apply("Yap C++") == "Yap $1")
    precondition(reopened.remove(id) == nil)
    precondition(PersonalDictionary(directory: directory).apply("C++") == "C++")
  }
}
