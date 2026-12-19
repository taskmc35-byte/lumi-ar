import AVFoundation

/// Fotocamera frontale a specchio, come lo schermo di EyePet. Si gioca in orizzontale.
/// Se c'è la fotocamera TrueDepth, fornisce anche la profondità di ogni punto dell'immagine.
final class CameraController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                              AVCaptureDataOutputSynchronizerDelegate {
    let session = AVCaptureSession()
    private(set) var device: AVCaptureDevice?
    private(set) var hasDepth = false
    private let output = AVCaptureVideoDataOutput()
    private let depthOutput = AVCaptureDepthDataOutput()
    private var synchronizer: AVCaptureDataOutputSynchronizer?
    private let sessionQueue = DispatchQueue(label: "lumi.camera.session")
    private let frameQueue = DispatchQueue(label: "lumi.camera.frames")

    /// Chiamato per ogni fotogramma, sulla coda dei fotogrammi.
    var onFrame: ((CMSampleBuffer) -> Void)?
    /// Chiamato con la profondità sincronizzata al fotogramma, sulla coda dei fotogrammi.
    var onDepth: ((AVDepthData) -> Void)?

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

        let trueDepth = AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front)
        guard let device = trueDepth ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
            throw CameraError.noFrontCamera
        }
        self.device = device
        let input = try AVCaptureDeviceInput(device: device)
        if session.canAddInput(input) { session.addInput(input) }

        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        ]
        if session.canAddOutput(output) { session.addOutput(output) }

        var wantDepth = trueDepth != nil
        if wantDepth, session.canAddOutput(depthOutput) {
            session.addOutput(depthOutput)
            depthOutput.isFilteringEnabled = true
            depthOutput.alwaysDiscardsLateDepthData = true
        } else {
            wantDepth = false
        }

        hasDepth = useWidestFormat(device, withDepth: wantDepth)

        // I fotogrammi analizzati devono essere identici all'immagine a schermo:
        // stessa rotazione (impostata da setFrameRotation) e specchiati.
        for connection in [output.connection(with: .video), depthOutput.connection(with: .depthData)].compactMap({ $0 }) {
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
        }

        if hasDepth {
            let sync = AVCaptureDataOutputSynchronizer(dataOutputs: [output, depthOutput])
            sync.setDelegate(self, queue: frameQueue)
            synchronizer = sync
        } else {
            if session.outputs.contains(depthOutput) { session.removeOutput(depthOutput) }
            output.setSampleBufferDelegate(self, queue: frameQueue)
        }
    }

    /// Sceglie il formato 16:9 con l'angolo di ripresa più ampio, senza superare il Full HD.
    /// Restituisce true se è attiva anche la profondità.
    private func useWidestFormat(_ device: AVCaptureDevice, withDepth: Bool) -> Bool {
        func size(_ f: AVCaptureDevice.Format) -> CMVideoDimensions {
            CMVideoFormatDescriptionGetDimensions(f.formatDescription)
        }
        func candidates(needDepth: Bool) -> [AVCaptureDevice.Format] {
            device.formats.filter { f in
                let d = size(f)
                let ratio = Double(d.width) / Double(max(1, d.height))
                return d.width >= 1280 && d.width <= 1920
                    && abs(ratio - 16.0 / 9.0) < 0.02
                    && f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 30 }
                    && (!needDepth || !f.supportedDepthDataFormats.isEmpty)
            }
        }
        func widest(_ list: [AVCaptureDevice.Format]) -> AVCaptureDevice.Format? {
            list.max { a, b in
                if abs(a.videoFieldOfView - b.videoFieldOfView) > 0.5 {
                    return a.videoFieldOfView < b.videoFieldOfView
                }
                return size(a).width > size(b).width   // a parità di angolo, il più leggero
            }
        }

        var depthOn = false
        var best = withDepth ? widest(candidates(needDepth: true)) : nil
        if best != nil { depthOn = true } else { best = widest(candidates(needDepth: false)) }

        do {
            try device.lockForConfiguration()
            if let best {
                session.sessionPreset = .inputPriority
                device.activeFormat = best
                if depthOn {
                    let depthFormats = best.supportedDepthDataFormats
                    let float16 = depthFormats.filter {
                        CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_DepthFloat16
                    }
                    let chosen = (float16.isEmpty ? depthFormats : float16).max {
                        CMVideoFormatDescriptionGetDimensions($0.formatDescription).width <
                        CMVideoFormatDescriptionGetDimensions($1.formatDescription).width
                    }
                    device.activeDepthDataFormat = chosen
                    depthOn = chosen != nil
                }
            } else {
                session.sessionPreset = .hd1280x720
            }
            device.videoZoomFactor = device.minAvailableVideoZoomFactor
            device.unlockForConfiguration()
        } catch {
            session.sessionPreset = .hd1280x720
            depthOn = false
        }
        return depthOn
    }

    /// Ruota i fotogrammi analizzati come l'anteprima, così mano e schermo coincidono.
    func setFrameRotation(_ angle: CGFloat) {
        sessionQueue.async { [output, depthOutput] in
            for connection in [output.connection(with: .video), depthOutput.connection(with: .depthData)].compactMap({ $0 }) {
                if connection.isVideoRotationAngleSupported(angle) {
                    connection.videoRotationAngle = angle
                }
            }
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

    // Senza profondità
    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        onFrame?(sampleBuffer)
    }

    // Con profondità: fotogramma e profondità arrivano insieme
    func dataOutputSynchronizer(_ synchronizer: AVCaptureDataOutputSynchronizer,
                                didOutput collection: AVCaptureSynchronizedDataCollection) {
        if let video = collection.synchronizedData(for: output) as? AVCaptureSynchronizedSampleBufferData,
           !video.sampleBufferWasDropped {
            onFrame?(video.sampleBuffer)
        }
        if let depth = collection.synchronizedData(for: depthOutput) as? AVCaptureSynchronizedDepthData,
           !depth.depthDataWasDropped {
            onDepth?(depth.depthData)
        }
    }
}
