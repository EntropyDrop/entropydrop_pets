import Foundation
import CoreGraphics

/// Coordinates are screen points, measured at the centre of the ball, not its window.
/// The ball and the pet obey the same reachable horizontal interval.
struct FetchRound {
  enum Outcome { case chasing, caught, expired }
  struct Step {
    let outcome: Outcome
    let reach: Bool
    let dogX: CGFloat
    let speed: CGFloat
  }

  private(set) var position: CGPoint
  private(set) var velocity: CGPoint
  private(set) var spin: CGFloat = 0
  private(set) var direction: CGFloat
  private(set) var age: CGFloat = 0
  private(set) var outcome = Outcome.chasing
  private var released = false
  private var reachedAt: CGFloat?
  private let playfield: CGRect

  static func bounds(_ visible: CGRect, width: CGFloat) -> ClosedRange<CGFloat> {
    let inset = min(visible.width / 2, max(24, width / 2 - 10))
    return (visible.minX + inset)...max(visible.minX + inset, visible.maxX - inset)
  }

  init(pet: CGRect, screen: CGRect, speedX: CGFloat = .random(in: 360...520),
       speedY: CGFloat = .random(in: 360...480)) {
    playfield = screen
    direction = pet.midX < screen.midX ? 1 : -1
    let range = Self.bounds(screen, width: pet.width)
    let x = min(range.upperBound, max(range.lowerBound, pet.midX + direction * 24))
    let y = max(screen.minY + 42, min(screen.maxY - 20, pet.midY + 20))
    position = CGPoint(x: x, y: y)
    velocity = CGPoint(x: direction * speedX, y: speedY)
  }

  var windowOrigin: CGPoint { CGPoint(x: position.x - 22, y: position.y - 24) }

  mutating func advance(dt: CGFloat, pet: CGRect, screen: CGRect, speed: CGFloat,
                        airborne: Bool, contacts: [CGPoint]) -> Step {
    guard outcome == .chasing else {
      return Step(outcome: .expired, reach: false, dogX: pet.midX, speed: 0)
    }
    guard dt.isFinite, dt > 0 else {
      return Step(outcome: .chasing, reach: false, dogX: pet.midX, speed: speed)
    }
    age += dt
    guard screen == playfield, age <= 10 else {
      outcome = .expired
      return Step(outcome: .expired, reach: false, dogX: pet.midX, speed: 0)
    }
    let range = Self.bounds(screen, width: pet.width)
    let floor = screen.minY + 15
    velocity.y -= 1280 * dt
    position.x += velocity.x * dt
    position.y += velocity.y * dt
    spin -= velocity.x * dt * 0.045
    if position.x < range.lowerBound {
      position.x = range.lowerBound
      velocity.x = abs(velocity.x) * 0.72
    } else if position.x > range.upperBound {
      position.x = range.upperBound
      velocity.x = -abs(velocity.x) * 0.72
    }
    if position.y > screen.maxY - 15 {
      position.y = screen.maxY - 15
      velocity.y = -abs(velocity.y) * 0.6
    }
    if position.y <= floor {
      position.y = floor
      if abs(velocity.y) > 75 {
        velocity.y = abs(velocity.y) * 0.60
        velocity.x *= 0.84
      } else {
        velocity.y = 0
        velocity.x *= pow(0.22, dt)
      }
    }
    let dx = position.x - pet.midX
    released = released || abs(dx) > pet.width * 0.34 || age > 0.65
    guard !airborne else {
      return Step(outcome: .chasing, reach: false, dogX: pet.midX, speed: speed)
    }

    // Lead with the front paws. Use their actual projected positions and the nose
    // when available. The estimate only covers the first frames before WebGL is ready.
    if dx * direction < -pet.width * 0.10 { direction *= -1 }
    let fallback = CGPoint(x: pet.midX + direction * pet.width * 0.19, y: floor)
    let targets = contacts.isEmpty ? [fallback] : contacts
    let paw = targets.prefix(2).min { $0.y < $1.y } ?? fallback
    let lead = max(0, min(pet.width * 0.30, (paw.x - pet.midX) * direction))
    let offset = dx - direction * lead
    let reach = released && age > 0.30 && reachedAt == nil &&
      abs(offset) < max(64, pet.width * 0.34) && velocity.y <= 0
    if reach { reachedAt = age }
    let radius = 14 + pet.width * 0.055
    if let start = reachedAt, age - start >= 0.09, velocity.y <= 0,
       targets.contains(where: { hypot(position.x - $0.x, position.y - $0.y) <= radius }) {
      outcome = .caught
      return Step(outcome: .caught, reach: false, dogX: pet.midX, speed: 0)
    }

    // Leave room to brake. A small dead zone prevents oscillation at the wall.
    let goal = abs(offset) < 3 ? 0 : min(288, sqrt(2 * 600 * abs(offset))) * (offset > 0 ? 1 : -1)
    let limit = (abs(goal) > abs(speed) ? 640 : 820) * dt
    let next = speed + max(-limit, min(limit, goal - speed))
    let x = min(range.upperBound, max(range.lowerBound, pet.midX + next * dt))
    return Step(outcome: .chasing, reach: reach, dogX: x, speed: (x - pet.midX) / dt)
  }
}
