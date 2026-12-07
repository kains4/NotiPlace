import ApplicationServices
import Cocoa
import ServiceManagement

enum Position: String, CaseIterable {
  case topLeft, topMiddle, topRight
  case middleLeft, center, middleRight
  case bottomLeft, bottomMiddle, bottomRight
  case belowNotch

  var label: String {
    switch self {
    case .topLeft: "왼쪽 위"
    case .topMiddle: "가운데 위"
    case .topRight: "오른쪽 위 (기본)"
    case .middleLeft: "왼쪽 가운데"
    case .center: "정가운데"
    case .middleRight: "오른쪽 가운데"
    case .bottomLeft: "왼쪽 아래"
    case .bottomMiddle: "가운데 아래"
    case .bottomRight: "오른쪽 아래"
    case .belowNotch: "맥북 노치 바로 아래"
    }
  }

  var column: Int { self == .belowNotch ? 1 : (Position.allCases.firstIndex(of: self) ?? 0) % 3 }
  var row: Int { self == .belowNotch ? 0 : (Position.allCases.firstIndex(of: self) ?? 0) / 3 }
}

private enum K {
  static let notificationCenterBundleID = "com.apple.notificationcenterui"
  static let childrenChanged = "AXChildrenChanged"
  static let orderedChildren = "AXOrderedChildren"
  static let widgetEditorButton = "widget-editor-button"
  static let widgetPrefix = "widget-local:"
  static let maxNodes = 10_000
  static let dockGap: CGFloat = 6
  static let notchGap: CGFloat = 6
  static let bannerRightPadding: CGFloat = 16
  static let bannerSubroles: Set<String> = [
    "AXNotificationCenterBanner", "AXNotificationCenterAlert",
    "AXNotificationCenterNotification", "AXNotificationCenterBannerWindow",
  ]
  static let positionKey = "position"
}

extension AXUIElement {
  fileprivate func attr<T>(_ name: String, as _: T.Type = T.self) -> T? {
    var value: AnyObject?
    guard AXUIElementCopyAttributeValue(self, name as CFString, &value) == .success else {
      return nil
    }
    return value as? T
  }

  fileprivate func frame() -> CGRect? {
    guard
      let p = attr(kAXPositionAttribute, as: AXValue.self), AXValueGetType(p) == .cgPoint,
      let s = attr(kAXSizeAttribute, as: AXValue.self), AXValueGetType(s) == .cgSize
    else { return nil }
    var origin = CGPoint.zero
    var size = CGSize.zero
    AXValueGetValue(p, .cgPoint, &origin)
    AXValueGetValue(s, .cgSize, &size)
    return CGRect(origin: origin, size: size)
  }

  fileprivate func canMove() -> Bool {
    var settable: DarwinBoolean = false
    return AXUIElementIsAttributeSettable(self, kAXPositionAttribute as CFString, &settable)
      == .success && settable.boolValue
  }

  @discardableResult
  fileprivate func setPosition(_ point: CGPoint) -> AXError {
    var point = point
    guard let value = AXValueCreate(.cgPoint, &point) else { return .failure }
    return AXUIElementSetAttributeValue(self, kAXPositionAttribute as CFString, value)
  }

  fileprivate func children() -> [AXUIElement] {
    let direct = attr(kAXChildrenAttribute, as: [AXUIElement].self) ?? []
    let ordered = attr(K.orderedChildren, as: [AXUIElement].self) ?? []
    var seen = Set<AXUIElement>()
    return (direct + ordered).filter { seen.insert($0).inserted }
  }
}

private enum WindowKind {
  case panel, widget, other, unknown
  case banner(AXUIElement)
}

private struct Placement {
  let originalOrigin: CGPoint
  let windowFrame: CGRect
  let bannerFrame: CGRect
}

