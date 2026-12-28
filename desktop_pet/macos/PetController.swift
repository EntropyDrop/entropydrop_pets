import Cocoa

enum PetMode: String {
  case auto
  case follow
  case idle
  case walk
  case run
  case sit
  case sleep
  case pant
  case beg
  case shake
  case belly
  case roll
  case grab
  case happy
  case none
}

private struct SurfaceLedge {
  let windowID: CGWindowID
  let minX: CGFloat
  let maxX: CGFloat
  let topY: CGFloat
}

final class PetController {
  private unowned let window: PetWindow
  private var ballWindow: BallWindow?
  private var timer: Timer?
  private var lastTick: CFTimeInterval = CACurrentMediaTime()

  var onStatusChanged: (() -> Void)?
  var onAffinityEarned: ((Int, String) -> Void)?
  var onPlaySound: ((String) -> Void)?

  private(set) var mode: PetMode = .auto
  var gravityEnabled: Bool = true
  var isCat = false

  private var currentAnim: String = "idle"
  private var currentFacing: String = "right"
  private var velocityX: CGFloat = 0
  private var targetVelocityX: CGFloat = 0
  private var velocityY: CGFloat = 0
  private var accelX: CGFloat = 0
  private var stateRemaining: Double = 3.0
  private var isDragging = false
  private var isFalling = false
  private var isHidden = false
  private var proximityHoldActive = false
  private var proximityHoldName: String = ""
  private var wasCursorNearWindow = false

  // 60Hz mouse-drag scruff pendulum kinematics
  private var lastDragOrigin: NSPoint = .zero
  private var dragVelX: CGFloat = 0
  private var dragVelY: CGFloat = 0
  private var prevDragVelX: CGFloat = 0
  private var prevDragVelY: CGFloat = 0

  // Active temporary interaction overrides
  private var reactionUntil: CFTimeInterval = 0
  private var feedingUntil: CFTimeInterval = 0
  private var fetch: FetchRound?
  private var isFetching: Bool { fetch != nil }

  // Window-top perching state
  private var perchedWindowID: CGWindowID?
  private var cachedLedges: [SurfaceLedge] = []
  private var lastLedgeScan: CFTimeInterval = 0
  private var lastLookUpdate: CFTimeInterval = 0

  private var reactionCount = 0
  private var cuteNotes: [String] { [isCat ? "喵!" : "汪!", "开心 ♥", "贴贴~", "摇尾巴 ♪", isCat ? "呼噜~" : "哈气~"] }

  private var footInset: CGFloat {
    // Visual paws sit slightly above the bottom border of the transparent square canvas.
    return window.frame.height * window.footFraction
  }

  var statusSummary: String {
    if isHidden { return "已隐藏休息中" }
    if isFetching { return "追球接球中 🎾" }
    if feedingUntil > 0 { return "开心吃零食中 🍖" }
    if isDragging { return "被拎在半空中~" }
    if isFalling { return "自由落体中…" }
    if proximityHoldActive {
      switch proximityHoldName {
      case "shake": return "伸爪和你握手 🐾"
      case "beg": return "立起身子求抱抱 ♥"
      case "belly": return "肚皮朝天讨摸摸 ♥"
      case "roll": return "开心打滚中 ♪"
      default: return "和你互动中 ♥"
      }
    }
    if perchedWindowID != nil {
      switch currentAnim {
      case "sleep": return "在窗口顶打盹 Zzz"
      case "sit": return "在窗口顶端坐"
      case "pant": return "在窗口顶吐舌哈气"
      case "walk", "run": return "在窗口顶散步"
      default: return "蹲在窗口顶陪你"
      }
    }
    switch mode {
    case .auto:
      switch currentAnim {
      case "sleep": return "正在打盹 Zzz"
      case "sit": return "乖巧坐着看你"
      case "beg": return "立起身子求抱抱 ♥"
      case "pant": return "开心吐舌哈气"
      case "run": return "撒欢奔跑中"
      case "walk": return "自由漫步中"
      case "happy": return "开心蹦跳中"
      default: return "待机摇尾巴"
      }
    case .follow: return "正在跟随鼠标"
    case .idle: return "待机"
    case .walk: return "原地散步"
    case .run: return "原地奔跑"
    case .sit: return "乖巧坐下"
    case .sleep: return "趴下打盹 Zzz"
    case .pant: return "吐舌哈气"
    case .beg: return "求抱抱撒娇"
    case .shake: return "伸爪握手"
    case .belly: return "肚皮朝天"
    case .roll: return "开心打滚"
    case .grab: return "悬空拎起姿态"
    case .happy: return "欢跳"
    case .none: return "静止"
    }
  }

