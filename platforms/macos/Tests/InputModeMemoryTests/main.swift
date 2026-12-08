import Foundation

var failures = 0

func expect(_ condition: Bool, _ name: String) {
  if condition {
    print("PASS \(name)")
  } else {
    failures += 1
    print("FAIL \(name)")
  }
}

func ctx(_ bundle: String, _ window: String) -> InputModeContext {
  InputModeContext(bundleIdentifier: bundle, windowKey: window)
}

do {
  let memory = InputModeMemory()
  let rules: [String: InputModeDefault] = ["com.term": .english]
  expect(memory.activate(ctx("com.term", "1"), currentChinese: true, rules: rules) == false,
    "first activation applies app default")
  memory.record(chinese: true)
  expect(memory.activate(ctx("com.term", "1"), currentChinese: true, rules: rules) == true,
    "same window refocus keeps current mode")
  expect(memory.activate(ctx("com.chat", "9"), currentChinese: true, rules: rules) == true,
    "unruled app without memory keeps current mode")
  expect(memory.activate(ctx("com.term", "1"), currentChinese: true, rules: rules) == false,
    "switching from another app resets to default even after manual change")
}

do {
  let memory = InputModeMemory()
  let rules: [String: InputModeDefault] = ["com.term": .english]
  _ = memory.activate(ctx("com.term", "1"), currentChinese: true, rules: rules)
  memory.record(chinese: true)
  expect(memory.activate(ctx("com.term", "2"), currentChinese: true, rules: rules) == true,
    "new window in same app inherits current mode")
  memory.record(chinese: false)
  expect(memory.activate(ctx("com.term", "1"), currentChinese: false, rules: rules) == true,
    "window switch within ruled app restores that window's mode")
}

do {
  let memory = InputModeMemory()
  let rules: [String: InputModeDefault] = [:]
  _ = memory.activate(ctx("com.chat", "1"), currentChinese: true, rules: rules)
  memory.record(chinese: false)
  _ = memory.activate(ctx("com.chat", "2"), currentChinese: false, rules: rules)
  memory.record(chinese: true)
  _ = memory.activate(ctx("com.editor", "5"), currentChinese: true, rules: rules)
  memory.record(chinese: true)
  expect(memory.activate(ctx("com.chat", "1"), currentChinese: true, rules: rules) == false,
    "returning to app restores per-window English")
  expect(memory.activate(ctx("com.chat", "2"), currentChinese: false, rules: rules) == true,
    "window switch restores per-window Chinese")
  _ = memory.activate(ctx("com.editor", "5"), currentChinese: true, rules: rules)
  memory.record(chinese: false)
  expect(memory.activate(ctx("com.chat", "3"), currentChinese: false, rules: rules) == true,
    "unknown window of known app falls back to app's last mode")
}

do {
  let memory = InputModeMemory(windowCapacity: 2)
  let rules: [String: InputModeDefault] = [:]
  _ = memory.activate(ctx("a", "1"), currentChinese: false, rules: rules)
  _ = memory.activate(ctx("b", "1"), currentChinese: true, rules: rules)
  _ = memory.activate(ctx("c", "1"), currentChinese: true, rules: rules)
  expect(memory.rememberedMode(for: ctx("a", "1")) == nil, "capacity evicts other apps' windows")
  expect(memory.rememberedMode(for: ctx("c", "1")) == true, "capacity keeps current window")
  expect(memory.rememberedMode(forApp: "a") == false, "app-level memory survives eviction")
}

if failures > 0 {
  print("\(failures) failure(s)")
  exit(1)
}
print("all passed")
