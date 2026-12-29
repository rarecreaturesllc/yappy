import SwiftUI

struct DictionaryPage: View {
  @Environment(\.colorScheme) private var scheme
  @ObservedObject var dictionary: PersonalDictionary
  @State private var query = ""
  @AppStorage(Session.suggestions) private var suggest = false
  @FocusState private var searching: Bool
  private struct Edit: Identifiable {
    let id = UUID()
    let rule: DictionaryRule?
  }
  @State private var editing: Edit?

  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      HStack(alignment: .firstTextBaseline) {
        heading("Dictionary")
        Spacer()
        Button {
          editing = Edit(rule: nil)
        } label: {
          Label("Add rule", systemImage: "plus")
            .fontWeight(.semibold).foregroundStyle(scheme.onAccent)
            .padding(.horizontal, 14).frame(height: 31)
            .background(scheme.accent, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(Pressable()).keyboardShortcut("n", modifiers: .command)
      }
      Text("Replace words and phrases in new dictations. Rules stay on this Mac, even with History off.")
        .foregroundStyle(scheme.detail).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
      Setting("Suggest rules as I correct words", symbol: "sparkles", $suggest)
        .help("Show a Remember button when you edit a word in the recorder.")
      if let problem = dictionary.problem {
        Text(problem).foregroundStyle(scheme.critical).lineLimit(4).help(problem).fixedSize(horizontal: false, vertical: true)
      }
      if dictionary.rules.isEmpty {
        Divider()
        VStack(spacing: 10) {
          Spacer()
          Image(systemName: "book.closed").font(.system(size: 32)).foregroundStyle(scheme.highlight)
          Text("Give names the right spelling")
            .font(.system(size: 17, weight: .bold, design: .rounded))
          Text("Add a rule to turn “git hub” into “GitHub”.")
            .foregroundStyle(scheme.detail).multilineTextAlignment(.center)
            .lineSpacing(3).frame(maxWidth: 265)
          Spacer()
        }.frame(maxWidth: .infinity)
      } else {
        rules
      }
    }
    .padding(.horizontal, 28)
    .sheet(item: $editing) { edit in
      RuleEditor(dictionary: dictionary, rule: edit.rule) { query = "" }
    }
  }

  private var rules: some View {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let matches = dictionary.rules.filter { rule in
      term.isEmpty || rule.replacement.localizedStandardContains(term)
        || rule.originals.contains { $0.localizedStandardContains(term) }
    }
    return VStack(spacing: 10) {
      HStack(spacing: 7) {
        Button { searching = true } label: { Image(systemName: "magnifyingglass") }
          .keyboardShortcut("f", modifiers: .command).accessibilityLabel("Search dictionary")
        TextField("Search dictionary", text: $query).textFieldStyle(.plain).focused($searching)
          .onExitCommand {
            if query.isEmpty { searching = false } else { query = "" }
          }
        if !query.isEmpty {
          Button {
            query = ""
            searching = true
          } label: { Image(systemName: "xmark.circle.fill") }
            .accessibilityLabel("Clear search")
        }
      }
      .buttonStyle(Pressable()).padding(.horizontal, 10).frame(height: 33)
      .background(scheme.raised, in: RoundedRectangle(cornerRadius: 10))
      .overlay(
        RoundedRectangle(cornerRadius: 10).strokeBorder(
          searching ? scheme.highlight : scheme.hairline, lineWidth: searching ? 2 : 1))
      if matches.isEmpty {
        Spacer()
        Text("No matching rules").font(.headline)
        Button("Clear search") { query = "" }.buttonStyle(Pressable()).foregroundStyle(scheme.highlight)
        Spacer()
      } else {
        ScrollView {
          LazyVStack(spacing: 8) {
            ForEach(matches) { rule in
              Button {
                editing = Edit(rule: rule)
              } label: {
                HStack {
                  VStack(alignment: .leading, spacing: 4) {
                    Text(rule.replacement).font(.system(size: 15, weight: .semibold))
                    Text(rule.originals.joined(separator: " · ")).foregroundStyle(scheme.detail)
                  }.lineLimit(2)
                  Spacer()
                  Image(systemName: "pencil").foregroundStyle(scheme.highlight)
                }
                .padding(13).background(scheme.wash, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
              }
              .buttonStyle(Pressable()).help("Edit or delete rule")
              .accessibilityHint("Edit or delete rule")
            }
          }.padding(.bottom, 15)
        }.id(term)
      }
    }
  }
}

private struct RuleEditor: View {
  @Environment(\.colorScheme) private var scheme
  @Environment(\.dismiss) private var dismiss
  let dictionary: PersonalDictionary
  let rule: DictionaryRule?
  let saved: () -> Void
  @State private var originals: String
  @State private var replacement: String
  @State private var problem: String?
  @State private var confirming = false

  init(dictionary: PersonalDictionary, rule: DictionaryRule?, saved: @escaping () -> Void) {
    self.dictionary = dictionary
    self.rule = rule
    self.saved = saved
    _originals = State(initialValue: rule?.originals.joined(separator: "\n") ?? "")
    _replacement = State(initialValue: rule?.replacement ?? "")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(rule == nil ? "Add rule" : "Edit rule")
        .font(.system(size: 21, weight: .bold, design: .rounded)).padding(.bottom, 6)
      Text("What yappy hears").font(.headline)
      Text("Enter one spelling per line. Capitalization doesn’t matter.")
        .font(.callout).foregroundStyle(scheme.detail)
      TextEditor(text: $originals)
        .font(.body).scrollContentBackground(.hidden).frame(height: 90).padding(6)
        .background(scheme.raised, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(scheme.hairline))
        .accessibilityLabel("What yappy hears, one spelling per line")
      Text("Replace with").font(.headline).padding(.top, 4)
      TextField("Preferred spelling", text: $replacement).textFieldStyle(.roundedBorder)
      if let problem {
        Text(problem).foregroundStyle(scheme.critical).lineLimit(4).help(problem).fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        if let rule {
          Button("Delete…", role: .destructive) { confirming = true }
            .alert("Delete this rule?", isPresented: $confirming) {
              Button("Delete", role: .destructive) {
                problem = dictionary.remove(rule.id)
                if problem == nil { dismiss() }
              }
              Button("Cancel", role: .cancel) {}
            }
        }
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Save") {
          problem = dictionary.save(
            originals: originals.split(whereSeparator: \.isNewline).map(String.init),
            replacement: replacement, id: rule?.id)
          if problem == nil {
            saved()
            dismiss()
          }
        }.keyboardShortcut(.defaultAction)
      }.padding(.top, 8)
    }
    .autocorrectionDisabled().padding(22).frame(width: 398).background(scheme.canvas)
  }
}