  init(window: PetWindow) {
    self.window = window
    placeOnScreenBottom()
  }

  func start() {
    guard timer == nil else { return }
    lastTick = CACurrentMediaTime()
    let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
      self?.step()
    }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  func stop() {
    timer?.invalidate()
    timer = nil
    clearBall()
  }

  func setHidden(_ hidden: Bool) {
    isHidden = hidden
    if hidden {
      if isFetching { clearBall(); resumeAfterActivity() }
      window.orderOut(nil)
    } else {
      window.orderFrontRegardless()
      window.triggerReaction(isCat ? "喵!" : "汪!", kind: "note")
    }
    onStatusChanged?()
  }

  func setMode(_ newMode: PetMode) {
    mode = newMode
    reactionUntil = 0
    proximityHoldActive = false
    proximityHoldName = ""
    cancelFeeding()
    clearBall()
    targetVelocityX = 0
    switch newMode {
    case .auto:
      pickNextAutoState()
    case .follow:
      setAnim("idle")
    case .idle, .walk, .run, .sit, .sleep, .pant, .beg, .shake, .belly, .roll, .grab, .happy, .none:
      setAnim(newMode.rawValue)
      if newMode == .belly || newMode == .roll || newMode == .beg {
        setFacing("three-quarter")
      } else if newMode == .sit || newMode == .idle || newMode == .sleep || newMode == .pant || newMode == .shake || newMode == .grab {
        setFacing("front")
      }
    }
    onStatusChanged?()
  }

  func setProximityHold(active: Bool, action: String) {
    proximityHoldActive = active
    proximityHoldName = action
    if active {
      targetVelocityX = 0
      currentAnim = action
      if action == "shake" {
        currentFacing = "front"
      } else if action == "beg" {
        setFacing("three-quarter")
      }
      onPlaySound?("Pop")
      let label = action == "shake" ? "握手互动" : (action == "beg" ? "撒娇求抱抱" : "摸肚皮打滚")
      onAffinityEarned?(6, label)
    } else {
      resumeAfterActivity()
    }
    onStatusChanged?()
  }

  func placeOnScreenBottom() {
    if isFetching { clearBall(); resumeAfterActivity() }
    perchedWindowID = nil
    isFalling = false
    velocityX = 0
    targetVelocityX = 0
    velocityY = 0
    let screen = activeScreen()
    let visible = screen.visibleFrame
    let size = window.frame.size
    let x = min(max(visible.minX + 40, visible.midX - size.width / 2), visible.maxX - size.width - 40)
    let y = visible.minY - footInset
    window.setFrameOrigin(NSPoint(x: x, y: y))
    window.notifyLanding(impactSpeed: 210)
    window.applyPhysicsState(vx: 0, vy: 0, ax: 0, ay: 0, isGrabbed: false, isAirborne: false)
    onStatusChanged?()
  }

  func beginDrag() {
    let wasBegging = (currentAnim == "beg")
    isDragging = true
    isFalling = false
    proximityHoldActive = false
    proximityHoldName = ""
    perchedWindowID = nil
    targetVelocityX = 0
    velocityX = 0
    velocityY = 0
    lastDragOrigin = window.frame.origin
    dragVelX = 0
    dragVelY = 0
    prevDragVelX = 0
    prevDragVelY = 0
    cancelFeeding()
    clearBall()
    setFacing("front")
    setAnim("grab")
    window.applyPhysicsState(vx: 0, vy: 0, ax: 0, ay: 0, isGrabbed: true, isAirborne: true)
    if wasBegging {
      window.triggerReaction("♥")
      window.triggerReaction("抱到啦~ ♥", kind: "note")
      onPlaySound?("Glass")
      onAffinityEarned?(10, "回应求抱抱")
    }
    onStatusChanged?()
  }

