import UIKit
import AVFoundation
import SceneKit
import CoreMotion
import simd

final class GameViewController: UIViewController {
    private let camera = CameraController()
    private let hands = HandTracker()
    private let world = CreatureWorld()
    private let motion = CMMotionManager()
    private let occlusion = DepthOcclusion()
    private let occlusionMask = CALayer()

    private var previewLayer: AVCaptureVideoPreviewLayer?
    private let sceneView = SCNView()
    private let fingerDot = CAShapeLayer()
    private let messageLabel = UILabel()

    private var displayLink: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var lastFinger: CGPoint?
    private var lastFingerTime: CFTimeInterval = 0
    private var cameraReady = false
    private var cameraPitch: Float = 0
    private var lastPalm: CGPoint?
    private var palmHistory: [(time: CFTimeInterval, point: CGPoint)] = []
    private var lastPatTime: CFTimeInterval = 0
    private var pinchStartScale: Float = 1
    private var lastFloorRefine: CFTimeInterval = 0
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservers: [NSKeyValueObservation] = []

    private let placeHint = "Appoggia il telefono e tocca il pavimento\ndove vuoi far comparire Lumì"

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
        fingerDot.isHidden = true   // segno di debug: non viene mostrato

        messageLabel.textColor = .white
        messageLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        messageLabel.numberOfLines = 0
        messageLabel.textAlignment = .center
        messageLabel.layer.shadowColor = UIColor.black.cgColor
        messageLabel.layer.shadowOpacity = 0.7
        messageLabel.layer.shadowRadius = 4
        messageLabel.layer.shadowOffset = .zero
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(messageLabel)
        NSLayoutConstraint.activate([
            messageLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            messageLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 40),
            messageLabel.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -96)
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        sceneView.addGestureRecognizer(tap)

