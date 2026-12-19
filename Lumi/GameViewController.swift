import UIKit
import AVFoundation
import SceneKit
import simd

final class GameViewController: UIViewController {
    private let camera = CameraController()
    private let hands = HandTracker()
    private let world = CreatureWorld()

    private var previewLayer: AVCaptureVideoPreviewLayer?
    private let sceneView = SCNView()
    private let fingerDot = CAShapeLayer()
    private let messageLabel = UILabel()

    private var displayLink: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var lastFinger: CGPoint?
    private var lastFingerTime: CFTimeInterval = 0
    private var cameraReady = false
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservers: [NSKeyValueObservation] = []

    override var prefersStatusBarHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        sceneView.scene = world.scene
        sceneView.pointOfView = world.cameraNode
        sceneView.backgroundColor = .clear
        sceneView.isOpaque = false
        sceneView.antialiasingMode = .multisampling4X
        sceneView.preferredFramesPerSecond = 60
        sceneView.isPlaying = true
        sceneView.frame = view.bounds
        sceneView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(sceneView)

        fingerDot.path = UIBezierPath(ovalIn: CGRect(x: -9, y: -9, width: 18, height: 18)).cgPath
        fingerDot.fillColor = UIColor(red: 0.5, green: 1, blue: 0.93, alpha: 0.55).cgColor
        fingerDot.strokeColor = UIColor.white.withAlphaComponent(0.8).cgColor
        fingerDot.lineWidth = 2
        fingerDot.isHidden = true
        view.layer.addSublayer(fingerDot)

        messageLabel.textColor = .white
        messageLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        messageLabel.numberOfLines = 0
        messageLabel.textAlignment = .center
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(messageLabel)
        NSLayoutConstraint.activate([
            messageLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            messageLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            messageLabel.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48)
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        sceneView.addGestureRecognizer(tap)

        camera.onFrame = { [weak self] buffer in
            guard let self, let result = self.hands.process(buffer) else { return }
            DispatchQueue.main.async { self.handle(result) }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        startDisplayLink()
        requestCamera()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
        displayLink?.invalidate()
        displayLink = nil
        camera.stop()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    // MARK: - Fotocamera

    private func requestCamera() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            setUpCamera()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    granted ? self.setUpCamera() : self.showMessage("Lumì non riesce a vederti.\nAttiva la fotocamera in Impostazioni.")
                }
            }
        default:
            showMessage("Lumì non riesce a vederti.\nAttiva la fotocamera in Impostazioni.")
        }
    }

    private func setUpCamera() {
        if cameraReady {
            camera.start()
            return
        }
        do {
            try camera.configure()
        } catch {
            showMessage("Fotocamera frontale non disponibile.")
            return
        }
        let layer = AVCaptureVideoPreviewLayer(session: camera.session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.insertSublayer(layer, at: 0)
        previewLayer = layer
        followDeviceRotation(previewLayer: layer)
        cameraReady = true
        showMessage(nil)
        camera.start()
    }

    /// Tiene l'immagine sempre dritta (orizzonte in piano), in qualunque verso sia girato il telefono.
    private func followDeviceRotation(previewLayer layer: AVCaptureVideoPreviewLayer) {
        guard let device = camera.device else { return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
        rotationCoordinator = coordinator
        rotationObservers = [
            coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak layer] c, _ in
                let angle = c.videoRotationAngleForHorizonLevelPreview
                DispatchQueue.main.async {
                    guard let connection = layer?.connection, connection.isVideoRotationAngleSupported(angle) else { return }
                    connection.videoRotationAngle = angle
                }
            },
            coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]) { [weak self] c, _ in
                self?.camera.setFrameRotation(c.videoRotationAngleForHorizonLevelCapture)
            }
        ]
    }

    private func showMessage(_ text: String?) {
        messageLabel.text = text
        messageLabel.isHidden = text == nil
    }

    // MARK: - Ciclo di gioco

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        lastTick = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        let dt = Float(min(0.05, now - lastTick))
        lastTick = now
        world.creature.update(dt: dt)
    }

    // MARK: - Tocco: Lumì corre dove tocchi il pavimento

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        let p = gesture.location(in: sceneView)
        let near = sceneView.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 0))
        let far = sceneView.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 1))
        let a = SIMD3<Float>(near), b = SIMD3<Float>(far)
        guard abs(b.y - a.y) > 0.0001 else { return }
        let t = -a.y / (b.y - a.y)
        guard t > 0 else { return }
        let hit = a + (b - a) * t
        world.creature.hop()
        world.creature.walk(to: hit)
    }

    // MARK: - Mani

    private func handle(_ result: HandSample?) {
        let creature = world.creature
        guard let sample = result else {
            fingerDot.isHidden = true
            creature.lookTarget = nil
            lastFinger = nil
            return
        }

        let finger = viewPoint(sample.indexTip, bufferSize: sample.bufferSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fingerDot.position = finger
        fingerDot.isHidden = false
        CATransaction.commit()

        // Dove si trova Lumì sullo schermo
        let center = creature.root.simdPosition + SIMD3<Float>(0, 0.09, 0)
        let projected = sceneView.projectPoint(SCNVector3(center))
        let creatureOnScreen = CGPoint(x: CGFloat(projected.x), y: CGFloat(projected.y))

        // Lumì segue il dito con lo sguardo
        let fingerWorld = sceneView.unprojectPoint(SCNVector3(Float(finger.x), Float(finger.y), projected.z))
        creature.lookTarget = SIMD3<Float>(fingerWorld)
        creature.noticeHand()

        // Grandezza di Lumì sullo schermo, per capire se la mano lo "tocca"
        let side = sceneView.projectPoint(SCNVector3(center + SIMD3<Float>(0.1, 0, 0)))
        let reach = max(50, hypot(CGFloat(side.x) - creatureOnScreen.x, CGFloat(side.y) - creatureOnScreen.y))

        let now = CACurrentMediaTime()
        var speed: CGFloat = 0
        if let last = lastFinger {
            speed = hypot(finger.x - last.x, finger.y - last.y) / CGFloat(max(0.001, now - lastFingerTime))
        }
        lastFinger = finger
        lastFingerTime = now

        let distance = hypot(finger.x - creatureOnScreen.x, finger.y - creatureOnScreen.y)
        if distance < reach {
            if speed > 260 {
                creature.receiveTickle(0.25)
            } else if sample.isOpen {
                creature.receivePet(0.15)
            }
        }
    }

    /// Converte un punto Vision (normalizzato, origine in basso) in un punto dello schermo,
    /// tenendo conto del ritaglio "aspect fill" dell'anteprima.
    private func viewPoint(_ p: CGPoint, bufferSize: CGSize) -> CGPoint {
        let bounds = view.bounds.size
        let scale = max(bounds.width / bufferSize.width, bounds.height / bufferSize.height)
        let drawn = CGSize(width: bufferSize.width * scale, height: bufferSize.height * scale)
        let offset = CGPoint(x: (drawn.width - bounds.width) / 2, y: (drawn.height - bounds.height) / 2)
        return CGPoint(x: p.x * drawn.width - offset.x,
                       y: (1 - p.y) * drawn.height - offset.y)
    }
}
