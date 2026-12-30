import CoreImage
import Foundation

/// The newest picture from the camera. It is kept in memory only.
final class Frames {
    /// A picture with a tiny grey copy of it, for telling whether the view changed.
    struct Shot { let jpeg: Data; fileprivate let tiny: [UInt8] }

    let queue = DispatchQueue(label: "frames")
    /// How different two pictures must be, as an average over 255 shades, for the view to count as changed.
    private let threshold: Double

    init(threshold: Double) { self.threshold = threshold }

    private let context = CIContext()
    private var newest: CIImage?
    private var settled: [UInt8] = [], previous: [UInt8] = [], shown: [UInt8] = []
    private var lastSample = Date.distantPast
    private var changed = false

    /// Call this on `queue`.
    func add(_ image: CIImage) {
        newest = image
        guard Date().timeIntervalSince(lastSample) > 0.7 else { return }
        lastSample = Date()
        let now = tiny(image)
        if settled.isEmpty { settled = now }
        if difference(now, previous) < 5, difference(now, settled) > threshold { changed = true; settled = now }
        previous = now
    }

    func clear() {
        queue.async { [self] in newest = nil; settled = []; previous = []; shown = []; changed = false }
    }

    var image: CIImage? { queue.sync { newest } }

    /// The newest picture, no wider than `width`. Claude's cost grows with its area: 512 × 288 is about 210 tokens, 1280 × 720 about 1,200.
    func shot(width: CGFloat) -> Shot? {
        queue.sync {
            guard let newest else { return nil }
            let scale = min(1, width / newest.extent.width)
            let picture = newest.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            guard let jpeg = context.jpegRepresentation(of: picture, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { return nil }
            return Shot(jpeg: jpeg, tiny: tiny(newest))
        }
    }

    /// Whether the view is clearly different from the last one Claude got.
    var isNew: Bool { queue.sync { newest.map { difference(tiny($0), shown) > threshold } ?? false } }
    func markShown() { queue.sync { if let newest { shown = tiny(newest) } } }

    func differ(_ a: Shot, _ b: Shot) -> Bool { difference(a.tiny, b.tiny) > threshold }

    /// True once after the picture has clearly changed and then held still.
    func takeChange() -> Bool {
        queue.sync { defer { changed = false }; return changed }
    }

    private func tiny(_ image: CIImage) -> [UInt8] {
        let w = 32, h = 18
        let small = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(w) / image.extent.width, y: CGFloat(h) / image.extent.height))
        var bytes = [UInt8](repeating: 0, count: w * h)
        context.render(small, toBitmap: &bytes, rowBytes: w, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        return bytes
    }

    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 255 }
        return zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count)
    }
}
