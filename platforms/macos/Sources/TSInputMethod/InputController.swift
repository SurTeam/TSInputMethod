import Cocoa
import InputMethodKit

@objc(TSInputController)
class TSInputController: IMKInputController {
  private let daemon = DaemonClient()
  private let modeToggleHotkeys = ModeToggleHotkeys()
  private var markedText: String = ""
  private var candidates: [String] = []
  private var comments: [String] = []
  private var selectedIndex: Int = 0
  private var settingsObserver: NSObjectProtocol?

  private let keyUpArrow: UInt32 = 126
  private let keyDownArrow: UInt32 = 125
  private let keyEscape: UInt32 = 53

  private let modShift: UInt32 = 1 << 17
  private let modControl: UInt32 = 1 << 18
  private let modOption: UInt32 = 1 << 19
  private let modCommand: UInt32 = 1 << 20
  private let emptyReplacementRange = NSRange(location: NSNotFound, length: 0)

  override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
    super.init(server: server, delegate: delegate, client: inputClient)
    applySettings(ConfigStore.load())
    settingsObserver = NotificationCenter.default.addObserver(
      forName: ConfigStore.didChangeNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.applySettings(ConfigStore.load())
    }
  }

  deinit {
    if let settingsObserver {
      NotificationCenter.default.removeObserver(settingsObserver)
    }
    CandidatePanel.shared?.hide(for: self)
  }

  override func recognizedEvents(_ sender: Any!) -> Int {
    let events: NSEvent.EventTypeMask = [.keyDown, .flagsChanged]
    return Int(events.rawValue)
  }

  override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
    guard let event else {
      return false
    }
    if event.type == .flagsChanged {
      return modeToggleHotkeys.handleFlagsChanged(event) { [weak self] in
        self?.toggleChineseEnglish()
      }
    }
    if event.type != .keyDown {
      return false
    }
    if modeToggleHotkeys.handleKeyDown(
      event,
      toggle: { [weak self] in
        self?.toggleChineseEnglish()
      })
    {
      return true
    }
    if !daemon.chineseMode {
      return false
    }
    let modifiers = wireModifiers(from: event.modifierFlags)
    if modifiers & (modControl | modOption | modCommand) != 0 {
      return false
    }
    let chars = event.characters ?? ""
    let keyCode = UInt32(event.keyCode)
    guard
      let outcome = daemon.handleKey(
        keyCode: keyCode, modifiers: modifiers, characters: chars, keyDown: true)
    else {
      return false
    }
    apply(outcome: outcome, client: sender)
    return outcome.consumed
  }

  override func activateServer(_ sender: Any!) {
    super.activateServer(sender)
    restoreInputMode(client: sender ?? client())
  }

  override func deactivateServer(_ sender: Any!) {
    commitCompositionLocally(client: sender ?? client())
    daemon.teardown()
    super.deactivateServer(sender)
  }

  override func commitComposition(_ sender: Any!) {
    finishCompositionOnDeactivate(client: sender ?? client())
    super.commitComposition(sender)
  }

  override func menu() -> NSMenu! {
    let menu = NSMenu(title: "TS输入法")
    let chinese = NSMenuItem(title: "中文模式", action: #selector(enableChinese), keyEquivalent: "")
    chinese.target = self
    chinese.state = daemon.chineseMode ? .on : .off
    let english = NSMenuItem(title: "英文模式", action: #selector(enableEnglish), keyEquivalent: "")
    english.target = self
    english.state = daemon.chineseMode ? .off : .on
    let settings = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: "")
    settings.target = self
    let restart = NSMenuItem(title: "重启", action: #selector(restartInputMethod), keyEquivalent: "")
    restart.target = self
    menu.addItem(chinese)
    menu.addItem(english)
    if let appDefault = currentAppDefaultMenuItem() {
      menu.addItem(NSMenuItem.separator())
      menu.addItem(appDefault)
    }
    menu.addItem(NSMenuItem.separator())
    menu.addItem(settings)
    menu.addItem(restart)
    return menu
  }

  @objc private func openSettings() {
    SettingsWindowController.shared.showSettings()
  }

  @objc private func enableChinese() {
    setInputMode(chinese: true, client: client())
  }

  @objc private func enableEnglish() {
    setInputMode(chinese: false, client: client())
  }

  private func setInputMode(chinese: Bool, client: Any?) {
    daemon.setChineseMode(chinese)
    InputModeMemory.shared.record(chinese: chinese)
    if !chinese {
      commitCompositionLocally(client: client)
    }
  }

  private func restoreInputMode(client: Any?) {
    guard let context = InputModeContextResolver.context(for: client),
      !InputModeContextResolver.isOwnBundle(context.bundleIdentifier)
    else {
      return
    }
    let resolved = InputModeMemory.shared.activate(
      context, currentChinese: daemon.chineseMode, rules: ConfigStore.load().inputModeRuleMap)
    if resolved != daemon.chineseMode {
      setInputMode(chinese: resolved, client: client)
    }
  }

  private func currentAppBundleIdentifier() -> String? {
    guard let bundle = InputModeContextResolver.bundleIdentifier(of: client()),
      !InputModeContextResolver.isOwnBundle(bundle)
    else {
      return nil
    }
    return bundle
  }

  private func currentAppDefaultMenuItem() -> NSMenuItem? {
    guard let bundle = currentAppBundleIdentifier() else {
      return nil
    }
    let rule = ConfigStore.load().inputModeRuleMap[bundle]
    let name = AppDisplayName.resolve(bundleIdentifier: bundle)
    let parent = NSMenuItem(title: "「\(name)」默认输入", action: nil, keyEquivalent: "")
    let submenu = NSMenu(title: parent.title)
    let entries: [(String, Selector, Bool)] = [
      ("记住上次（不设默认）", #selector(clearCurrentAppDefault), rule == nil),
      ("默认中文", #selector(setCurrentAppDefaultChinese), rule == .chinese),
      ("默认英文", #selector(setCurrentAppDefaultEnglish), rule == .english),
    ]
    for (title, action, on) in entries {
      let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
      item.target = self
      item.state = on ? .on : .off
      submenu.addItem(item)
    }
    parent.submenu = submenu
    return parent
  }

  @objc private func clearCurrentAppDefault() {
    updateCurrentAppDefault(nil)
  }

  @objc private func setCurrentAppDefaultChinese() {
    updateCurrentAppDefault(.chinese)
  }

  @objc private func setCurrentAppDefaultEnglish() {
    updateCurrentAppDefault(.english)
  }

  private func updateCurrentAppDefault(_ mode: InputModeDefault?) {
    guard let bundle = currentAppBundleIdentifier() else {
      return
    }
    var settings = ConfigStore.load()
    settings.setInputModeRule(bundleIdentifier: bundle, mode: mode)
    try? ConfigStore.save(settings)
    if let mode, mode.isChinese != daemon.chineseMode {
      setInputMode(chinese: mode.isChinese, client: client())
    }
  }

  @objc private func restartInputMethod() {
    commitCompositionLocally(client: client())
    daemon.teardown()
    AppNotifier.resetLifecycleNotifications()
    AppNotifier.notifyInitializing()
    DispatchQueue.global(qos: .userInitiated).async {
      DaemonAgent.forceRestart()
      for _ in 0..<40 {
        if DaemonClient.isReachable() {
          DispatchQueue.main.async {
            AppNotifier.notifyReady()
            NSApp.terminate(nil)
          }
          return
        }
        Thread.sleep(forTimeInterval: 0.5)
      }
      DispatchQueue.main.async {
        NSApp.terminate(nil)
      }
    }
  }

  func modeToggleBindings() -> [ModeToggleBinding] {
    modeToggleHotkeys.currentBindings()
  }

  func setModeToggleBindings(_ bindings: [ModeToggleBinding]) {
    modeToggleHotkeys.setBindings(bindings)
  }

  private func applySettings(_ settings: TSIMESettings) {
    modeToggleHotkeys.setBindings(settings.modeBindings())
    if CandidatePanel.shared?.isShowing(for: self) == true {
      updateCandidatePanel(client: client(), settings: settings)
    }
  }

  private func toggleChineseEnglish() {
    guard daemon.consumeModeToggleOpportunity() else {
      return
    }
    if daemon.chineseMode {
      enableEnglish()
    } else {
      enableChinese()
    }
  }

  private func commitCompositionLocally(client: Any?) {
    let targetClient: Any? = client ?? self.client()
    if !markedText.isEmpty {
      insert(text: markedText, client: targetClient)
      markedText = ""
    }
    clearMarked(client: targetClient)
  }

  private func finishCompositionOnDeactivate(client: Any?) {
    let hadComposition = !markedText.isEmpty || !candidates.isEmpty
    commitCompositionLocally(client: client)
    if hadComposition {
      _ = daemon.handleKey(keyCode: keyEscape, modifiers: 0, characters: "", keyDown: true)
    }
  }

  private func apply(outcome: KeyOutcome, client: Any?) {
    let targetClient: Any? = client ?? self.client()
    let hadMarkedText = !markedText.isEmpty
    let didInsert = !outcome.commitText.isEmpty
    if didInsert {
      insert(text: outcome.commitText, client: targetClient)
      markedText = ""
      candidates = []
      comments = []
      selectedIndex = 0
    }
    let nextPreedit = outcome.preedit
    if !nextPreedit.isEmpty {
      if nextPreedit != markedText || didInsert {
        setMarked(text: nextPreedit, client: targetClient)
      }
      markedText = nextPreedit
    } else if !didInsert && hadMarkedText {
      setMarked(text: "", client: targetClient)
      markedText = ""
    } else {
      markedText = ""
    }
    candidates = outcome.candidates
    comments = outcome.comments
    selectedIndex = Int(outcome.selectedIndex)
    updateCandidatePanel(client: targetClient, settings: ConfigStore.load())
  }

  private func updateCandidatePanel(client: Any?, settings: TSIMESettings) {
    if candidates.isEmpty {
      CandidatePanel.shared?.hide(for: self)
      return
    }
    let visible = Array(candidates.prefix(settings.clampedColumns))
    var index = selectedIndex
    if index < 0 {
      index = 0
    }
    if index >= visible.count {
      index = max(visible.count - 1, 0)
    }
    selectedIndex = index
    CandidatePanel.show(
      for: self, candidates: visible, selectedIndex: index, anchor: caretRect(client: client),
      settings: settings)
  }

  func pageCandidates(delta: Int) {
    let keyCode = delta < 0 ? keyUpArrow : keyDownArrow
    guard
      let outcome = daemon.handleKey(keyCode: keyCode, modifiers: 0, characters: "", keyDown: true)
    else {
      return
    }
    apply(outcome: outcome, client: client())
  }

  func selectDisplayedCandidate(index: Int) {
    guard index >= 0, index < candidates.count,
      let outcome = daemon.selectCandidate(index: UInt32(index))
    else {
      return
    }
    apply(outcome: outcome, client: client())
  }

  private func caretRect(client: Any?) -> NSRect {
    guard let client = client as? IMKTextInput else {
      return NSRect(x: 80, y: 80, width: 1, height: 16)
    }
    var rect = NSRect.zero
    _ = client.attributes(forCharacterIndex: 0, lineHeightRectangle: &rect)
    if rect.width <= 0 && rect.height <= 0 {
      return NSRect(x: 80, y: 80, width: 1, height: 16)
    }
    return rect
  }

  private func wireModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
    var modifiers: UInt32 = 0
    if flags.contains(.shift) {
      modifiers |= modShift
    }
    if flags.contains(.control) {
      modifiers |= modControl
    }
    if flags.contains(.option) {
      modifiers |= modOption
    }
    if flags.contains(.command) {
      modifiers |= modCommand
    }
    return modifiers
  }

  private func insert(text: String, client: Any?) {
    guard let client = client as? IMKTextInput else {
      return
    }
    client.insertText(text, replacementRange: emptyReplacementRange)
  }

  private func setMarked(text: String, client: Any?) {
    guard let client = client as? IMKTextInput else {
      return
    }
    if text.isEmpty {
      client.setMarkedText(
        "",
        selectionRange: NSRange(location: 0, length: 0),
        replacementRange: emptyReplacementRange)
      return
    }
    let range = NSRange(location: 0, length: text.utf16.count)
    var attrs =
      mark(forStyle: kTSMHiliteSelectedRawText, at: range) as? [NSAttributedString.Key: Any] ?? [:]
    attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
    attrs[.underlineColor] = NSColor.controlAccentColor
    attrs[.foregroundColor] = NSColor.labelColor
    attrs[.backgroundColor] = NSColor.controlAccentColor.withAlphaComponent(0.12)
    let attributed = NSAttributedString(string: text, attributes: attrs)
    client.setMarkedText(
      attributed,
      selectionRange: NSRange(location: text.utf16.count, length: 0),
      replacementRange: emptyReplacementRange)
  }

  private func clearMarked(client: Any?) {
    if !markedText.isEmpty {
      setMarked(text: "", client: client)
      markedText = ""
    }
    candidates = []
    comments = []
    selectedIndex = 0
    CandidatePanel.shared?.hide(for: self)
  }
}