  func endDrag(at origin: NSPoint) {
    isDragging = false
    let floorY = activeScreen().visibleFrame.minY - footInset
    // Carry natural release throw velocity into gravity trajectory!
    velocityX = max(-360, min(360, dragVelX * 0.42))
    velocityY = max(-420, min(360, dragVelY * 0.36))

    if gravityEnabled && (origin.y > floorY + 10 || velocityY > 45) {
      isFalling = true
      refreshLedges(force: true)
      setAnim("idle")
      window.applyPhysicsState(vx: velocityX, vy: velocityY, ax: 0, ay: -1480, isGrabbed: false, isAirborne: true)
    } else {
      velocityX = 0
      velocityY = 0
      if gravityEnabled {
        window.setFrameOrigin(NSPoint(x: origin.x, y: floorY))
      }
      window.notifyLanding(impactSpeed: 190)
      window.applyPhysicsState(vx: 0, vy: 0, ax: 0, ay: 0, isGrabbed: false, isAirborne: false)
      window.triggerReaction("♥")
      resumeAfterActivity()
    }
    onStatusChanged?()
  }

  func petTapped() {
    if isFetching { return }
    cancelFeeding()
    reactionCount += 1
    reactionUntil = CACurrentMediaTime() + 2.1
    targetVelocityX = 0
    setFacing("front")
    setAnim("happy")
    window.triggerBounce()
    window.triggerReaction("♥")
    onPlaySound?("Pop")
    onAffinityEarned?(5, "摸摸头")
    if reactionCount % 2 == 0 {
      let note = cuteNotes[(reactionCount / 2) % cuteNotes.count]
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
        self?.window.triggerReaction(note, kind: "note")
      }
    }
    onStatusChanged?()
  }

  func feedTreat() {
    if isHidden { setHidden(false) }
    clearBall()
    reactionUntil = 0
    targetVelocityX = 0
    feedingUntil = CACurrentMediaTime() + 2.8
    setFacing("right")
    setAnim("eat")
    window.showTreat(true)
    window.triggerReaction("🍖", kind: "note")
    onPlaySound?("Tink")
    onAffinityEarned?(12, "喂骨头")
    onStatusChanged?()
  }

  func throwBall() {
    if isHidden { setHidden(false) }
    cancelFeeding()
    reactionUntil = 0

    // If perched high up, hop down to screen floor to chase the ball cleanly!
    let visible = activeScreen().visibleFrame
    let floorPetY = visible.minY - footInset
    if perchedWindowID != nil || abs(window.frame.origin.y - floorPetY) > 2 {
      perchedWindowID = nil
      isFalling = true
      velocityY = 90
    }

    let ball = ballWindow ?? BallWindow()
    ballWindow = ball
    let round = FetchRound(pet: window.frame, screen: visible)
    fetch = round
    ball.setFrameOrigin(round.windowOrigin)
    ball.orderFrontRegardless()
    setFacing(round.direction > 0 ? "right" : "left")
    setAnim("run")
    window.triggerReaction("🎾 追球!", kind: "note")
    onPlaySound?("Pop")
    onStatusChanged?()
  }

  func syncInitialVisualState() {
    window.applyFacing(currentFacing)
    window.applyAnimation(currentAnim)
    window.applyPhysicsState(
      vx: velocityX,
      vy: velocityY,
      ax: 0,
      ay: 0,
      isGrabbed: isDragging,
      isAirborne: isFalling
    )
  }

  private func cancelFeeding() {
    if feedingUntil > 0 {
      feedingUntil = 0
      window.showTreat(false)
    }
  }

  private func clearBall() {
    fetch = nil
    ballWindow?.orderOut(nil)
  }

  private func resumeAfterActivity() {
    if mode == .auto {
      stateRemaining = 1.6
      targetVelocityX = 0
      setAnim("idle")
    } else if mode != .follow {
      targetVelocityX = 0
      setAnim(mode.rawValue)
    }
  }

  private func setAnim(_ anim: String) {
    guard anim != currentAnim else { return }
    currentAnim = anim
    window.applyAnimation(anim)
  }

  private func setFacing(_ dir: String) {
    guard dir != currentFacing else { return }
    currentFacing = dir
    window.applyFacing(dir)
  }

  private func activeScreen() -> NSScreen {
    let center = NSPoint(x: window.frame.midX, y: window.frame.midY)
    if let match = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
      return match
    }
    return NSScreen.main ?? NSScreen.screens.first!
  }

  // MARK: - Window-Top Ledge Detection (Quartz -> AppKit coords)

  private func refreshLedges(force: Bool = false) {
    let now = CACurrentMediaTime()
    if !force && (now - lastLedgeScan) < 0.22 { return }
    lastLedgeScan = now

    guard let rawList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
      cachedLedges = []
      return
    }
    let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
      ?? NSScreen.main?.frame.height ?? 1080
    let myPID = ProcessInfo.processInfo.processIdentifier
    let visibleTopMax = activeScreen().visibleFrame.maxY - 46

    var ledges: [SurfaceLedge] = []
    for info in rawList {
      guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
            let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != myPID,
            let winID = info[kCGWindowNumber as String] as? CGWindowID,
            let boundsDict = info[kCGWindowBounds as String] as? [String: CGFloat],
            let bx = boundsDict["X"], let by = boundsDict["Y"],
            let bw = boundsDict["Width"], let bh = boundsDict["Height"],
            bw >= 180, bh >= 110 else { continue }

      let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
      if alpha < 0.2 { continue }

      let topY = primaryHeight - by
      if topY > visibleTopMax { continue }
      ledges.append(SurfaceLedge(windowID: winID, minX: bx, maxX: bx + bw, topY: topY))
    }
    cachedLedges = ledges
  }

  // MARK: - 60Hz Main Step

  private func step() {
    let now = CACurrentMediaTime()
    let dt = min(0.05, max(0.001, now - lastTick))
    lastTick = now

    if isHidden { return }

    let mouse = NSEvent.mouseLocation
    window.updateClickThrough(mouseLocation: mouse, isDragging: isDragging)

    // 0. Live 60Hz scruff-grab double-pendulum kinematics (handles both fast sweeps & sudden stops while holding!)
    if isDragging {
      let curOrigin = window.frame.origin
      let dtCG = CGFloat(max(dt, 0.004))
      let instVX = (curOrigin.x - lastDragOrigin.x) / dtCG
      let instVY = (curOrigin.y - lastDragOrigin.y) / dtCG
      lastDragOrigin = curOrigin

      let alpha = min(1.0, CGFloat(dt * 26.0))
      dragVelX += (instVX - dragVelX) * alpha
      dragVelY += (instVY - dragVelY) * alpha

      let dragAX = (dragVelX - prevDragVelX) / dtCG
      let dragAY = (dragVelY - prevDragVelY) / dtCG
      prevDragVelX = dragVelX
      prevDragVelY = dragVelY

      window.applyPhysicsState(
        vx: dragVelX,
        vy: dragVelY,
        ax: dragAX,
        ay: dragAY,
        isGrabbed: true,
        isAirborne: true
      )
      return
    }

    // 1. Stream 60Hz cursor NDC for 3D paw/belly/nose proximity reactions & subtle head look-at
    updateCursorProximity(mouse: mouse)
    if (now - lastLookUpdate) >= 0.07 {
      lastLookUpdate = now
      updateLookAt(mouse: mouse)
    }

    // 2. Gravity fall & landing onto window top or Dock floor
    if isFalling {
      stepGravity(dt: dt)
    } else if gravityEnabled, let pid = perchedWindowID {
      verifyPerchedLedge(windowID: pid)
    }

    // 3. Active ball-fetch mini-game
    if isFetching {
      stepFetch(dt: dt)
      return
    }

    if isFalling { return }

    // 4. Active feeding bone animation
    if feedingUntil > 0 {
      targetVelocityX = 0
      stepGroundHorizontal(dt: dt, maxAccel: 340, maxBrake: 420)
      if now >= feedingUntil {
        cancelFeeding()
        reactionUntil = now + 1.5
        setFacing("front")
        setAnim("idle")
        window.triggerReaction("好香! ♥", kind: "note")
        onStatusChanged?()
      }
      return
    }

    // 5. Temporary pet-tap / post-fetch celebration
    if reactionUntil > 0 {
      targetVelocityX = 0
      stepGroundHorizontal(dt: dt, maxAccel: 340, maxBrake: 440)
      if now < reactionUntil { return }
      reactionUntil = 0
      resumeAfterActivity()
      onStatusChanged?()
    }

    // 5b. Active paw-handshake / belly-up / barrel-roll proximity interaction
    if proximityHoldActive {
      targetVelocityX = 0
      stepGroundHorizontal(dt: dt, maxAccel: 340, maxBrake: 460)
      return
    }

    // 6. Regular behavior modes
    switch mode {
    case .auto:
      stepAuto(dt: dt)
    case .follow:
      stepFollow(dt: dt, mouse: mouse)
    default:
      targetVelocityX = 0
      stepGroundHorizontal(dt: dt, maxAccel: 300, maxBrake: 400)
    }
  }

  private func stepGroundHorizontal(dt: Double, maxAccel: CGFloat, maxBrake: CGFloat, bounceAtEdges: Bool = false) {
    let dtCG = CGFloat(max(dt, 0.004))
    let rate = abs(targetVelocityX) > abs(velocityX) ? maxAccel : maxBrake
    let dv = max(-rate * dtCG, min(rate * dtCG, targetVelocityX - velocityX))
    velocityX += dv
    accelX = dv / dtCG

    if abs(velocityX) > 0.15 {
      let (minX, maxX) = activeHorizontalBounds()
      var nextX = window.frame.origin.x + velocityX * dtCG

      if nextX <= minX {
        nextX = minX
        if bounceAtEdges && targetVelocityX < 0 {
          targetVelocityX = abs(targetVelocityX)
          velocityX = 0
          setFacing("right")
        } else {
          velocityX = 0
        }
      } else if nextX >= maxX {
        nextX = maxX
        if bounceAtEdges && targetVelocityX > 0 {
          targetVelocityX = -abs(targetVelocityX)
          velocityX = 0
          setFacing("left")
        } else {
          velocityX = 0
        }
      }
      window.setFrameOrigin(NSPoint(x: nextX, y: window.frame.origin.y))
    }

    window.applyPhysicsState(
      vx: velocityX,
      vy: 0,
      ax: accelX,
      ay: 0,
      isGrabbed: false,
      isAirborne: false
    )
  }

  private func updateCursorProximity(mouse: NSPoint) {
    let f = window.frame
    let expanded = f.insetBy(dx: -36, dy: -36)
    let near = expanded.contains(mouse)
    let allowProx = (mode == .auto || mode == .follow)
      && !isDragging
      && !isFalling
      && !isFetching
      && feedingUntil <= 0
      && reactionUntil <= 0
      && currentAnim != "sleep"

    if near {
      wasCursorNearWindow = true
      let ndcX = Double(((mouse.x - f.minX) / max(1, f.width)) * 2.0 - 1.0)
      let ndcY = Double(((mouse.y - f.minY) / max(1, f.height)) * 2.0 - 1.0)
      window.applyCursorNDC(ndcX: ndcX, ndcY: ndcY, inside: true, allowProximity: allowProx)
    } else if wasCursorNearWindow {
      wasCursorNearWindow = false
      window.applyCursorNDC(ndcX: 0, ndcY: 0, inside: false, allowProximity: allowProx)
    }
  }

  private func updateLookAt(mouse: NSPoint) {
    if currentAnim != "idle" && currentAnim != "sit" && currentAnim != "pant" && currentAnim != "shake" && currentAnim != "beg" {
      window.applyLookTarget(nx: 0, ny: 0)
      return
    }
    let dx = mouse.x - window.frame.midX
    let dy = mouse.y - window.frame.midY
    let dist = hypot(dx, dy)
    if dist > 560 {
      window.applyLookTarget(nx: 0, ny: 0)
      return
    }
    let nx = max(-1.0, min(1.0, Double(dx / 240.0)))
    let ny = max(-1.0, min(1.0, Double(dy / 220.0)))
    window.applyLookTarget(nx: nx, ny: ny)
  }

  private func stepGravity(dt: Double) {
    let visible = activeScreen().visibleFrame
    let floorOriginY = visible.minY - footInset
    let prevFootY = window.frame.origin.y + footInset
    let dtCG = CGFloat(dt)

    velocityY -= 1480 * dtCG
    velocityX *= pow(0.45, dtCG)

    let minScreenX = visible.minX - 10
    let maxScreenX = visible.maxX - window.frame.width + 10
    let nextX = min(max(minScreenX, window.frame.origin.x + velocityX * dtCG), maxScreenX)
    var nextY = window.frame.origin.y + velocityY * dtCG
    let nextFootY = nextY + footInset
    let petCenterX = nextX + window.frame.width * 0.5

    // Check landing onto a visible macOS window top edge while falling (skip if chasing ball to floor)
    if !isFetching && velocityY < 0 {
      refreshLedges()
      for ledge in cachedLedges {
        if petCenterX >= ledge.minX + 26 && petCenterX <= ledge.maxX - 26 &&
           prevFootY >= ledge.topY - 12 && nextFootY <= ledge.topY + 4 {
          let impact = abs(velocityY)
          nextY = ledge.topY - footInset
          window.setFrameOrigin(NSPoint(x: nextX, y: nextY))
          isFalling = false
          velocityY = 0
          perchedWindowID = ledge.windowID
          window.notifyLanding(impactSpeed: impact)
          window.applyPhysicsState(vx: velocityX, vy: 0, ax: 0, ay: 0, isGrabbed: false, isAirborne: false)
          window.triggerReaction("♥")
          onPlaySound?("Pop")
          resumeAfterActivity()
          onStatusChanged?()
          return
        }
      }
    }

    // Land on screen floor right above the Dock
    if nextY <= floorOriginY && velocityY <= 0 {
      let impact = abs(velocityY)
      nextY = floorOriginY
      window.setFrameOrigin(NSPoint(x: nextX, y: nextY))
      isFalling = false
      velocityY = 0
      perchedWindowID = nil
      window.notifyLanding(impactSpeed: impact)
      window.applyPhysicsState(vx: velocityX, vy: 0, ax: 0, ay: 0, isGrabbed: false, isAirborne: false)
      onPlaySound?("Pop")
      if !isFetching {
        window.triggerReaction("♥")
        resumeAfterActivity()
      }
      onStatusChanged?()
      return
    }

    window.setFrameOrigin(NSPoint(x: nextX, y: nextY))
    window.applyPhysicsState(vx: velocityX, vy: velocityY, ax: 0, ay: -1480, isGrabbed: false, isAirborne: true)
  }

  private func verifyPerchedLedge(windowID: CGWindowID) {
    refreshLedges()
    guard let ledge = cachedLedges.first(where: { $0.windowID == windowID }) else {
      perchedWindowID = nil
      isFalling = true
      velocityY = 0
      setAnim("idle")
      onStatusChanged?()
      return
    }
    let petCenterX = window.frame.midX
    if petCenterX < ledge.minX + 16 || petCenterX > ledge.maxX - 16 {
      perchedWindowID = nil
      isFalling = true
      velocityY = 0
      setAnim("idle")
      onStatusChanged?()
      return
    }
    let targetY = ledge.topY - footInset
    if abs(window.frame.origin.y - targetY) > 1.5 {
      window.setFrameOrigin(NSPoint(x: window.frame.origin.x, y: targetY))
    }
  }

  private func activeHorizontalBounds() -> (CGFloat, CGFloat) {
    let visible = activeScreen().visibleFrame
    if let pid = perchedWindowID, let ledge = cachedLedges.first(where: { $0.windowID == pid }) {
      let minX = max(visible.minX, ledge.minX + 16 - window.frame.width * 0.35)
      let maxX = min(visible.maxX - window.frame.width, ledge.maxX - 16 - window.frame.width * 0.65)
      if maxX > minX + 40 {
        return (minX, maxX)
      }
    }
    return (visible.minX - 10, visible.maxX - window.frame.width + 10)
  }

  private func stepFetch(dt: Double) {
    guard var round = fetch, let ball = ballWindow else {
      clearBall()
      resumeAfterActivity()
      return
    }
    let step = round.advance(dt: CGFloat(dt), pet: window.frame, screen: activeScreen().visibleFrame,
                             speed: velocityX, airborne: isFalling, contacts: window.fetchContacts)
    fetch = round
    ball.ballView.spinAngle = round.spin
    ball.setFrameOrigin(round.windowOrigin)
    switch step.outcome {
    case .expired:
      clearBall()
      targetVelocityX = 0
      resumeAfterActivity()
      onStatusChanged?()
    case .caught:
      clearBall()
      reactionUntil = CACurrentMediaTime() + 2.4
      targetVelocityX = 0
      velocityX = 0
      window.applyPhysicsState(vx: 0, vy: 0, ax: 0, ay: 0, isGrabbed: false, isAirborne: false)
      setFacing("front")
      setAnim("happy")
      window.triggerReaction("♥")
      window.triggerReaction("接住啦! 🎾", kind: "note")
      onPlaySound?("Glass")
      onAffinityEarned?(18, "接球成功")
      onStatusChanged?()
    case .chasing:
      if isFalling { return }
      if step.reach { window.triggerBounce() }
      setFacing(round.direction > 0 ? "right" : "left")
      setAnim(abs(step.speed) > 35 ? "run" : "idle")
      accelX = (step.speed - velocityX) / CGFloat(dt)
      velocityX = step.speed
      window.setFrameOrigin(NSPoint(x: step.dogX - window.frame.width / 2, y: window.frame.minY))
      window.applyPhysicsState(vx: velocityX, vy: 0, ax: accelX, ay: 0, isGrabbed: false, isAirborne: false)
    }
  }

  private func stepAuto(dt: Double) {
    stateRemaining -= dt
    if stateRemaining <= 0 {
      pickNextAutoState()
    }
    stepGroundHorizontal(dt: dt, maxAccel: 240, maxBrake: 340, bounceAtEdges: true)
  }

  private func pickNextAutoState() {
    let roll = Double.random(in: 0..<1)
    let (minX, maxX) = activeHorizontalBounds()
    let curX = window.frame.origin.x
    let canRoam = (maxX - minX) > 90

    let chooseRight: Bool
    if curX < minX + 120 {
      chooseRight = true
    } else if curX > maxX - 120 {
      chooseRight = false
    } else {
      chooseRight = Bool.random()
    }

    // Never randomly trigger 'pant' at rest — dogs only pant naturally via staminaHeat after running!
    if canRoam && roll < 0.40 {
      let speed = CGFloat.random(in: 58...84)
      targetVelocityX = chooseRight ? speed : -speed
      setFacing(chooseRight ? "right" : "left")
      setAnim("walk")
      stateRemaining = Double.random(in: 3.5...6.5)
    } else if roll < 0.60 {
      targetVelocityX = 0
      setFacing(Bool.random() ? "front" : (chooseRight ? "right" : "left"))
      setAnim("idle")
      stateRemaining = Double.random(in: 2.8...4.8)
    } else if roll < 0.74 {
      targetVelocityX = 0
      setFacing("front")
      setAnim("sit")
      stateRemaining = Double.random(in: 3.8...6.5)
    } else if roll < 0.81 {
      // Occasional spontaneous clingy "求抱抱" asking to be picked up!
      targetVelocityX = 0
      setFacing("three-quarter")
      setAnim("beg")
      window.triggerReaction("求抱抱~ ♥", kind: "note")
      stateRemaining = Double.random(in: 2.6...3.8)
    } else if roll < 0.89 {
      // Cozy desktop nap!
      targetVelocityX = 0
      setFacing(chooseRight ? "right" : "left")
      setAnim("sleep")
      stateRemaining = Double.random(in: 6.0...10.5)
    } else if canRoam && roll < 0.97 {
      let speed = CGFloat.random(in: 150...186)
      targetVelocityX = chooseRight ? speed : -speed
      setFacing(chooseRight ? "right" : "left")
      setAnim("run")
      stateRemaining = Double.random(in: 2.6...4.0)
    } else {
      targetVelocityX = 0
      setFacing("front")
      setAnim("happy")
      window.triggerReaction("♥")
      stateRemaining = Double.random(in: 1.8...2.5)
    }
    onStatusChanged?()
  }

  private func stepFollow(dt: Double, mouse: NSPoint) {
    let petCenterX = window.frame.midX
    let dx = mouse.x - petCenterX
    let dist = abs(dx)

    if dist < 82 {
      targetVelocityX = 0
      stepGroundHorizontal(dt: dt, maxAccel: 380, maxBrake: 460)
      if abs(velocityX) < 8 {
        setFacing("front")
        setAnim("sit")
      }
      return
    }

    let dir: CGFloat = dx > 0 ? 1 : -1
    setFacing(dir > 0 ? "right" : "left")

    if dist > 260 {
      targetVelocityX = dir * 172
      setAnim("run")
    } else {
      let t = (dist - 82) / 178
      targetVelocityX = dir * (46 + t * 50)
      setAnim("walk")
    }

    stepGroundHorizontal(dt: dt, maxAccel: 380, maxBrake: 460)
  }
}
