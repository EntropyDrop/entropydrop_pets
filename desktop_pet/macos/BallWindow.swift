import Cocoa

final class PixelBallView: NSView {
  var spinAngle: CGFloat = 0 {
    didSet { needsDisplay = true }
  }

  override func draw(_ dirtyRect: NSRect) {
    NSColor.clear.setFill()
    dirtyRect.fill()

    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let w = bounds.width
    let h = bounds.height

    // Subtle soft ground shadow under the ball
    let shadowRect = CGRect(x: w * 0.22, y: 2, width: w * 0.56, height: 7)
    ctx.setFillColor(NSColor(calibratedRed: 0.03, green: 0.14, blue: 0.15, alpha: 0.34).cgColor)
    ctx.fillEllipse(in: shadowRect)

    // Crisp pixelated tennis/voxel ball centered above the shadow
    ctx.saveGState()
    let cx = w * 0.5
    let cy = h * 0.5 + 2
    ctx.translateBy(x: cx, y: cy)
    ctx.rotate(by: spinAngle)

    let cell: CGFloat = 3.2
    let grid: [String] = [
      "..OOOO..",
      ".OGLLGO.",
      "OGWLLGGO",
      "OGGWWGGO",
      "OGGGWWGO",
      "OGGGGWW0",
      ".ODGGDO.",
      "..OOOO..",
    ]
    let ox = -CGFloat(grid[0].count) * cell * 0.5
    let oy = -CGFloat(grid.count) * cell * 0.5

    for (r, row) in grid.enumerated() {
      for (c, ch) in row.enumerated() {
        let color: NSColor?
        switch ch {
        case "O", "0": color = NSColor(calibratedRed: 0.11, green: 0.22, blue: 0.14, alpha: 1)
        case "G": color = NSColor(calibratedRed: 0.78, green: 0.93, blue: 0.24, alpha: 1)
        case "L": color = NSColor(calibratedRed: 0.91, green: 0.99, blue: 0.48, alpha: 1)
        case "D": color = NSColor(calibratedRed: 0.58, green: 0.76, blue: 0.14, alpha: 1)
        case "W": color = NSColor(calibratedRed: 0.97, green: 0.99, blue: 0.96, alpha: 1)
        default: color = nil
        }
        if let col = color {
          col.setFill()
          let rect = CGRect(x: ox + CGFloat(c) * cell, y: oy + CGFloat(grid.count - 1 - r) * cell, width: cell + 0.3, height: cell + 0.3)
          ctx.fill(rect)
        }
      }
    }
    ctx.restoreGState()
  }
}

final class BallWindow: NSPanel {
  let ballView: PixelBallView

  init() {
    let rect = NSRect(x: 0, y: 0, width: 44, height: 44)
    self.ballView = PixelBallView(frame: rect)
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
    ignoresMouseEvents = true
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    contentView = ballView
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}
