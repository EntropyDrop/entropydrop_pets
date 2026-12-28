import Foundation
import CoreGraphics

@main
struct FetchTests {
  static func main() {
    var total = 0
    for rate in [60, 30, 120] {
      for side in [160, 220, 290] {
        let size = CGFloat(side)
        let screen = CGRect(x: rate == 120 ? -1280 : 0, y: 62, width: 1280, height: 900)
        var caught = 0, fastest = Int.max, slowest = 0
        for start in [220, 470, 600, 640] {
          for x in stride(from:360, through:520, by:10) {
            for y in stride(from:360, through:480, by:10) {
              var pet = CGRect(x: screen.minX + CGFloat(start) - size/2, y: screen.minY - 0.16 * size,
                               width: size, height: size)
              var round = FetchRound(pet: pet, screen: screen, speedX: CGFloat(x), speedY: CGFloat(y))
              var speed: CGFloat = 0
              var reached = false
              var count = 0
              while count <= 11 * rate {
                count += 1
                let paws = [0.14, 0.22].map { CGFloat($0) * size * round.direction + pet.midX }
                let step = round.advance(dt: 1/CGFloat(rate), pet:pet, screen:screen,
                  speed:speed, airborne:false, contacts:paws.map { CGPoint(x:$0, y:screen.minY+12) })
                if step.reach { precondition(!reached); reached = true }
                if step.outcome == .caught {
                  precondition(count > rate / 3 && reached)
                  fastest = min(fastest,count)
                  slowest = max(slowest,count)
                  caught += 1
                  let again = round.advance(dt:1/60, pet:pet, screen:screen, speed:0, airborne:false, contacts:[])
                  precondition(again.outcome != .caught)
                  break
                }
                if step.outcome == .expired { break }
                pet.origin.x = step.dogX - size / 2
                speed = step.speed
              }
            }
          }
        }
        print("fetch \(side) pt / \(rate) Hz  \(caught)/884  frames \(fastest)–\(slowest)")
        precondition(caught == 884)
        total += caught
      }
    }
    let screen = CGRect(x:-800, y:0, width:800, height:700)
    let pet = CGRect(x:-400, y:0, width:220, height:220)
    var round = FetchRound(pet: pet, screen: screen)
    for _ in 0..<610 {
      _ = round.advance(dt:1/60, pet:pet, screen:screen, speed:0, airborne:true, contacts:[])
    }
    precondition(round.outcome == .expired)
    round = FetchRound(pet: pet, screen: screen)
    let other = round.advance(dt:1/60, pet:pet, screen:screen.offsetBy(dx:800,dy:0),
                              speed:0, airborne:false, contacts:[])
    precondition(other.outcome == .expired)
    print("PASS \(total) trajectories, no instant or double reward, bounded timeout and display change")
  }
}
