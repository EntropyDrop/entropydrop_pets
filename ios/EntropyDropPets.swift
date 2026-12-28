import UIKit
import WebKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
  func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                   options: UIScene.ConnectionOptions) -> UISceneConfiguration {
    let config = UISceneConfiguration(name: nil, sessionRole: session.role)
    config.delegateClass = SceneDelegate.self
    return config
  }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?
  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
    guard let scene = scene as? UIWindowScene else { return }
    let main = UIWindow(windowScene: scene)
    main.overrideUserInterfaceStyle = .dark
    main.rootViewController = WorkshopController()
    main.makeKeyAndVisible()
    window = main
  }

  func sceneWillResignActive(_ scene: UIScene) {
    (window?.rootViewController as? WorkshopController)?.flush()
  }
}

final class WorkshopController: UIViewController, UIDocumentPickerDelegate, WKNavigationDelegate {
  private var web: WKWebView?
  private var pending: (directory: URL, reply: EditorBridge.Reply)?

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = UIColor(white: 0.05, alpha: 1)
    let root = Bundle.main.bundleURL.appendingPathComponent("web", isDirectory: true)
    do {
      let bridge = try EditorBridge(root: root) { [weak self] name, bytes, reply in
        guard let self else { reply("cancelled", nil); return }
        self.export(name, bytes, reply)
      }
      let config = WKWebViewConfiguration()
      config.setURLSchemeHandler(LocalAssetSchemeHandler(webRoot: root), forURLScheme: "voxelpup")
      bridge.install(on: config)
      let web = WKWebView(frame: view.bounds, configuration: config)
      web.navigationDelegate = self
      web.isOpaque = false
      web.scrollView.contentInsetAdjustmentBehavior = .never
      web.autoresizingMask = [.flexibleHeight, .flexibleWidth]
      view.addSubview(web)
      self.web = web
      web.load(URLRequest(url: URL(string: "voxelpup://app/editor.html")!))
      #if targetEnvironment(simulator)
      if let step = ProcessInfo.processInfo.environment["ENTROPYDROP_PETS_TEST"], ["save", "restore"].contains(step) {
        Task { await checkWorkshop(step, web, bridge) }
      }
      #endif
    } catch {
      let label = UILabel(frame: view.bounds)
      label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      label.textAlignment = .center
      label.text = "EntropyDrop Pets resources unavailable"
      view.addSubview(label)
    }
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    let allowed = action.targetFrame?.isMainFrame == true &&
      action.request.url?.absoluteString == "voxelpup://app/editor.html"
    decisionHandler(allowed ? .allow : .cancel)
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

  func flush() { web?.evaluateJavaScript("window.voxelPetEditor?.finish()", completionHandler: nil) }

  #if targetEnvironment(simulator)
  // The isolated simulator launches twice. Only the first run may change the pet.
  private func checkWorkshop(_ step: String, _ web: WKWebView, _ bridge: EditorBridge) async {
    let result = FileManager.default.temporaryDirectory.appendingPathComponent("workshop-\(step).txt")
    var selectCat = step == "save"
    var state = "Waiting for the workshop"
    for _ in 0..<180 {
      try? await Task.sleep(nanoseconds: 250_000_000)
      do {
        let query = """
          (() => {
            const canvas = document.querySelector('.pet-workshop canvas')
            const current = document.querySelector('.pet-species a[aria-current=page]')
            if (!canvas || !current || !canvas.clientWidth) return document.body?.innerText?.slice(0, 120) || 'loading'
            if (\(selectCat) && current.getAttribute('href') === '/pet/dog') {
              document.querySelector('.pet-species a:last-child').click()
              return 'switching'
            }
            return current.getAttribute('href') + ' ' + (canvas.tabIndex === 0 ? 'preview' : 'fallback')
          })()
          """
        state = try await web.evaluateJavaScript(query) as? String ?? "No page"
        if state == "switching" { selectCat = false }
        if !selectCat && state.hasPrefix("/pet/cat ") && bridge.species == "cat" && !bridge.saved("cat").isEmpty {
          try ("PASS " + state).write(to: result, atomically: true, encoding: .utf8)
          return
        }
      } catch { state = error.localizedDescription }
    }
    try? state.write(to: result, atomically: true, encoding: .utf8)
  }
  #endif

  private func export(_ name: String, _ bytes: Data, _ reply: @escaping EditorBridge.Reply) {
    guard pending == nil && presentedViewController == nil else { reply(nil, "Busy"); return }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let url = dir.appendingPathComponent(name)
      try bytes.write(to: url, options: .atomic)
      pending = (dir, reply)
      let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
      picker.delegate = self
      picker.isModalInPresentation = true
      present(picker, animated: true)
    } catch {
      try? FileManager.default.removeItem(at: dir)
      reply(nil, "Write failed")
    }
  }

  private func complete(_ result: String) {
    guard let pending else { return }
    self.pending = nil
    try? FileManager.default.removeItem(at: pending.directory)
    pending.reply(result, nil)
  }
  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { complete("cancelled") }
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    complete(urls.isEmpty ? "cancelled" : "saved")
  }
}
