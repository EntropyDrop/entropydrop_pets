import Cocoa
import WebKit

// Run against packaged files. No live defaults, save dialogs or visible panels.
@main @MainActor
struct WorkshopTests {
  enum Failure: Error { case timeout(String), mismatch(String) }

  static func check(_ ok: Bool, _ message: String) throws {
    if !ok { throw Failure.mismatch(message) }
  }

  static func wait(_ view: WKWebView, _ condition: String) async throws {
    for _ in 0..<300 {
      if try await view.evaluateJavaScript("Boolean(\(condition))") as? Bool == true { return }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    throw Failure.timeout(condition)
  }

  static func main() async throws {
    NSApplication.shared.setActivationPolicy(.prohibited)
    let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let suite = "EntropyDropPetsTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(#"{"preset":"shiba","bodyScale":115}"#, forKey: "voxelpup.desktop.dogJSON")
    var writes = 0, exports = 0
    var data = Data()
    let bridge = try EditorBridge(root: root, defaults: defaults) { name, bytes, reply in
      exports += 1
      data = bytes
      if exports == 1 { reply("cancelled", nil) }
      else if exports == 2 { reply(nil, "test error") }
      else { reply("saved", nil) }
    }
    bridge.onChange = { _,_ in writes += 1 }
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.setURLSchemeHandler(LocalAssetSchemeHandler(webRoot: root), forURLScheme: "voxelpup")
    config.userContentController.addUserScript(WKUserScript(source:
      "Object.defineProperty(window,'localStorage',{get(){throw Error('unavailable')}});",
      injectionTime: .atDocumentStart, forMainFrameOnly: true))
    bridge.install(on: config)
    let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1240, height: 820), configuration: config)
    let slider = "document.querySelector('input[type=range][min=\"70\"]')"
    let active = "document.querySelector('.pet-species a[aria-current=page]')?.getAttribute('href')"
    view.load(URLRequest(url: URL(string: "voxelpup://app/editor.html")!))
    try await wait(view, "\(slider)?.value==='115'")
    try check(writes == 0, "load must not overwrite old dog")
    _ = try await view.evaluateJavaScript("""
      const control = \(slider);
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(control,'135');
      control.dispatchEvent(new Event('input',{bubbles:true}));
      true
      """)
    try await wait(view, "\(slider).getAttribute('aria-valuetext')==='135%'")
    _ = try await view.evaluateJavaScript("window.voxelPetEditor.finish()")
    try await Task.sleep(nanoseconds: 120_000_000)
    try check(bridge.saved("dog").contains("\"bodyScale\":135"), "flush draft")
    _ = try await view.evaluateJavaScript("document.querySelector('.pet-species a:last-child').click()")
    try await wait(view, "\(active)==='/pet/cat'")
    try await Task.sleep(nanoseconds: 150_000_000)
    try check(bridge.species == "cat" && bridge.saved("dog").contains("shiba"), "cat independent save")
    print("PASS legacy save migration, draft flush, switching to cat without browser storage")
    bridge.select("cat", #"{"preset":"siamese","bodyScale":95}"#, in: view)
    try await wait(view, "\(slider)?.value==='95'")
    _ = try await view.evaluateJavaScript("""
      void window.webkit.messageHandlers.voxelPet.postMessage(
        {type:'save',version:1,epoch:1,species:'dog',json:JSON.stringify({preset:'husky'})})
        .then(reply => window.stale = reply)
      """)
    try await wait(view, "window.stale === 'stale'")
    try check(bridge.saved("cat").contains("siamese"), "late message")
    _ = try await view.evaluateJavaScript("window.beforeReload = true")
    view.reload()
    try await wait(view, "!window.beforeReload && \(slider)?.value==='95' && \(active)==='/pet/cat'")
    for index in 1...3 {
      _ = try await view.evaluateJavaScript("document.querySelector('.pet-header .pet-primary').click()")
      for _ in 0..<300 {
        if exports == index { break }
        try await Task.sleep(nanoseconds: 50_000_000)
      }
      try check(exports == index, "GLB dialog")
      try await wait(view, "!document.querySelector('.pet-primary').disabled")
    }
    try check(data.starts(with: "glTF".utf8), "invalid GLB")
    let length = data[12..<16].enumerated().reduce(0) { $0 | (Int($1.element) << (8 * $1.offset)) }
    let gltf = try JSONSerialization.jsonObject(with: data[20..<(20+length)]) as? [String: Any]
    try check((gltf?["animations"] as? [Any])?.count == 15, "expected 15 motions")
    _ = try await view.evaluateJavaScript("document.querySelector('.pet-files button:last-child').click()")
    try await Task.sleep(nanoseconds: 200_000_000)
    try check(exports == 4 && String(decoding: data, as: UTF8.self).contains("siamese"), "cat JSON")
    print("PASS stale menu message, reload, cancel, failed save, JSON and 15-clip GLB readback")
  }
}
