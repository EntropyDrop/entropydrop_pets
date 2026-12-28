import Cocoa
import ServiceManagement
import WebKit
import UniformTypeIdentifiers

private let APP_NAME = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "EntropyDrop Pets"

private let MODE_ITEMS: [(PetMode, String)] = [
  (.auto, "自由漫步（AI + 部位感应）"),
  (.follow, "跟随鼠标"),
  (.idle, "待机"),
  (.walk, "原地散步"),
  (.run, "原地奔跑"),
  (.sit, "乖巧坐下"),
  (.sleep, "趴下打盹"),
  (.pant, "哈气"),
  (.beg, "求抱抱撒娇"),
  (.shake, "伸爪握手"),
  (.belly, "肚皮朝天"),
  (.roll, "开心打滚"),
  (.grab, "拎起悬垂"),
  (.happy, "欢跳"),
  (.none, "静止"),
]

private let SIZE_ITEMS: [(CGFloat, String)] = [
  (160, "小 (160px)"),
  (220, "中 (220px)"),
  (290, "大 (290px)"),
]

private let PREF_PET_SIZE = "voxelpup.desktop.size"
private let PREF_PET_MODE = "voxelpup.desktop.mode"
private let PREF_ALWAYS_ON_TOP = "voxelpup.desktop.alwaysOnTop"
private let PREF_GRAVITY = "voxelpup.desktop.gravity"
private let PREF_SOUND = "voxelpup.desktop.sound"
private let PREF_AFFINITY = "voxelpup.desktop.affinity"

