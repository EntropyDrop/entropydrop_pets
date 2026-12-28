import Cocoa
import WebKit

@MainActor
final class Capture: NSObject, WKScriptMessageHandler {
  weak var panel: PetWindow?
  var ready = false
  var count = 0
  var invalid = 0

  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    guard let body = message.body as? [String:Any] else { return }
    switch body["type"] as? String {
    case "petReady": ready = true
    case "petProjection":
      guard let projection = PetProjection(body) else { invalid += 1; return }
      panel?.projection = projection
      count += 1
    default: break
    }
  }
}

@main @MainActor
struct PetTests {
  enum Failure: Error { case timeout, invalid(String) }

  static func require(_ condition: Bool, _ name: String) throws {
    if !condition { throw Failure.invalid(name) }
  }

  static func wait(_ condition: () -> Bool) async throws {
    for _ in 0..<300 {
      if condition() { return }
      try await Task.sleep(nanoseconds: 40_000_000)
    }
    throw Failure.timeout
  }

  static func main() async throws {
    NSApplication.shared.setActivationPolicy(.prohibited)
    let config = WKWebViewConfiguration()
    let root = URL(fileURLWithPath:CommandLine.arguments[1], isDirectory:true)
    let capture = Capture()
    config.websiteDataStore = .nonPersistent()
    config.setURLSchemeHandler(LocalAssetSchemeHandler(webRoot: root), forURLScheme:"voxelpup")
    config.userContentController.add(capture, name:"voxelpup")
    // Keep the real WebGL renderer and advance the clock without presenting a panel.
    config.userContentController.addUserScript(WKUserScript(source: """
      let pending=[], stamp=0;
      window.requestAnimationFrame = cb => pending.push(cb);
      window.advanceTestClock = n => {
        while(n-- > 0) {
          stamp+=45;
          const previous=pending;
          pending=[];
          for(const tick of previous) tick(stamp);
        }
      };
      """, injectionTime:.atDocumentStart, forMainFrameOnly:true))
    defer { config.userContentController.removeScriptMessageHandler(forName:"voxelpup") }
    let panel = PetWindow(size:220,configuration:config)
    capture.panel = panel
    panel.webView.load(URLRequest(url:URL(string:"voxelpup://app/pet.html")!))
    try await wait { capture.ready }
    let initial = panel.frame.minY + panel.footFraction * panel.frame.height
    for (size,dog,facing) in [(160,"chihuahua","right"),(290,"shepherd","left"),(220,"corgi","right")] {
      let before = capture.count
      panel.resizeKeepingBottomCenter(to:CGFloat(size))
      panel.applyPetJSON("dog", "{\"preset\":\"\(dog)\",\"coat\":\"invalid\",\"bodyScale\":-5}")
      panel.applyAnimation("none")
      panel.applyFacing(facing)
      _ = try await panel.webView.evaluateJavaScript("advanceTestClock(28)")
      try await wait { capture.count > before && panel.projection != nil }
      let frame = panel.frame
      try require(abs(frame.height-CGFloat(size)) < 0.51, "size")
      try require(abs(frame.minY + panel.footFraction * frame.height - initial) < 1.1, "foot drift")
      try require(panel.fetchContacts.count == 3, "contacts")
      let nose = panel.fetchContacts[2]
      try require(facing == "left" ? nose.x < frame.midX : nose.x > frame.midX, "turn")
      for point in panel.fetchContacts {
        panel.updateClickThrough(mouseLocation:point, isDragging:false)
        try require(!panel.ignoresMouseEvents, "paw/nose hit")
      }
      let corner = CGPoint(x:frame.minX+1,y:frame.maxY-1)
      panel.updateClickThrough(mouseLocation:corner,isDragging:false)
      try require(panel.ignoresMouseEvents, "transparent corner")
      panel.updateClickThrough(mouseLocation:corner,isDragging:true)
      try require(!panel.ignoresMouseEvents, "drag capture")
      let idleCount = capture.count
      _ = try await panel.webView.evaluateJavaScript("advanceTestClock(10)")
      try require(capture.count == idleCount, "redundant static mask")
      print("PASS \(dog) \(size) pt \(facing), contacts, hit, drag, fixed feet")
    }
    let lastDog = capture.count
    panel.applyPetJSON("cat", #"{"preset":"siamese"}"#)
    panel.applyAnimation("groom")
    _ = try await panel.webView.evaluateJavaScript("advanceTestClock(24)")
    try await wait { capture.count > lastDog }
    try require(panel.fetchContacts.count == 3, "cat contacts")
    let before = capture.count
    panel.applyAnimation("run")
    _ = try await panel.webView.evaluateJavaScript("advanceTestClock(20)")
    try await wait { capture.count >= before+5 }
    try require(capture.invalid == 0 && !panel.isVisible, "projection or panel visibility")
    let blob = Data(repeating:0,count:32).base64EncodedString()
    var data: [String:Any] = ["mask":blob,"size":16,"foot":0.16,
      "contacts":[[0.1,0.2],[0.5,0.8],[0.4,0.3]]]
    try require(PetProjection(data) != nil, "valid packet")
    data["contacts"] = [[-2.0,0.0],[0.0,0.0],[0.0,0.0]]
    try require(PetProjection(data) == nil, "invalid projection")
    data["contacts"] = [[0.1,0.2],[0.5,0.8],[0.4,0.3]]
    data["mask"] = "AA=="
    try require(PetProjection(data) == nil, "truncated packet")
    print("PASS \(capture.count) real WKWebView projections, no visible windows")
  }
}
