import Foundation
import CoreGraphics

struct PetProjection {
  let foot: CGFloat
  let contacts: [CGPoint]
  private let size: Int
  private let mask: Data

  init?(_ body: [String: Any]) {
    guard let size = body["size"] as? Int, (16...256).contains(size), size % 8 == 0,
          let base64 = body["mask"] as? String, base64.utf8.count == ((size * size / 8 + 2) / 3) * 4,
          let data = Data(base64Encoded: base64), data.count == size * size / 8,
          let foot = body["foot"] as? Double, (0.0...0.5).contains(foot),
          let pairs = body["contacts"] as? [[Double]], pairs.count == 3,
          pairs.allSatisfy({ $0.count == 2 && $0.allSatisfy { (0.0...1.0).contains($0) } }) else { return nil }
    self.size = size
    self.mask = data
    self.contacts = pairs.map { CGPoint(x:$0[0], y:$0[1]) }
    self.foot = CGFloat(foot)
  }

  func contains(_ point: CGPoint, in frame: CGRect) -> Bool {
    guard frame.width > 0, frame.height > 0, frame.contains(point) else { return false }
    let x = Int((point.x - frame.minX) * CGFloat(size) / frame.width)
    let y = Int((point.y - frame.minY) * CGFloat(size) / frame.height)
    // One extra cell makes a thin ear or tail easy to grab (1.7–3.0 pt).
    for row in max(0, y-1)...min(size-1, y+1) {
      for col in max(0, x-1)...min(size-1, x+1) {
        let i = row * size + col
        if mask[i / 8] & (1 << (i % 8)) != 0 { return true }
      }
    }
    return false
  }
}