        // Tenere premuto: riposiziona Lumì e il pavimento
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleHold(_:)))
        hold.minimumPressDuration = 0.6
        sceneView.addGestureRecognizer(hold)

        // Pizzico con due dita: Lumì più grande o più piccolo
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        sceneView.addGestureRecognizer(pinch)

        occlusionMask.contentsGravity = .resize
        occlusionMask.magnificationFilter = .linear
        occlusionMask.minificationFilter = .linear

        // Lumì va solo dove il sensore vede davvero pavimento
        world.creature.isWalkable = { [weak self] target in
            self?.isFloor(at: target) ?? true
        }

        camera.onFrame = { [weak self] buffer in
            guard let self, let result = self.hands.process(buffer) else { return }
            DispatchQueue.main.async { self.handle(result) }
        }
        camera.onDepth = { [weak self] depth in
            guard let self, let mask = self.occlusion.process(depth) else { return }
            let mapSize = CGSize(width: CVPixelBufferGetWidth(depth.depthDataMap),
                                 height: CVPixelBufferGetHeight(depth.depthDataMap))
            DispatchQueue.main.async { self.applyOcclusion(mask, mapSize: mapSize) }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        if motion.isDeviceMotionAvailable {
            motion.deviceMotionUpdateInterval = 1.0 / 30.0
            motion.startDeviceMotionUpdates()
        }
        startDisplayLink()
        requestCamera()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
        motion.stopDeviceMotionUpdates()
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
        world.setFieldOfView(camera.horizontalFieldOfView)

        let layer = AVCaptureVideoPreviewLayer(session: camera.session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.insertSublayer(layer, at: 0)
        previewLayer = layer
        followDeviceRotation(previewLayer: layer)
        cameraReady = true
        showMessage(world.isPlaced ? nil : placeHint)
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
        updateCameraPitch(dt: dt)
        world.creature.update(dt: dt)
        // Margine: Lumì è spesso circa 15 cm, il pavimento sotto di lui non deve coprirlo
        occlusion.setCreatureDepth(world.creatureDepth - (0.07 * world.creatureScale + 0.02))

        // Due volte al secondo rimisuro il pavimento sotto Lumì
        if world.isPlaced, now - lastFloorRefine > 0.5 {
            lastFloorRefine = now
            let feet = sceneView.projectPoint(SCNVector3(world.creature.root.simdWorldPosition))
            if let floorY = measuredFloorHeight(around: CGPoint(x: CGFloat(feet.x), y: CGFloat(feet.y) + 8), spread: 0.6) {
                world.refineFloor(measuredHeight: floorY)
            }
        }
    }

    // MARK: - Pavimento misurato col sensore TrueDepth

    /// Punto 3D reale (nel mondo) visto in un punto dello schermo, se il sensore lo misura.
    private func measuredPoint(atScreen p: CGPoint) -> SIMD3<Float>? {
        guard sceneView.bounds.contains(p),
              let depth = occlusion.depth(atScreen: p, viewSize: sceneView.bounds.size) else { return nil }
        let r = ray(through: p)
        let along = simd_dot(r.direction, world.cameraNode.simdWorldFront)
        guard along > 0.2 else { return nil }
        return r.origin + r.direction * (depth / along)
    }

    /// Altezza del pavimento attorno a un punto dello schermo: misura una griglia di punti
    /// e prende un valore basso ma robusto (il pavimento è la superficie più in basso).
    private func measuredFloorHeight(around point: CGPoint, spread: CGFloat = 1) -> Float? {
        let w = sceneView.bounds.width * 0.03 * spread
        let h = sceneView.bounds.height * 0.04 * spread
        var heights: [Float] = []
        for gx in -4...4 {
            for gy in -2...2 {
                let p = CGPoint(x: point.x + CGFloat(gx) * w, y: point.y + CGFloat(gy) * h)
                if let hit = measuredPoint(atScreen: p) { heights.append(hit.y) }
            }
        }
        guard heights.count >= 8 else { return nil }
        heights.sort()
        return heights[heights.count * 35 / 100]
    }

    /// C'è davvero pavimento in questo punto? Se il sensore vede qualcosa molto più lontano
    /// (il bordo del tavolo, un buco) Lumì non ci va.
    private func isFloor(at floorPoint: SIMD3<Float>) -> Bool {
        let worldPoint = world.worldPoint(fromFloor: floorPoint)
        let projected = sceneView.projectPoint(SCNVector3(worldPoint))
        let screen = CGPoint(x: CGFloat(projected.x), y: CGFloat(projected.y))
        guard sceneView.bounds.insetBy(dx: 20, dy: 20).contains(screen) else { return false }
        guard let measured = occlusion.depth(atScreen: screen, viewSize: sceneView.bounds.size) else { return true }
        let expected = world.depthOf(floorPoint: floorPoint)
        return measured < expected * 1.25 + 0.04
    }

    // MARK: - Profondità: le cose più vicine coprono Lumì

    private func applyOcclusion(_ mask: CGImage, mapSize: CGSize) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if sceneView.layer.mask == nil { sceneView.layer.mask = occlusionMask }
        let bounds = sceneView.bounds.size
        let scale = max(bounds.width / mapSize.width, bounds.height / mapSize.height)
        let drawn = CGSize(width: mapSize.width * scale, height: mapSize.height * scale)
        occlusionMask.frame = CGRect(x: (bounds.width - drawn.width) / 2, y: (bounds.height - drawn.height) / 2,
                                     width: drawn.width, height: drawn.height)
        occlusionMask.contents = mask
        CATransaction.commit()
    }

    /// La fotocamera frontale guarda verso chi gioca (asse z dello schermo).
    /// La sua inclinazione sull'orizzonte si ricava dalla gravità.
    private func updateCameraPitch(dt: Float) {
        guard let g = motion.deviceMotion?.gravity else { return }
        let length = sqrt(g.x * g.x + g.y * g.y + g.z * g.z)
        guard length > 0.1 else { return }
        let pitch = Float(-asin(max(-1, min(1, g.z / length))))
        cameraPitch += (pitch - cameraPitch) * min(1, dt * 5)
        world.setCameraPitch(cameraPitch)
    }

    // MARK: - Tocchi

    /// Raggio che parte dalla fotocamera e passa per un punto dello schermo.
    private func ray(through p: CGPoint) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
        let near = SIMD3<Float>(sceneView.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 0)))
        let far = SIMD3<Float>(sceneView.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 1)))
        return (near, simd_normalize(far - near))
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        let r = ray(through: gesture.location(in: sceneView))
        guard world.isPlaced else {
            placeCreature(at: gesture.location(in: sceneView), direction: r.direction)
            return
        }
        guard let hit = world.floorPoint(origin: r.origin, direction: r.direction) else { return }
        world.creature.hop()
        world.creature.walk(to: hit)
    }

    @objc private func handleHold(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        let p = gesture.location(in: sceneView)
        placeCreature(at: p, direction: ray(through: p).direction)
    }

    private func placeCreature(at point: CGPoint, direction: SIMD3<Float>) {
        let floorY = measuredFloorHeight(around: point)
        if let distance = world.place(alongRay: direction, measuredFloorHeight: floorY) {
            let source = floorY != nil ? "pavimento misurato" : "pavimento stimato"
            let text = String(format: "Lumì è a %.0f cm · %@", distance * 100, source)
            showMessage(text)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                if self?.messageLabel.text == text { self?.showMessage(nil) }
            }
        } else {
            showMessage("Tocca un punto del pavimento,\nnella parte bassa dell'immagine")
        }
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        guard world.isPlaced else { return }
        switch gesture.state {
        case .began:
            pinchStartScale = world.creatureScale
        case .changed:
            world.setCreatureScale(pinchStartScale * Float(gesture.scale))
        default:
            break
        }
    }

    // MARK: - Mani

    private func handle(_ result: HandSample?) {
        let creature = world.creature
        guard let sample = result else {
            fingerDot.isHidden = true
            creature.lookTarget = nil
            // La mano sparisce subito dopo essere scesa veloce: spesso è proprio il battito a terra
            if world.isPlaced, let palm = lastPalm, recentDownTravel(now: CACurrentMediaTime(), to: palm) {
                handlePat(at: palm, now: CACurrentMediaTime())
            }
            lastFinger = nil
            lastPalm = nil
            palmHistory.removeAll()
            return
        }

        let finger = viewPoint(sample.indexTip, bufferSize: sample.bufferSize)

        guard world.isPlaced else { return }

        // Dove si trova Lumì sullo schermo
        let size = world.creatureScale
        let center = creature.root.simdWorldPosition + SIMD3<Float>(0, 0.09 * size, 0)
        let projected = sceneView.projectPoint(SCNVector3(center))
        let creatureOnScreen = CGPoint(x: CGFloat(projected.x), y: CGFloat(projected.y))

        // Lumì segue il dito con lo sguardo
        let fingerWorld = sceneView.unprojectPoint(SCNVector3(Float(finger.x), Float(finger.y), projected.z))
        creature.lookTarget = SIMD3<Float>(fingerWorld)
        creature.noticeHand()

        // Grandezza di Lumì sullo schermo, per capire se la mano lo "tocca"
        let side = sceneView.projectPoint(SCNVector3(center + SIMD3<Float>(0.1 * size, 0, 0)))
        let reach = max(50, hypot(CGFloat(side.x) - creatureOnScreen.x, CGFloat(side.y) - creatureOnScreen.y))

        let now = CACurrentMediaTime()
        let palm = viewPoint(sample.palm, bufferSize: sample.bufferSize)
        let elapsed = CGFloat(max(0.001, now - lastFingerTime))
        var speed: CGFloat = 0
        var palmDownSpeed: CGFloat = 0
        if let last = lastFinger {
            speed = hypot(finger.x - last.x, finger.y - last.y) / elapsed
        }
        if let last = lastPalm {
            palmDownSpeed = (palm.y - last.y) / elapsed   // positivo = la mano scende
        }
        lastFinger = finger
        lastPalm = palm
        lastFingerTime = now

        // Battere la mano a terra: la mano è scesa di un bel tratto in poco tempo e ora rallenta
        palmHistory.append((time: now, point: palm))
        palmHistory.removeAll { now - $0.time > 0.5 }
        let farFromLumi = hypot(palm.x - creatureOnScreen.x, palm.y - creatureOnScreen.y) > reach * 1.3
        if farFromLumi, palmDownSpeed < 150, recentDownTravel(now: now, to: palm) {
            handlePat(at: palm, now: now)
        }

        // La mano "tocca" Lumì se la punta del dito o il palmo sono sopra di lui
        let distance = min(hypot(finger.x - creatureOnScreen.x, finger.y - creatureOnScreen.y),
                           hypot(palm.x - creatureOnScreen.x, palm.y - creatureOnScreen.y))
        if distance < reach * 1.2 {
            if speed > 260 {
                creature.receiveTickle(0.25)      // movimento veloce: solletico
            } else if speed > 12 || sample.isOpen {
                creature.receivePet(0.18)         // movimento lento: carezza
            }
        }
    }

    /// Negli ultimi 0,35 secondi il palmo è sceso di almeno il 6% dell'altezza dello schermo?
    private func recentDownTravel(now: CFTimeInterval, to palm: CGPoint) -> Bool {
        guard let start = palmHistory.first(where: { now - $0.time <= 0.35 }) else { return false }
        return palm.y - start.point.y > sceneView.bounds.height * 0.06
    }

    /// La mano ha battuto sul pavimento: Lumì corre lì, come in EyePet.
    private func handlePat(at point: CGPoint, now: CFTimeInterval) {
        guard now - lastPatTime > 0.7 else { return }

        let r = ray(through: point)
        guard let hit = world.floorPoint(origin: r.origin, direction: r.direction) else { return }

        // Se la profondità è disponibile, la mano non deve essere a mezz'aria lontano dal pavimento
        if let measured = occlusion.depth(atScreen: point, viewSize: sceneView.bounds.size) {
            let expected = world.depthOf(floorPoint: hit)
            guard abs(measured - expected) < max(0.12, expected * 0.6) else { return }
        }

        lastPatTime = now
        palmHistory.removeAll()
        world.showPat(at: hit)
        world.creature.hop()
        world.creature.walk(to: hit)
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
