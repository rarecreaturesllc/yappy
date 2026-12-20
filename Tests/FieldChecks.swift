import Foundation

@main
enum FieldChecks {
  static func main() {
    func snapshot(_ text: String, _ offset: Int, _ length: Int = 0) -> FieldSnapshot {
      FieldSnapshot(text, NSRange(location: offset, length: length))!
    }
    let empty = snapshot("", 0)
    let phrase = "Reply with OK"
    let typed = snapshot(phrase, phrase.utf16.count)
    precondition(empty.matches(phrase, after: typed))
    precondition(!empty.matches(" ", after: snapshot(" ", 1)))
    precondition(!empty.matches(phrase, after: snapshot(phrase, 0)))
    precondition(!empty.matches(phrase, after: snapshot(phrase, 0, 13)))
    precondition(!empty.matches(phrase, after: snapshot(phrase + "!", 13)))
    precondition(!empty.matches(phrase, after: snapshot(phrase + "\n", 13)))
    precondition(empty.matches(phrase, after: snapshot(phrase + "\n", 13), webKit: true))
    precondition(snapshot("\n", 0).matches(phrase, after: typed, webKit: true))
    precondition(!empty.matches(phrase, after: snapshot(phrase + "\n\n", 13), webKit: true))
    precondition(!empty.matches(phrase, after: snapshot(phrase + "!", 13), webKit: true))
    precondition(!empty.matches("é", after: snapshot("e\u{301}", 2)))
    precondition(!snapshot("é", 0).same(as: snapshot("e\u{301}", 0)))
    let first = snapshot("🐶 cat", 2)
    precondition(first.matches("dog", after: snapshot("🐶 dog cat", 6)))
    precondition(!first.matches("dog", after: snapshot("🐶 dog cat", 5)))
    precondition(!first.matches("dog", after: snapshot("🐶 dog bat", 6)))
    precondition(!first.matches("dog", after: snapshot("🐱 dog cat", 6)))
    precondition(!first.matches("dog", after: snapshot("🐶  dog cat", 7)))
    precondition(snapshot("cat", 0).matches("dog", after: snapshot("dog cat", 4)))
    let selected = snapshot("dog cat", 0, 3)
    precondition(selected.matches("🐶", after: snapshot("🐶 cat", 2)))
    precondition(!selected.matches("🐶", after: snapshot("🐶  cat", 3)))
    precondition(FieldSnapshot("", NSRange(location: NSNotFound, length: 0)) == nil)
    precondition(FieldSnapshot("", NSRange(location: 0, length: Int.max)) == nil)
    precondition(FieldSnapshot("", NSRange(location: -1, length: 0)) == nil)
    print("Accessibility selection, exact draft, smart spacing and Safari placeholder checks passed")
  }
}
