import AVFoundation
import CoreGraphics

/// Usa la profondità della fotocamera TrueDepth per capire cosa c'è davanti a Lumì.
/// Produce una maschera: bianca dove Lumì si vede, trasparente dove qualcosa di reale
/// (una mano, un oggetto, una persona) è più vicino alla fotocamera di lui.
final class DepthOcclusion {
    private let lock = NSLock()
    private var latestMap: CVPixelBuffer?
    private var creatureDepth: Float = .infinity
    private var counter = 0

    /// Distanza di Lumì dalla fotocamera (lungo l'asse di ripresa), in metri.
    func setCreatureDepth(_ depth: Float) {
        lock.lock()
        creatureDepth = depth
        lock.unlock()
    }

    /// Da chiamare sulla coda della fotocamera. Restituisce una nuova maschera, oppure nil
    /// quando il fotogramma viene saltato (circa 15 maschere al secondo).
    func process(_ depthData: AVDepthData) -> CGImage? {
        let converted = depthData.depthDataType == kCVPixelFormatType_DepthFloat32
            ? depthData
            : depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        let map = converted.depthDataMap

        lock.lock()
        latestMap = map
        let target = creatureDepth
        lock.unlock()

        counter += 1
        guard counter % 2 == 0 else { return nil }
        guard target.isFinite else { return Self.fullMask }
        return makeMask(map, hideCloserThan: target - 0.05)
    }

    /// Profondità reale (metri) nel punto dello schermo indicato, se la fotocamera la conosce.
    func depth(atScreen p: CGPoint, viewSize: CGSize) -> Float? {
        lock.lock()
        let map = latestMap
        lock.unlock()
        guard let map else { return nil }

        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(map) else { return nil }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        let rowBytes = CVPixelBufferGetBytesPerRow(map)

        // Inverso del ritaglio "aspect fill" dell'anteprima
        let scale = max(viewSize.width / CGFloat(w), viewSize.height / CGFloat(h))
        let drawn = CGSize(width: CGFloat(w) * scale, height: CGFloat(h) * scale)
        let offset = CGPoint(x: (drawn.width - viewSize.width) / 2, y: (drawn.height - viewSize.height) / 2)
        let cx = Int((p.x + offset.x) / drawn.width * CGFloat(w))
        let cy = Int((p.y + offset.y) / drawn.height * CGFloat(h))
        guard cx >= 0, cx < w, cy >= 0, cy < h else { return nil }

        // Media dei valori validi in un piccolo intorno
        var sum: Float = 0
        var count = 0
        for y in max(0, cy - 3)...min(h - 1, cy + 3) {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float32.self)
            for x in max(0, cx - 3)...min(w - 1, cx + 3) {
                let d = row[x]
                if d.isFinite && d > 0.1 && d < 6 {
                    sum += d
                    count += 1
                }
            }
        }
        return count > 4 ? sum / Float(count) : nil
    }

    private func makeMask(_ map: CVPixelBuffer, hideCloserThan limit: Float) -> CGImage? {
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(map) else { return nil }

        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        let rowBytes = CVPixelBufferGetBytesPerRow(map)
        let step = 2
        let mw = w / step, mh = h / step
        guard mw > 0, mh > 0 else { return nil }

        var pixels = [UInt8](repeating: 255, count: mw * mh * 4)
        for y in 0..<mh {
            let row = base.advanced(by: y * step * rowBytes).assumingMemoryBound(to: Float32.self)
            for x in 0..<mw {
                let d = row[x * step]
                if d.isFinite && d > 0.05 && d < limit {
                    let i = (y * mw + x) * 4
                    pixels[i] = 0
                    pixels[i + 1] = 0
                    pixels[i + 2] = 0
                    pixels[i + 3] = 0
                }
            }
        }
        return Self.image(pixels, width: mw, height: mh)
    }

    private static func image(_ pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height,
                       bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Maschera piena: Lumì si vede ovunque.
    private static let fullMask: CGImage? = image([255, 255, 255, 255], width: 1, height: 1)
}
