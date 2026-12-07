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

final class PositionPickerView: NSView {
  var selected: Position = .bottomMiddle { didSet { needsDisplay = true } }
  var rectFor: (Position) -> CGRect? = { _ in nil }
  var onPick: (Position) -> Void = { _ in }
  var onHover: (Position?) -> Void = { _ in }

  private var hovered: Position? {
    didSet {
      guard hovered != oldValue else { return }
      needsDisplay = true
      onHover(hovered)
    }
  }
  private let width: CGFloat = 300
  private let pad: CGFloat = 14
  private let captionHeight: CGFloat = 22
  private let screenGap: CGFloat = 18
  private let screenFill = NSColor(name: nil) { a in
    a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      ? NSColor(white: 0.17, alpha: 1) : NSColor(white: 0.96, alpha: 1)
  }

  override var isFlipped: Bool { false }

  func refresh() {
    let union = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
    let inner = width - pad * 2
    let scale = min(inner / union.width, 240 / union.height)
    setFrameSize(NSSize(width: width, height: union.height * scale + pad * 2 + captionHeight))
    needsDisplay = true
  }

  private func mapper() -> (CGRect) -> CGRect {
    let union = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
    let inner = width - pad * 2
    let scale = min(inner / union.width, 240 / union.height)
    let offsetX = pad + (inner - union.width * scale) / 2
    let offsetY = pad + captionHeight
    let raw = { (r: CGRect) in
      CGRect(
        x: offsetX + (r.minX - union.minX) * scale, y: offsetY + (r.minY - union.minY) * scale,
        width: r.width * scale, height: r.height * scale)
    }
    let gap = screenGap
    return { r in
      let c = CGPoint(x: r.midX, y: r.midY)
      guard
        let screen = NSScreen.screens.first(where: { $0.frame.contains(c) })
          ?? NSScreen.screens.min(by: {
            hypot($0.frame.midX - c.x, $0.frame.midY - c.y)
              < hypot($1.frame.midX - c.x, $1.frame.midY - c.y)
          })
      else { return raw(r) }
      let s = screen.frame
      let d = raw(s).insetBy(dx: gap / 2, dy: gap / 2)
      let kx = d.width / s.width
      let ky = d.height / s.height
      return CGRect(
        x: d.minX + (r.minX - s.minX) * kx, y: d.minY + (r.minY - s.minY) * ky,
        width: r.width * kx, height: r.height * ky)
    }
  }

