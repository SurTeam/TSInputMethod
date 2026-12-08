import Foundation

enum InputModeDefault: String, Codable, Equatable {
  case chinese
  case english

  var isChinese: Bool {
    self == .chinese
  }
}

struct AppInputModeRule: Codable, Equatable {
  var bundleIdentifier: String
  var mode: InputModeDefault
}

struct InputModeContext: Hashable {
  var bundleIdentifier: String
  var windowKey: String
}

final class InputModeMemory {
  static let shared = InputModeMemory()

  private(set) var current: InputModeContext?
  private var windowModes: [InputModeContext: Bool] = [:]
  private var appModes: [String: Bool] = [:]
  private let windowCapacity: Int

  init(windowCapacity: Int = 512) {
    self.windowCapacity = max(1, windowCapacity)
  }

  func activate(
    _ context: InputModeContext, currentChinese: Bool, rules: [String: InputModeDefault]
  ) -> Bool {
    let previous = current
    current = context
    let resolved: Bool
    if let previous, previous.bundleIdentifier == context.bundleIdentifier {
      if previous == context {
        resolved = currentChinese
      } else {
        resolved = windowModes[context] ?? currentChinese
      }
    } else if let rule = rules[context.bundleIdentifier] {
      resolved = rule.isChinese
    } else {
      resolved = windowModes[context] ?? appModes[context.bundleIdentifier] ?? currentChinese
    }
    record(chinese: resolved)
    return resolved
  }

  func record(chinese: Bool) {
    guard let current else {
      return
    }
    if windowModes[current] == nil, windowModes.count >= windowCapacity {
      windowModes = windowModes.filter { $0.key.bundleIdentifier == current.bundleIdentifier }
      if windowModes.count >= windowCapacity {
        windowModes.removeAll()
      }
    }
    windowModes[current] = chinese
    appModes[current.bundleIdentifier] = chinese
  }

  func rememberedMode(for context: InputModeContext) -> Bool? {
    windowModes[context]
  }

  func rememberedMode(forApp bundleIdentifier: String) -> Bool? {
    appModes[bundleIdentifier]
  }
}
