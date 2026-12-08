import Cocoa
import InputMethodKit

enum AppDisplayName {
  static func resolve(bundleIdentifier: String) -> String {
    if let running = NSRunningApplication.runningApplications(
      withBundleIdentifier: bundleIdentifier
    ).first, let name = running.localizedName, !name.isEmpty {
      return name
    }
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
      let name = FileManager.default.displayName(atPath: url.path)
      return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
    return bundleIdentifier
  }
}

enum InputModeContextResolver {
  static func bundleIdentifier(of client: Any?) -> String? {
    guard let client = client as? IMKTextInput,
      let bundle = client.bundleIdentifier(), !bundle.isEmpty
    else {
      return nil
    }
    return bundle
  }

  static func context(for client: Any?) -> InputModeContext? {
    guard let bundle = bundleIdentifier(of: client) else {
      return nil
    }
    return InputModeContext(bundleIdentifier: bundle, windowKey: frontWindowKey(bundle: bundle))
  }

  static func isOwnBundle(_ bundle: String) -> Bool {
    bundle == Bundle.main.bundleIdentifier
  }

  private static func processIdentifier(bundle: String) -> pid_t? {
    if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == bundle {
      return front.processIdentifier
    }
    return NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?
      .processIdentifier
  }

  private static func frontWindowKey(bundle: String) -> String {
    guard let pid = processIdentifier(bundle: bundle),
      let list = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else {
      return ""
    }
    for info in list {
      guard let owner = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
        owner == pid,
        let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue, layer == 0,
        let number = (info[kCGWindowNumber as String] as? NSNumber)?.intValue
      else {
        continue
      }
      return String(number)
    }
    return ""
  }
}