  private func spots() -> [(Position, CGRect)] {
    let map = mapper()
    return Position.allCases.compactMap { pos in
      rectFor(pos).map { r in
        var m = map(r)
        if m.height < 7 { m = m.insetBy(dx: 0, dy: (m.height - 7) / 2) }
        let c = CGPoint(x: r.midX, y: r.midY)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(c) }) {
          let area = map(screen.frame).insetBy(dx: 7, dy: 7)
          m.origin.x = min(max(m.minX, area.minX), area.maxX - m.width)
          m.origin.y = min(max(m.minY, area.minY), area.maxY - m.height)
        }
        return (pos, m)
      }
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    let map = mapper()
    for screen in NSScreen.screens {
      let f = map(screen.frame)
      let body = NSBezierPath(roundedRect: f, xRadius: 6, yRadius: 6)
      screenFill.setFill()
      body.fill()
      NSColor.labelColor.withAlphaComponent(0.4).setStroke()
      body.lineWidth = 1.5
      body.stroke()

      let v = screen.visibleFrame
      let menuBar = map(CGRect(x: screen.frame.minX, y: v.maxY, width: screen.frame.width, height: screen.frame.maxY - v.maxY))
      NSColor.labelColor.withAlphaComponent(0.18).setFill()
      menuBar.fill()

      if v.minY > screen.frame.minY {
        let dockW = screen.frame.width * 0.5
        let dock = map(CGRect(x: screen.frame.midX - dockW / 2, y: screen.frame.minY + 2, width: dockW, height: v.minY - screen.frame.minY - 4))
        NSColor.labelColor.withAlphaComponent(0.25).setFill()
        NSBezierPath(roundedRect: dock, xRadius: 2, yRadius: 2).fill()
      }

      if screen.safeAreaInsets.top > 0 {
        let notchW = screen.frame.width * 0.11
        let notch = map(CGRect(x: screen.frame.midX - notchW / 2, y: v.maxY, width: notchW, height: screen.frame.maxY - v.maxY))
        NSColor.black.setFill()
        NSBezierPath(roundedRect: notch, xRadius: 2, yRadius: 2).fill()
      }

      let name = screen.localizedName as NSString
      let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.secondaryLabelColor,
      ]
      let size = name.size(withAttributes: attrs)
      name.draw(at: CGPoint(x: f.midX - size.width / 2, y: f.minY + f.height * 0.28), withAttributes: attrs)
    }

    for (pos, r) in spots() {
      let path = NSBezierPath(roundedRect: r, xRadius: 2.5, yRadius: 2.5)
      if pos == selected {
        NSColor.controlAccentColor.setFill()
      } else if pos == hovered {
        NSColor.controlAccentColor.withAlphaComponent(0.55).setFill()
      } else {
        NSColor.labelColor.withAlphaComponent(0.45).setFill()
      }
      path.fill()
    }

    let shown = hovered ?? selected
    let caption = (hovered == nil ? "선택됨: " : "") + shown.label
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.labelColor,
    ]
    let size = (caption as NSString).size(withAttributes: attrs)
    (caption as NSString).draw(at: CGPoint(x: (bounds.width - size.width) / 2, y: pad - 4), withAttributes: attrs)
  }

  private func spot(at point: CGPoint) -> Position? {
    spots().first { $0.1.insetBy(dx: -5, dy: -5).contains(point) }?.0
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
        owner: self))
  }

  override func mouseMoved(with event: NSEvent) {
    hovered = spot(at: convert(event.locationInWindow, from: nil))
  }

  override func mouseExited(with event: NSEvent) {
    hovered = nil
  }

  override func mouseUp(with event: NSEvent) {
    guard let pos = spot(at: convert(event.locationInWindow, from: nil)) else { return }
    selected = pos
    onPick(pos)
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private var observer: AXObserver?
  private var observerPID: pid_t = 0
  private var statusItem: NSStatusItem?
  private var watchedWindows = Set<AXUIElement>()
  private var placements = [AXUIElement: Placement]()
  private var trustTimer: Timer?
  private var preview: NSPanel?
  private var pickerView: PositionPickerView?
  private var lastBannerSize = CGSize(width: 344, height: 57)
  private var lastTopGap: CGFloat = 16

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

  private func bannerRect(for pos: Position, home: NSScreen, size: CGSize, topGap: CGFloat)
    -> CGRect?
  {
    guard let primaryTop = NSScreen.screens.first?.frame.maxY else { return nil }
    let preferred: NSScreen? =
      switch pos {
      case .belowNotch: notchScreen
      case _ where pos.row == 2: dockScreen
      default: nil
      }
    let v = (preferred ?? home).visibleFrame
    let axTop = primaryTop - v.maxY
    let axBottom = primaryTop - v.minY

    let x: CGFloat =
      switch pos.column {
      case 0: v.minX + K.bannerRightPadding
      case 1: v.midX - size.width / 2
      default: v.maxX - size.width - K.bannerRightPadding
      }
    let y: CGFloat =
      switch pos.row {
      case 0 where pos == .belowNotch: axTop + K.notchGap
      case 0: axTop + topGap
      case 1: (axTop + axBottom) / 2 - size.height / 2
      default: axBottom - K.dockGap - size.height
      }
    return CGRect(origin: CGPoint(x: x, y: y), size: size)
  }

  private func target(window: CGRect, banner: CGRect) -> CGPoint? {
    guard let home = screen(for: window), let primaryTop = NSScreen.screens.first?.frame.maxY
    else { return nil }
    let topGap = max(0, banner.minY - (primaryTop - home.visibleFrame.maxY))
    lastBannerSize = banner.size
    lastTopGap = topGap
    guard let rect = bannerRect(for: position, home: home, size: banner.size, topGap: topGap)
    else { return nil }
    let restOffsetX = max(0, window.width - banner.width - K.bannerRightPadding)
    return CGPoint(x: rect.minX - restOffsetX, y: rect.minY - (banner.minY - window.minY))
  }

  private func previewFrame(for pos: Position) -> CGRect? {
    let home = ncWindows.first.flatMap { $0.frame() }.flatMap(screen(for:)) ?? NSScreen.screens.first
    guard let home, let primaryTop = NSScreen.screens.first?.frame.maxY,
      let ax = bannerRect(for: pos, home: home, size: lastBannerSize, topGap: lastTopGap)
    else { return nil }
    return CGRect(x: ax.minX, y: primaryTop - ax.maxY, width: ax.width, height: ax.height)
  }

  private func showPreview(for pos: Position) {
    guard let frame = previewFrame(for: pos) else { return }

    let panel = preview ?? makePreviewPanel()
    preview = panel
    panel.setFrame(frame, display: true)
    panel.orderFrontRegardless()
  }

  private func hidePreview() {
    preview?.orderOut(nil)
  }

  private func makePreviewPanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.ignoresMouseEvents = true
    panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

    let blur = NSVisualEffectView()
    blur.material = .hudWindow
    blur.state = .active
    blur.wantsLayer = true
    blur.layer?.cornerRadius = 18
    blur.layer?.masksToBounds = true
    blur.layer?.borderWidth = 2
    blur.layer?.borderColor = NSColor.controlAccentColor.cgColor

    let icon = NSImageView(
      image: NSImage(systemSymbolName: "bell.fill", accessibilityDescription: nil) ?? NSImage())
    icon.contentTintColor = .controlAccentColor
    let label = NSTextField(labelWithString: "여기에 알림이 떠요")
    label.font = .systemFont(ofSize: 13, weight: .semibold)
    let stack = NSStackView(views: [icon, label])
    stack.spacing = 8
    stack.translatesAutoresizingMaskIntoConstraints = false
    blur.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerXAnchor.constraint(equalTo: blur.centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: blur.centerYAnchor),
    ])
    panel.contentView = blur
    return panel
  }

  func menuDidClose(_ menu: NSMenu) {
    hidePreview()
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
    pickerView?.selected = position
    pickerView?.refresh()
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
    let header = NSMenuItem(title: "알림 위치 (네모를 눌러 선택)", action: nil, keyEquivalent: "")
    header.isEnabled = false
    menu.addItem(header)
    let picker = PositionPickerView()
    picker.selected = position
    picker.rectFor = { [weak self] pos in self?.previewFrame(for: pos) }
    picker.onHover = { [weak self] pos in
      if let pos { self?.showPreview(for: pos) } else { self?.hidePreview() }
    }
    picker.onPick = { [weak self] pos in self?.select(pos) }
    picker.refresh()
    pickerView = picker
    let pickerItem = NSMenuItem()
    pickerItem.view = picker
    menu.addItem(pickerItem)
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

  private func select(_ pos: Position) {
    position = pos
    UserDefaults.standard.set(pos.rawValue, forKey: K.positionKey)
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
