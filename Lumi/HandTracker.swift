import Vision
import CoreMedia
import CoreGraphics

/// Una lettura della mano. I punti sono normalizzati (0...1) con origine in basso a sinistra,
/// nello spazio del fotogramma già verticale e specchiato.
struct HandSample {
    var indexTip: CGPoint
    var palm: CGPoint
    var isOpen: Bool
    var bufferSize: CGSize
}

/// Riconosce una mano davanti alla fotocamera, circa 15 volte al secondo
/// per restare leggero anche sull'iPhone 14 Pro.
final class HandTracker {
    private let request: VNDetectHumanHandPoseRequest = {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 1
        return request
    }()
    private var frameCounter = 0

    /// Restituisce `nil` quando il fotogramma viene saltato.
    /// Altrimenti restituisce `.some(nil)` se non c'è nessuna mano, o la lettura della mano.
    func process(_ sampleBuffer: CMSampleBuffer) -> HandSample?? {
        frameCounter += 1
        guard frameCounter % 2 == 0 else { return nil }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return nil }

        let size = CGSize(width: CVPixelBufferGetWidth(pixelBuffer),
                          height: CVPixelBufferGetHeight(pixelBuffer))
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return .some(nil)
        }

        guard let observation = request.results?.first,
              let points = try? observation.recognizedPoints(.all) else {
            return .some(nil)
        }

        func point(_ name: VNHumanHandPoseObservation.JointName) -> CGPoint? {
            guard let p = points[name], p.confidence > 0.3 else { return nil }
            return p.location
        }

        guard let tip = point(.indexTip), let wrist = point(.wrist) else { return .some(nil) }

        let middleMCP = point(.middleMCP) ?? wrist
        let palm = CGPoint(x: (wrist.x + middleMCP.x) / 2, y: (wrist.y + middleMCP.y) / 2)

        // Mano aperta: le punte delle dita sono lontane dal polso rispetto al palmo.
        var isOpen = false
        if let middleTip = point(.middleTip), let ringTip = point(.ringTip) {
            let palmLength = distance(wrist, middleMCP)
            let reach = (distance(wrist, middleTip) + distance(wrist, ringTip)) / 2
            isOpen = palmLength > 0 && reach / palmLength > 1.7
        }

        return .some(HandSample(indexTip: tip, palm: palm, isOpen: isOpen, bufferSize: size))
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}
