// Opt-in cases loaded only by check-webkit.sh --endurance in the private view.
// Each fixture has an explicit expected value and input-event count. The page
// harness also checks that insertion never turns into a paste or submission.
(() => {
  const samples = [
    "x", "Hello!", "déjà vu", "e\u0301clair", "你好世界", "한글", "日本語。", "العربية",
    "🇧🇷", "👩🏽‍💻", "🏳️‍🌈", "👨‍👩‍👧‍👦", "किताब", "«Quoted»", "O’Neill", "one  two",
    "word — word", "A+B", "25%", "42.5", "🌻 🌍", "x".repeat(257)
  ];
  const old = ["a", "a😀", "🇺🇸", "e\u0301", "👩🏽‍💻", "old words", "x".repeat(127)];
  for (const tag of ["input", "textarea", "div"]) {
    for (const text of samples) {
      function add(label, seed, want, options) {
        cases.push({name:tag+" "+label+" "+samples.indexOf(text), tag, sample:text, seed, want, ...options});
      }
      for (const selected of old) {
        add("replace "+selected.length, "Left "+selected+" right", "Left "+text+" right",
            {start:5, end:5+selected.length});
      }
      add("empty", "", text);
      add("end", "Ready.", "Ready. "+text);
      add("after space", "Here ", "Here "+text);
      add("before word", "After", text+" After", {start:0});
      add("after open", "(", "("+text);
      add("rapid", "Start ", "Start "+Array(5).fill(text).join(" "), {repeat:5});
      add("canceled", "Ready.", "Ready.", {reject:true, uncertain:true});
      if (tag !== "div") add("at limit", "Ready.", "Ready.", {limit:6, uncertain:true});
    }
  }
  for (const count of [2, 4, 8, 16, 32, 64, 128, 256]) {
    const text = Array(count).fill("🌐 A line with punctuation.").join("\n");
    // WebKit generates one beforeinput, then an input per line and separator.
    cases.push({tag:"textarea", name:"multiline "+count, seed:"", sample:text, want:text, inputs:2*count-1});
  }
  return cases.length;
})()
