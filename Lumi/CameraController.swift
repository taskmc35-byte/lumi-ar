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

    enum CameraError: Error { case noFrontCamera }

    func configure() throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        session.sessionPreset = .hd1280x720

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
            throw CameraError.noFrontCamera
        }
        self.device = device
        let input = try AVCaptureDeviceInput(device: device)
        if session.canAddInput(input) { session.addInput(input) }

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
