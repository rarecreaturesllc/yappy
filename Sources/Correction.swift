import Foundation

/// Compare the last committed speech segment with the user's evolving edit.
/// Keep the baseline across keystrokes so deleting and retyping a word works.
struct Correction: Equatable {
  let original: String
  let replacement: String

  init?(from before: String, to after: String) {
    var old = before.split(whereSeparator: \.isWhitespace)[...]
    var new = after.split(whereSeparator: \.isWhitespace)[...]
    while let first = old.first, first == new.first {
      old.removeFirst()
      new.removeFirst()
    }
    while let last = old.last, last == new.last {
      old.removeLast()
      new.removeLast()
    }
    // Avoid suggesting whole sentences, disjoint edits or plain insertions.
    guard (1...5).contains(old.count), (1...5).contains(new.count),
      Set(old).isDisjoint(with: new) else { return nil }
    let edges = CharacterSet(charactersIn: ".,!?;:…()[]{}“”‘’\"'")
    func phrase(_ words: ArraySlice<Substring>) -> String {
      words.joined(separator: " ").trimmingCharacters(in: edges)
    }
    let source = phrase(old)
    let result = phrase(new)
    guard source != result, source.count <= 64, result.count <= 64,
      source.contains(where: { $0.isLetter || $0.isNumber }),
      result.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
    original = source
    replacement = result
  }
}
