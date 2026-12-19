import AVFoundation

/// Fotocamera frontale a specchio, come lo schermo di EyePet. Si gioca in orizzontale.
final class CameraController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private(set) var device: AVCaptureDevice?
    private let output = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "lumi.camera.session")
    private let frameQueue = DispatchQueue(label: "lumi.camera.frames")

    /// Chiamato per ogni fotogramma, sulla coda dei fotogrammi.
    var onFrame: ((CMSampleBuffer) -> Void)?

    /// Angolo di ripresa orizzontale reale della fotocamera, in gradi.
    var horizontalFieldOfView: Float {
        device?.activeFormat.videoFieldOfView ?? 65
    }

    enum CameraError: Error { case noFrontCamera }

    func configure() throws {
        // Niente inquadratura automatica (Center Stage): ritaglia e ingrandisce l'immagine.
        AVCaptureDevice.centerStageControlMode = .app
        AVCaptureDevice.isCenterStageEnabled = false

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
            throw CameraError.noFrontCamera
        }
        self.device = device
        let input = try AVCaptureDeviceInput(device: device)
        if session.canAddInput(input) { session.addInput(input) }

        useWidestFormat(device)

        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        ]
        output.setSampleBufferDelegate(self, queue: frameQueue)
        if session.canAddOutput(output) { session.addOutput(output) }

        // I fotogrammi analizzati devono essere identici all'immagine a schermo:
        // stessa rotazione (impostata da setFrameRotation) e specchiati.
        if let connection = output.connection(with: .video) {
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
        }
    }

    /// Sceglie il formato 16:9 con l'angolo di ripresa più ampio, senza superare il Full HD.
    private func useWidestFormat(_ device: AVCaptureDevice) {
        func size(_ f: AVCaptureDevice.Format) -> CMVideoDimensions {
            CMVideoFormatDescriptionGetDimensions(f.formatDescription)
        }
        let candidates = device.formats.filter { f in
            let d = size(f)
            let ratio = Double(d.width) / Double(max(1, d.height))
            return d.width >= 1280 && d.width <= 1920
                && abs(ratio - 16.0 / 9.0) < 0.02
                && f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 30 }
        }
        let best = candidates.max { a, b in
            if abs(a.videoFieldOfView - b.videoFieldOfView) > 0.5 {
                return a.videoFieldOfView < b.videoFieldOfView
            }
            return size(a).width > size(b).width   // a parità di angolo, il più leggero
        }

        do {
            try device.lockForConfiguration()
            if let best {
                session.sessionPreset = .inputPriority
                device.activeFormat = best
            } else {
                session.sessionPreset = .hd1280x720
            }
            device.videoZoomFactor = device.minAvailableVideoZoomFactor
            device.unlockForConfiguration()
        } catch {
            session.sessionPreset = .hd1280x720
        }
    }

    /// Ruota i fotogrammi analizzati come l'anteprima, così mano e schermo coincidono.
    func setFrameRotation(_ angle: CGFloat) {
        sessionQueue.async { [output] in
            guard let connection = output.connection(with: .video),
                  connection.isVideoRotationAngleSupported(angle) else { return }
            connection.videoRotationAngle = angle
        }
    }

    func start() {
        sessionQueue.async { [session] in
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        onFrame?(sampleBuffer)
    }
}