final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler, NSWindowDelegate {
  private var statusItem: NSStatusItem!
  private var petWindow: PetWindow!
  private var petController: PetController!
  private var editorWindow: NSWindow?
  private var editorWebView: WKWebView?
  private var schemeHandler: LocalAssetSchemeHandler!

  private var editorBridge: EditorBridge!
  private var breeds: [BreedEntry] { editorBridge.breeds }
  private var currentPresetID: String = "corgi"
  private var petSize: CGFloat = 220
  private var alwaysOnTop: Bool = true
  private var gravityEnabled: Bool = true
  private var soundEnabled: Bool = false
  private var petHidden: Bool = false
  private var affinityPoints: Int = 0
  private var petWebReady = false

  private var affinityLevel: Int {
    return 1 + affinityPoints / 100
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    loadPreferences()

    guard let webRoot = Bundle.main.resourceURL?.appendingPathComponent("web") else {
      NSLog("\(APP_NAME): missing Resources/web directory")
      NSApp.terminate(nil)
      return
    }
    do {
      editorBridge = try EditorBridge(root: webRoot, export: Self.exportFile)
    } catch {
      NSLog("\(APP_NAME): missing or invalid breed catalog")
      NSApp.terminate(nil)
      return
    }
    let kind = editorBridge.species
    currentPresetID = extractPresetID(from: editorBridge.saved(kind)) ?? "corgi"
    editorBridge.onChange = { [weak self] species, json in
      guard let self else { return }
      let previous = self.currentPresetID
      self.currentPresetID = self.extractPresetID(from: json) ?? previous
      if self.petWebReady { self.petWindow.applyPetJSON(species, json) }
      self.petController?.isCat = species == "cat"
      if self.currentPresetID != previous { self.refreshStatusBarMenu() }
    }
    schemeHandler = LocalAssetSchemeHandler(webRoot: webRoot)

    setupStatusBar()
    setupPetWindow()
    refreshStatusBarMenu()
    fputs("\(APP_NAME): native window and menu ready\n", stderr)
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  private func loadPreferences() {
    let defaults = UserDefaults.standard
    let storedSize = CGFloat(defaults.double(forKey: PREF_PET_SIZE))
    if storedSize >= 140 && storedSize <= 360 {
      petSize = storedSize
    }
    if defaults.object(forKey: PREF_ALWAYS_ON_TOP) != nil {
      alwaysOnTop = defaults.bool(forKey: PREF_ALWAYS_ON_TOP)
    }
    if defaults.object(forKey: PREF_GRAVITY) != nil {
      gravityEnabled = defaults.bool(forKey: PREF_GRAVITY)
    }
    if defaults.object(forKey: PREF_SOUND) != nil {
      soundEnabled = defaults.bool(forKey: PREF_SOUND)
    }
    affinityPoints = max(0, defaults.integer(forKey: PREF_AFFINITY))
  }

  private static func exportFile(_ filename: String, data: Data, reply: @escaping EditorBridge.Reply) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = filename
    let ext = URL(fileURLWithPath: filename).pathExtension
    if let type = UTType(filenameExtension: ext) { panel.allowedContentTypes = [type] }
    panel.canCreateDirectories = true
    guard panel.runModal() == .OK, let url = panel.url else {
      reply("cancelled", nil)
      return
    }
    do {
      try data.write(to: url, options: .atomic)
      reply("saved", nil)
    } catch { reply(nil, "保存失败") }
  }

  private func addAffinity(_ delta: Int) {
    let oldLevel = affinityLevel
    affinityPoints += delta
    UserDefaults.standard.set(affinityPoints, forKey: PREF_AFFINITY)
    let newLevel = affinityLevel
    if newLevel > oldLevel {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
        self?.petWindow.triggerReaction("亲密度 Lv.\(newLevel) ★", kind: "note")
        self?.playSoundIfEnabled("Hero")
      }
    }
    refreshStatusBarMenu()
  }

  private func playSoundIfEnabled(_ name: String) {
    guard soundEnabled else { return }
    NSSound(named: NSSound.Name(name))?.play()
  }

  private func extractPresetID(from json: String) -> String? {
    guard let data = json.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let preset = obj["preset"] as? String else { return nil }
    return preset
  }

  private func setupStatusBar() {
    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    if let button = statusItem.button {
      button.image = createPawStatusIcon()
      button.toolTip = APP_NAME
    }
  }

  private func refreshStatusBarMenu() {
    statusItem.menu = buildMenu()
  }

  private func createPawStatusIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
      NSColor.black.setFill()
      let rects: [NSRect] = [
        NSRect(x: 2, y: 5, width: 3, height: 4),
        NSRect(x: 6, y: 2, width: 3, height: 5),
        NSRect(x: 10, y: 2.5, width: 3, height: 4.5),
        NSRect(x: 14, y: 6, width: 2.5, height: 4),
        NSRect(x: 5.5, y: 9, width: 7, height: 2),
        NSRect(x: 4.5, y: 10.5, width: 9, height: 5),
      ]
      for r in rects {
        NSBezierPath(roundedRect: r, xRadius: 1.0, yRadius: 1.0).fill()
      }
      return true
    }
    image.isTemplate = true
    return image
  }

  private func setupPetWindow() {
    let config = WKWebViewConfiguration()
    config.setURLSchemeHandler(schemeHandler, forURLScheme: "voxelpup")
    config.userContentController.add(self, name: "voxelpup")

    let diagJS = """
    window.addEventListener('error', (e) => {
      window.webkit?.messageHandlers?.voxelpup?.postMessage({ type: 'jsError', message: String(e.message || e.error) });
    });
    window.addEventListener('unhandledrejection', (e) => {
      window.webkit?.messageHandlers?.voxelpup?.postMessage({ type: 'jsError', message: String(e.reason) });
    });
    """
    config.userContentController.addUserScript(
      WKUserScript(source: diagJS, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    )

    petWindow = PetWindow(size: petSize, configuration: config)
    petWindow.level = alwaysOnTop ? .floating : .normal
    petController = PetController(window: petWindow)
    petController.isCat = editorBridge.species == "cat"
    petController.gravityEnabled = gravityEnabled
    petController.onStatusChanged = { [weak self] in self?.refreshStatusBarMenu() }
    petController.onAffinityEarned = { [weak self] pts, _ in self?.addAffinity(pts) }
    petController.onPlaySound = { [weak self] name in self?.playSoundIfEnabled(name) }

    if let rawMode = UserDefaults.standard.string(forKey: PREF_PET_MODE),
       let storedMode = PetMode(rawValue: rawMode) {
      petController.setMode(storedMode)
    } else {
      petController.setMode(.auto)
    }

    petWindow.webView.onTap = { [weak self] in self?.petController.petTapped() }
    petWindow.webView.onDoubleTap = { [weak self] in self?.openEditor() }
    petWindow.webView.onDragStart = { [weak self] in self?.petController.beginDrag() }
    petWindow.webView.onDragEnd = { [weak self] origin in self?.petController.endDrag(at: origin) }
    petWindow.webView.contextMenuProvider = { [weak self] in self?.buildMenu() ?? NSMenu() }

    if let url = URL(string: "voxelpup://app/pet.html") {
      petWindow.webView.load(URLRequest(url: url))
    }

    petWindow.orderFrontRegardless()
    petController.start()
  }

  private func buildMenu() -> NSMenu {
    let isCat = editorBridge.species == "cat"
    let menu = NSMenu()
    let breedName = breeds.first(where: { $0.id == currentPresetID })?.name ?? "自定义"
    let progress = affinityPoints % 100

    let header = NSMenuItem(title: "\(APP_NAME) · \(breedName) · Lv.\(affinityLevel) ♥ \(progress)/100", action: nil, keyEquivalent: "")
    header.isEnabled = false
    menu.addItem(header)

    if let summary = petController?.statusSummary {
      let stateItem = NSMenuItem(title: "状态：\(summary)", action: nil, keyEquivalent: "")
      stateItem.isEnabled = false
      menu.addItem(stateItem)
    }

    menu.addItem(.separator())

    let openEditorItem = NSMenuItem(title: "打开造型工坊（自定义外观）…", action: #selector(menuOpenEditor), keyEquivalent: "e")
    openEditorItem.target = self
    menu.addItem(openEditorItem)

    menu.addItem(.separator())

    // Interactive Play Actions
    let petItem = NSMenuItem(title: "摸摸宠物 ♥", action: #selector(menuPetDog), keyEquivalent: "")
    petItem.target = self
    menu.addItem(petItem)

    let feedItem = NSMenuItem(title: isCat ? "喂零食 🍖" : "喂小骨头 🍖", action: #selector(menuFeedTreat), keyEquivalent: "")
    feedItem.target = self
    menu.addItem(feedItem)

    let ballItem = NSMenuItem(title: "扔球玩接球 🎾", action: #selector(menuThrowBall), keyEquivalent: "")
    ballItem.target = self
    menu.addItem(ballItem)

    menu.addItem(.separator())

    let switcher = NSMenuItem(title: editorBridge.species == "dog" ? "切换到猫咪" : "切换到狗狗",
                              action: #selector(menuSwitchPet), keyEquivalent: "")
    switcher.target = self
    menu.addItem(switcher)

    // Breeds submenu
    let breedRoot = NSMenuItem(title: "切换品种", action: nil, keyEquivalent: "")
    let breedMenu = NSMenu()
    for breed in breeds {
      let item = NSMenuItem(title: breed.name, action: #selector(menuSelectBreed(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = breed.id
      if breed.id == currentPresetID {
        item.state = .on
      }
      breedMenu.addItem(item)
    }
    breedRoot.submenu = breedMenu
    menu.addItem(breedRoot)

    // Behavior modes submenu
    let modeRoot = NSMenuItem(title: "行为与骨骼动画", action: nil, keyEquivalent: "")
    let modeMenu = NSMenu()
    let catModeNames: [PetMode: String] = [.pant: "打哈欠", .beg: "歪头听", .shake: "抬爪轻拍", .grab: "伸懒腰", .happy: "扑跳"]
    for (idx, entry) in MODE_ITEMS.enumerated() {
      if idx == 2 { modeMenu.addItem(.separator()) }
      if isCat && entry.0 == .belly { continue }
      let label = isCat ? (catModeNames[entry.0] ?? entry.1) : entry.1
      let item = NSMenuItem(title: label, action: #selector(menuSelectMode(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = entry.0.rawValue
      if petController?.mode == entry.0 {
        item.state = .on
      }
      modeMenu.addItem(item)
    }
    modeRoot.submenu = modeMenu
    menu.addItem(modeRoot)

    // Size submenu
    let sizeRoot = NSMenuItem(title: "宠物大小", action: nil, keyEquivalent: "")
    let sizeMenu = NSMenu()
    for (sz, label) in SIZE_ITEMS {
      let item = NSMenuItem(title: label, action: #selector(menuSelectSize(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = NSNumber(value: Double(sz))
      if abs(petSize - sz) < 2 {
        item.state = .on
      }
      sizeMenu.addItem(item)
    }
    sizeRoot.submenu = sizeMenu
    menu.addItem(sizeRoot)

    menu.addItem(.separator())

    let gravityItem = NSMenuItem(title: "重力与窗口顶部漫步", action: #selector(menuToggleGravity), keyEquivalent: "")
    gravityItem.target = self
    gravityItem.state = gravityEnabled ? .on : .off
    menu.addItem(gravityItem)

    let soundItem = NSMenuItem(title: "互动提示音", action: #selector(menuToggleSound), keyEquivalent: "")
    soundItem.target = self
    soundItem.state = soundEnabled ? .on : .off
    menu.addItem(soundItem)

    let topItem = NSMenuItem(title: "始终置顶", action: #selector(menuToggleAlwaysOnTop), keyEquivalent: "")
    topItem.target = self
    topItem.state = alwaysOnTop ? .on : .off
    menu.addItem(topItem)

    let hideItem = NSMenuItem(title: petHidden ? "显示桌面宠物" : "暂时隐藏宠物", action: #selector(menuToggleHidden), keyEquivalent: "")
    hideItem.target = self
    menu.addItem(hideItem)

    let bottomItem = NSMenuItem(title: "回到屏幕底部", action: #selector(menuResetPosition), keyEquivalent: "")
    bottomItem.target = self
    menu.addItem(bottomItem)

    if #available(macOS 13.0, *) {
      let loginItem = NSMenuItem(title: "开机自动启动", action: #selector(menuToggleLaunchAtLogin), keyEquivalent: "")
      loginItem.target = self
      loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
      menu.addItem(loginItem)
    }

    menu.addItem(.separator())

    if let info = Bundle.main.infoDictionary,
       let version = info["CFBundleShortVersionString"] as? String,
       let revision = info["EntropyDropPetsRevision"] as? String,
       let breeds = info["EntropyDropPetsPresets"] as? Int,
       let actions = info["EntropyDropPetsActions"] as? Int {
      let title = "v\(version) · \(revision) · \(breeds) 只 · \(actions) 个动作"
      let buildInfo = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      buildInfo.isEnabled = false
      menu.addItem(buildInfo)
    }
    let quitItem = NSMenuItem(title: "退出 \(APP_NAME)", action: #selector(menuQuit), keyEquivalent: "q")
    quitItem.target = self
    menu.addItem(quitItem)

    return menu
  }

  // MARK: - Live Customizer Window

  private func openEditor() {
    if let win = editorWindow {
      win.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      return
    }

    let config = WKWebViewConfiguration()
    config.setURLSchemeHandler(schemeHandler, forURLScheme: "voxelpup")
    config.userContentController.add(self, name: "voxelpup")

    let diagJS = """
    window.addEventListener('error', (e) => {
      window.webkit?.messageHandlers?.voxelpup?.postMessage({ type: 'jsError', message: String(e.message || e.error) });
    });
    window.addEventListener('unhandledrejection', (e) => {
      window.webkit?.messageHandlers?.voxelpup?.postMessage({ type: 'jsError', message: String(e.reason) });
    });
    """
    config.userContentController.addUserScript(
      WKUserScript(source: diagJS, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    )

    editorBridge.install(on: config)

    let rect = NSRect(x: 0, y: 0, width: 1240, height: 820)
    let win = NSWindow(
      contentRect: rect,
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    win.title = "方块宠物工坊 · \(APP_NAME)（实时同步桌面宠物）"
    win.minSize = NSSize(width: 820, height: 600)
    win.center()
    win.isReleasedWhenClosed = false
    win.delegate = self

    let webView = WKWebView(frame: win.contentView!.bounds, configuration: config)
    webView.autoresizingMask = [.width, .height]
    win.contentView = webView

    if let url = URL(string: "voxelpup://app/editor.html") {
      webView.load(URLRequest(url: url))
    }

    editorWindow = win
    editorWebView = webView
    win.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func windowWillClose(_ notification: Notification) {
    if notification.object as? NSWindow === editorWindow {
      editorWebView?.evaluateJavaScript("window.voxelPetEditor?.finish()", completionHandler: nil)
    }
  }

  // MARK: - WKScriptMessageHandler

  func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
    guard let body = message.body as? [String: Any],
          let type = body["type"] as? String else { return }

    switch type {
    case "petReady":
      petWebReady = true
      fputs("\(APP_NAME): WebGL petReady!\n", stderr)
      let kind = editorBridge.species
      let json = editorBridge.saved(kind)
      if !json.isEmpty { petWindow.applyPetJSON(kind, json) }
      petController.syncInitialVisualState()

    case "jsError":
      if let msg = body["message"] as? String {
        fputs("\(APP_NAME) JS error: \(msg)\n", stderr)
      }

    case "petProjection":
      if message.webView === petWindow.webView, let value = PetProjection(body) {
        petWindow.projection = value
      }

    case "proximityAction":
      let active = (body["active"] as? Bool) ?? false
      let action = (body["action"] as? String) ?? ""
      petController.setProximityHold(active: active, action: action)

    case "rubAffinity":
      addAffinity(3)

    default:
      break
    }
  }

  // MARK: - Menu Actions

  @objc private func menuOpenEditor() {
    openEditor()
  }

  @objc private func menuPetDog() {
    if petHidden {
      petHidden = false
      petController.setHidden(false)
    }
    petController.petTapped()
  }

  @objc private func menuFeedTreat() {
    petHidden = false
    petController.feedTreat()
  }

  @objc private func menuThrowBall() {
    petHidden = false
    petController.throwBall()
  }

  @objc private func menuSwitchPet() {
    let kind = editorBridge.species == "cat" ? "dog" : "cat"
    let saved = editorBridge.saved(kind)
    let fallback = kind == "cat" ? "orange-tabby" : "corgi"
    let json = saved.isEmpty ? "{\"preset\":\"\(fallback)\"}" : saved
    editorBridge.select(kind, json, in: editorWebView)
  }

  @objc private func menuSelectBreed(_ sender: NSMenuItem) {
    guard let breedID = sender.representedObject as? String else { return }
    editorBridge.select(editorBridge.species, "{\"preset\":\"\(breedID)\"}", in: editorWebView)
    petWindow.triggerReaction("♥")
  }

  @objc private func menuSelectMode(_ sender: NSMenuItem) {
    guard let raw = sender.representedObject as? String,
          let mode = PetMode(rawValue: raw) else { return }
    petController.setMode(mode)
    UserDefaults.standard.set(raw, forKey: PREF_PET_MODE)
    refreshStatusBarMenu()
  }

  @objc private func menuSelectSize(_ sender: NSMenuItem) {
    guard let num = sender.representedObject as? NSNumber else { return }
    petSize = CGFloat(num.doubleValue)
    UserDefaults.standard.set(Double(petSize), forKey: PREF_PET_SIZE)
    petWindow.resizeKeepingBottomCenter(to: petSize)
    refreshStatusBarMenu()
  }

  @objc private func menuToggleGravity() {
    gravityEnabled.toggle()
    petController.gravityEnabled = gravityEnabled
    UserDefaults.standard.set(gravityEnabled, forKey: PREF_GRAVITY)
    if gravityEnabled {
      petController.endDrag(at: petWindow.frame.origin)
    }
    refreshStatusBarMenu()
  }

  @objc private func menuToggleSound() {
    soundEnabled.toggle()
    UserDefaults.standard.set(soundEnabled, forKey: PREF_SOUND)
    if soundEnabled { playSoundIfEnabled("Pop") }
    refreshStatusBarMenu()
  }

  @objc private func menuToggleAlwaysOnTop() {
    alwaysOnTop.toggle()
    petWindow.level = alwaysOnTop ? .floating : .normal
    UserDefaults.standard.set(alwaysOnTop, forKey: PREF_ALWAYS_ON_TOP)
    refreshStatusBarMenu()
  }

  @objc private func menuToggleHidden() {
    petHidden.toggle()
    petController.setHidden(petHidden)
    refreshStatusBarMenu()
  }

  @objc private func menuResetPosition() {
    if petHidden {
      petHidden = false
      petController.setHidden(false)
    }
    petController.placeOnScreenBottom()
    petWindow.triggerReaction(petController.isCat ? "喵!" : "汪!", kind: "note")
  }

  @objc private func menuToggleLaunchAtLogin() {
    guard #available(macOS 13.0, *) else { return }
    let service = SMAppService.mainApp
    do {
      if service.status == .enabled {
        try service.unregister()
      } else {
        try service.register()
      }
    } catch {
      NSLog("\(APP_NAME): Launch at login error: \(error)")
    }
    refreshStatusBarMenu()
  }

  @objc private func menuQuit() {
    petController.stop()
    NSApp.terminate(nil)
  }
}