private func axCallback(
  _: AXObserver, _: AXUIElement, _: CFString, _ refcon: UnsafeMutableRawPointer?
) {
  guard let refcon else { return }
  Unmanaged<AppDelegate>.fromOpaque(refcon).takeUnretainedValue().onChange()
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private var observer: AXObserver?
  private var observerPID: pid_t = 0
  private var statusItem: NSStatusItem?
  private var watchedWindows = Set<AXUIElement>()
  private var placements = [AXUIElement: Placement]()
  private var trustTimer: Timer?

  private var position: Position =
    UserDefaults.standard.string(forKey: K.positionKey).flatMap(Position.init(rawValue:))
    ?? .bottomMiddle

  func applicationDidFinishLaunching(_: Notification) {
    setupStatusItem()
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(appLaunched(_:)),
      name: NSWorkspace.didLaunchApplicationNotification, object: nil)

    let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    if AXIsProcessTrustedWithOptions(prompt) {
      start()
    } else {
      trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
        guard AXIsProcessTrusted() else { return }
        t.invalidate()
        self?.updateIcon()
        self?.start()
      }
    }
  }

  private func start() {
    setupObserver()
    moveAll()
  }

  @objc private func appLaunched(_ note: Notification) {
    guard
      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
      app.bundleIdentifier == K.notificationCenterBundleID,
      AXIsProcessTrusted()
    else { return }
    start()
  }

  private var ncApp: NSRunningApplication? {
    NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == K.notificationCenterBundleID }
  }

  private var ncWindows: [AXUIElement] {
    guard let app = ncApp else { return [] }
    return AXUIElementCreateApplication(app.processIdentifier)
      .attr(kAXWindowsAttribute, as: [AXUIElement].self) ?? []
  }

  private func setupObserver() {
    guard let app = ncApp else { return }
    if observer != nil, observerPID == app.processIdentifier { return }

    if let old = observer {
      CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(old), .defaultMode)
    }
    observer = nil
    watchedWindows.removeAll()
    placements.removeAll()

    var obs: AXObserver?
    guard AXObserverCreate(app.processIdentifier, axCallback, &obs) == .success, let obs else {
      return
    }
    observer = obs
    observerPID = app.processIdentifier
    CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(obs), .defaultMode)

    let appElement = AXUIElementCreateApplication(app.processIdentifier)
    watch(kAXWindowCreatedNotification, appElement)
    watch(K.childrenChanged, appElement)
    refreshWatchedWindows()
  }

  private func watch(_ name: String, _ element: AXUIElement) {
    guard let observer else { return }
    AXObserverAddNotification(
      observer, element, name as CFString, Unmanaged.passUnretained(self).toOpaque())
  }

  private func refreshWatchedWindows() {
    let current = Set(ncWindows)
    watchedWindows.formIntersection(current)
    placements = placements.filter { current.contains($0.key) }
    for window in current where watchedWindows.insert(window).inserted {
      watch(K.childrenChanged, window)
      watch(kAXCreatedNotification, window)
      watch(kAXUIElementDestroyedNotification, window)
    }
  }

  fileprivate func onChange() {
    refreshWatchedWindows()
    moveAll()
  }

  private func moveAll() {
    ncWindows.forEach(move)
  }

  private func classify(_ root: AXUIElement) -> WindowKind {
    var pending = [root]
    var visited = Set<AXUIElement>()
    var hasWidget = false
    var banner: AXUIElement?

    while let element = pending.popLast() {
      guard visited.insert(element).inserted else { continue }
      guard visited.count <= K.maxNodes else { return .unknown }

      if let id = element.attr(kAXIdentifierAttribute, as: String.self) {
        if id == K.widgetEditorButton { return .panel }
        if id.hasPrefix(K.widgetPrefix) { hasWidget = true }
      }
      if banner == nil, let sub = element.attr(kAXSubroleAttribute, as: String.self),
        K.bannerSubroles.contains(sub)
      {
        banner = element
      }
      pending.append(contentsOf: element.children().reversed())
    }

    if hasWidget { return .widget }
    if let banner { return .banner(banner) }
    return .other
  }

  private func move(_ window: AXUIElement) {
    let banner: AXUIElement
    switch classify(window) {
    case .banner(let b): banner = b
    case .panel, .other: restore(window); return
    case .widget, .unknown: return
    }

    guard let bannerFrame = banner.frame(), let windowFrame = window.frame() else {
      restore(window)
      return
    }
    guard window.canMove() else { return }

    let placement =
      placements[window]
      ?? Placement(originalOrigin: windowFrame.origin, windowFrame: windowFrame, bannerFrame: bannerFrame)
    guard let target = target(window: placement.windowFrame, banner: placement.bannerFrame) else {
      return
    }
    let result = window.setPosition(target)
    if result == .success {
      placements[window] = placement
    }
    debugLog(
      "pos=\(position.rawValue) window=\(windowFrame) banner=\(bannerFrame) target=\(target) result=\(result.rawValue) after window=\(String(describing: window.frame())) banner=\(String(describing: banner.frame())) screens=\(NSScreen.screens.map { "\($0.localizedName) \($0.frame) vis \($0.visibleFrame)" })"
    )
  }

  private func debugLog(_ message: String) {
    guard UserDefaults.standard.bool(forKey: "debug") else { return }
    let url = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Logs/NotiPlace.log")
    let line = Data("\(Date()) \(message)\n".utf8)
    if let handle = try? FileHandle(forWritingTo: url) {
      _ = try? handle.seekToEnd()
      try? handle.write(contentsOf: line)
      try? handle.close()
    } else {
      try? line.write(to: url)
    }
  }

  private func restore(_ window: AXUIElement) {
    guard let p = placements[window] else { return }
    if window.setPosition(p.originalOrigin) == .success {
      placements.removeValue(forKey: window)
    }
  }

  private func screen(for windowFrame: CGRect) -> NSScreen? {
    let top = NSScreen.screens.first?.frame.maxY ?? 0
    let p = CGPoint(x: windowFrame.midX, y: top - windowFrame.midY)
    return NSScreen.screens.first { $0.frame.contains(p) }
  }

  private var notchScreen: NSScreen? {
    NSScreen.screens.first { $0.safeAreaInsets.top > 0 }
  }

  private var dockScreen: NSScreen? {
    NSScreen.screens.first { $0.visibleFrame.minY > $0.frame.minY }
  }

  private func target(window: CGRect, banner: CGRect) -> CGPoint? {
    guard let home = screen(for: window), let primaryTop = NSScreen.screens.first?.frame.maxY
    else { return nil }
    let preferred: NSScreen? =
      switch position {
      case .belowNotch: notchScreen
      case _ where position.row == 2: dockScreen
      default: nil
      }
    let dest = preferred ?? home
    let v = dest.visibleFrame
    let homeV = home.visibleFrame

    let axTop = primaryTop - v.maxY
    let axBottom = primaryTop - v.minY
    let sideGap = K.bannerRightPadding
    let topGap = max(0, banner.minY - (primaryTop - homeV.maxY))
    let restOffsetX = max(0, window.width - banner.width - K.bannerRightPadding)

    let bannerX: CGFloat =
      switch position.column {
      case 0: v.minX + sideGap
      case 1: v.midX - banner.width / 2
      default: v.maxX - banner.width - sideGap
      }
    let bannerY: CGFloat =
      switch position.row {
      case 0 where position == .belowNotch: axTop + K.notchGap
      case 0: axTop + topGap
      case 1: (axTop + axBottom) / 2 - banner.height / 2
      default: axBottom - K.dockGap - banner.height
      }

    return CGPoint(
      x: bannerX - restOffsetX,
      y: bannerY - (banner.minY - window.minY))
  }

  private func setupStatusItem() {
    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    updateIcon()
    statusItem?.menu = buildMenu()
  }

  private func updateIcon() {
    let trusted = AXIsProcessTrusted()
    statusItem?.button?.image = NSImage(
      systemSymbolName: trusted ? "bell.badge" : "bell.slash",
      accessibilityDescription: trusted ? "알림 위치" : "알림 위치 (권한 없음)")
  }

  func menuWillOpen(_ menu: NSMenu) {
    updateIcon()
    guard let status = menu.items.first else { return }
    if AXIsProcessTrusted() {
      status.title = "✅ 작동 중"
      status.action = nil
    } else {
      status.title = "⚠️ 손쉬운 사용 권한 필요 (눌러서 설정 열기)"
      status.action = #selector(openAccessibilitySettings)
    }
    status.target = self
  }

  @objc private func openAccessibilitySettings() {
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    {
      NSWorkspace.shared.open(url)
    }
  }

  private func buildMenu() -> NSMenu {
    let menu = NSMenu()
    menu.delegate = self
    menu.autoenablesItems = false
    let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    menu.addItem(statusLine)
    menu.addItem(.separator())
    let header = NSMenuItem(title: "알림 위치", action: nil, keyEquivalent: "")
    header.isEnabled = false
    menu.addItem(header)
    for pos in Position.allCases {
      if pos == .belowNotch { menu.addItem(.separator()) }
      let item = NSMenuItem(title: pos.label, action: #selector(pick(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = pos.rawValue
      item.state = pos == position ? .on : .off
      menu.addItem(item)
    }
    menu.addItem(.separator())
    let login = NSMenuItem(title: "로그인 시 자동 실행", action: #selector(toggleLogin(_:)), keyEquivalent: "")
    login.target = self
    login.state = SMAppService.mainApp.status == .enabled ? .on : .off
    menu.addItem(login)
    let quit = NSMenuItem(title: "종료", action: #selector(quit), keyEquivalent: "q")
    quit.target = self
    menu.addItem(quit)
    return menu
  }

  @objc private func pick(_ sender: NSMenuItem) {
    guard let raw = sender.representedObject as? String, let pos = Position(rawValue: raw) else {
      return
    }
    position = pos
    UserDefaults.standard.set(raw, forKey: K.positionKey)
    for item in sender.menu?.items ?? [] where item.representedObject is String {
      item.state = (item.representedObject as? String) == raw ? .on : .off
    }
    moveAll()
  }

  @objc private func toggleLogin(_ sender: NSMenuItem) {
    do {
      if SMAppService.mainApp.status == .enabled {
        try SMAppService.mainApp.unregister()
        sender.state = .off
      } else {
        try SMAppService.mainApp.register()
        sender.state = .on
      }
    } catch {
      let alert = NSAlert()
      alert.messageText = "자동 실행 설정 실패"
      alert.informativeText = error.localizedDescription
      alert.runModal()
    }
  }

  @objc private func quit() {
    for window in Array(placements.keys) { restore(window) }
    NSApp.terminate(nil)
  }
}

@main
enum Main {
  static func main() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
  }
}
