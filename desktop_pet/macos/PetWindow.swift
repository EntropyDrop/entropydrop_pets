import Cocoa
import WebKit

final class PetWebView: WKWebView {
  var onTap: (() -> Void)?
  var onDoubleTap: (() -> Void)?
  var onDragStart: (() -> Void)?
  var onDragMove: ((NSPoint) -> Void)?
  var onDragEnd: ((NSPoint) -> Void)?
  var contextMenuProvider: (() -> NSMenu)?

  private var dragOriginScreen: NSPoint = .zero
  private var windowOriginStart: NSPoint = .zero
  private var isDragging = false

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    return true
  }

  override func mouseDown(with event: NSEvent) {
    guard let window = self.window else { return }
    dragOriginScreen = NSEvent.mouseLocation
    windowOriginStart = window.frame.origin
    isDragging = false
  }

  override func mouseDragged(with event: NSEvent) {
    guard let window = self.window else { return }
    let current = NSEvent.mouseLocation
    let dx = current.x - dragOriginScreen.x
    let dy = current.y - dragOriginScreen.y
    if !isDragging && hypot(dx, dy) > 4.0 {
      isDragging = true
      onDragStart?()
    }
    if isDragging {
      let nextOrigin = NSPoint(x: windowOriginStart.x + dx, y: windowOriginStart.y + dy)
      window.setFrameOrigin(nextOrigin)
      onDragMove?(nextOrigin)
    }
  }

  override func mouseUp(with event: NSEvent) {
    guard let window = self.window else { return }
    if isDragging {
      isDragging = false
      onDragEnd?(window.frame.origin)
    } else if event.clickCount >= 2 {
      onDoubleTap?()
    } else {
      onTap?()
    }
  }

  override func rightMouseDown(with event: NSEvent) {
    if let menu = contextMenuProvider?() {
      NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
  }
}

final class PetWindow: NSPanel {
  let webView: PetWebView
  var projection: PetProjection?
  var footFraction: CGFloat { projection?.foot ?? 0.16 }
  var fetchContacts: [CGPoint] {
    let f = frame
    return projection?.contacts.map {
      CGPoint(x: f.minX + $0.x * f.width, y: f.minY + $0.y * f.height)
    } ?? []
  }

  init(size: CGFloat, configuration: WKWebViewConfiguration) {
    let rect = NSRect(x: 240, y: 120, width: size, height: size)
    self.webView = PetWebView(frame: NSRect(origin: .zero, size: rect.size), configuration: configuration)
    super.init(
      contentRect: rect,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )

    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    level = .floating
    isFloatingPanel = true
    hidesOnDeactivate = false
    ignoresMouseEvents = false
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

    webView.autoresizingMask = [.width, .height]
    webView.setValue(false, forKey: "drawsBackground")
    webView.allowsMagnification = false
    contentView = webView
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }

  func evalPetJS(_ script: String) {
    webView.evaluateJavaScript(script, completionHandler: nil)
  }

  func applyPetJSON(_ species: String, _ json: String) {
    webView.callAsyncJavaScript("window.__voxelPupPet?.setPet(species, JSON.parse(json))",
      arguments: ["species": species, "json": json], in: nil, in: .page, completionHandler: nil)
  }

  func applyAnimation(_ name: String) {
    evalPetJS("window.__voxelPupPet?.setAnimation('\(name)');")
  }

  func applyFacing(_ dir: String) {
    evalPetJS("window.__voxelPupPet?.setFacing('\(dir)');")
  }

  func applyLookTarget(nx: Double, ny: Double) {
    evalPetJS(String(format: "window.__voxelPupPet?.setLookTarget(%.3f, %.3f);", nx, ny))
  }

  func applyCursorNDC(ndcX: Double, ndcY: Double, inside: Bool, allowProximity: Bool) {
    let script = String(
      format: "window.__voxelPupPet?.setCursorNDC(%.3f, %.3f, %@, %@);",
      ndcX, ndcY,
      inside ? "true" : "false",
      allowProximity ? "true" : "false"
    )
    evalPetJS(script)
  }

  func showTreat(_ visible: Bool) {
    evalPetJS("window.__voxelPupPet?.showTreat(\(visible ? "true" : "false"));")
  }

  func triggerBounce() {
    evalPetJS("window.__voxelPupPet?.bounce();")
  }

  func notifyLanding(impactSpeed: CGFloat) {
    evalPetJS(String(format: "window.__voxelPupPet?.notifyLanding(%.2f);", Double(impactSpeed)))
  }

  func applyPhysicsState(vx: CGFloat, vy: CGFloat, ax: CGFloat, ay: CGFloat, isGrabbed: Bool, isAirborne: Bool) {
    let script = String(
      format: "window.__voxelPupPet?.setPhysicsState(%.2f, %.2f, %.2f, %.2f, %@, %@);",
      Double(vx), Double(vy), Double(ax), Double(ay),
      isGrabbed ? "true" : "false",
      isAirborne ? "true" : "false"
    )
    evalPetJS(script)
  }

  func triggerReaction(_ text: String, kind: String = "heart") {
    let escaped = text.replacingOccurrences(of: "'", with: "\\'")
    evalPetJS("window.__voxelPupPet?.react('\(escaped)', '\(kind)');")
  }

  func updateClickThrough(mouseLocation: NSPoint, isDragging: Bool) {
    if isDragging {
      if ignoresMouseEvents { ignoresMouseEvents = false }
      return
    }
    let hit = projection?.contains(mouseLocation, in: frame) ?? false
    if ignoresMouseEvents == hit {
      ignoresMouseEvents = !hit
    }
  }

  func resizeKeepingBottomCenter(to newSize: CGFloat) {
    let old = frame
    let visible = screen?.visibleFrame ?? old
    let bounds = FetchRound.bounds(visible, width: newSize)
    let center = min(bounds.upperBound, max(bounds.lowerBound, old.midX))
    let newY = old.minY + footFraction * (old.height - newSize)
    let newRect = NSRect(x: center - newSize / 2, y: newY, width: newSize, height: newSize)
    setFrame(newRect, display: true)
  }
}
