import SceneKit
import UIKit
import simd

/// Lumì "segnaposto": costruito con forme semplici finché non arriva il modello 3D vero.
/// Il comportamento (guardare, camminare, solletico, carezze, sonno) resterà lo stesso.
final class Creature {
    enum State { case idle, walking, tickled, sleeping }

    let root = SCNNode()
    private let body = SCNNode()
    private let head = SCNNode()
    private let tail = SCNNode()
    private var eyes: [SCNNode] = []
    private var antennae: [SCNNode] = []

    private let spotMaterial = SCNMaterial()
    private let tipMaterial = SCNMaterial()

    private(set) var state: State = .idle

    /// Punto da guardare (es. il dito). Se nil guarda `defaultLook` (la fotocamera, cioè il bambino).
    var lookTarget: SIMD3<Float>?
    var defaultLook = SIMD3<Float>(0, 0.3, 1)

    /// Controllo esterno: il punto di arrivo è davvero pavimento? (usa il sensore di profondità)
    var isWalkable: ((SIMD3<Float>) -> Bool)?

    /// Limiti del "pavimento" su cui può muoversi.
    var bounds = (minX: Float(-0.22), maxX: Float(0.22), minZ: Float(-0.25), maxZ: Float(0.15))

    private var walkTarget: SIMD3<Float>?
    private var tickle: Float = 0
    private var petting: Float = 0
    private var glow: Float = 0.35
    private var time: Float = 0
    private var yaw: Float = 0
    private var headYaw: Float = 0
    private var headPitch: Float = 0
    private var nextBlink: Float = 2
    private var blinkTime: Float = -1
    private var nextWander: Float = 7
    private var idleTime: Float = 0
    private var jumpTime: Float = -1

    private static let teal = UIColor(red: 0.33, green: 0.76, blue: 0.72, alpha: 1)
    private static let cream = UIColor(red: 0.96, green: 0.97, blue: 0.95, alpha: 1)
    private static let darkTeal = UIColor(red: 0.05, green: 0.22, blue: 0.24, alpha: 1)

    init() {
        build()
    }

    // MARK: - Costruzione

    private func velvet(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.roughness.contents = 0.95
        m.metalness.contents = 0.0
        return m
    }

    @discardableResult
    private func sphere(_ radius: CGFloat, _ material: SCNMaterial, at p: SIMD3<Float>,
                        scale: SIMD3<Float> = SIMD3(1, 1, 1), in parent: SCNNode) -> SCNNode {
        let g = SCNSphere(radius: radius)
        g.segmentCount = 32
        g.materials = [material]
        let n = SCNNode(geometry: g)
        n.simdPosition = p
        n.simdScale = scale
        n.castsShadow = true
        parent.addChildNode(n)
        return n
    }

    private func build() {
        let fur = velvet(Self.teal)
        let white = velvet(Self.cream)
        let dark = velvet(Self.darkTeal)
        dark.roughness.contents = 0.3

        let shine = SCNMaterial()
        shine.lightingModel = .constant
        shine.diffuse.contents = UIColor.white

        for m in [spotMaterial, tipMaterial] {
            m.lightingModel = .physicallyBased
            m.diffuse.contents = UIColor(red: 0.5, green: 0.95, blue: 0.9, alpha: 1)
            m.roughness.contents = 0.6
        }

        root.addChildNode(body)

        // Corpo e pancia
        sphere(0.07, fur, at: SIMD3(0, 0.07, -0.01), scale: SIMD3(1, 0.85, 1.15), in: body)
        sphere(0.055, white, at: SIMD3(0, 0.068, 0.035), scale: SIMD3(0.9, 0.9, 0.6), in: body)

        // Zampe
        for x: Float in [-0.04, 0.04] {
            for z: Float in [-0.05, 0.035] {
                let leg = SCNCapsule(capRadius: 0.015, height: 0.045)
                leg.materials = [fur]
                let n = SCNNode(geometry: leg)
                n.simdPosition = SIMD3(x, 0.022, z)
                n.castsShadow = true
                body.addChildNode(n)
            }
        }

        // Coda piatta a paletta
        let tailShape = SCNBox(width: 0.045, height: 0.012, length: 0.1, chamferRadius: 0.006)
        tailShape.materials = [fur]
        let tailMesh = SCNNode(geometry: tailShape)
        tailMesh.simdPosition = SIMD3(0, 0, -0.05)
        tailMesh.castsShadow = true
        tail.addChildNode(tailMesh)
        tail.simdPosition = SIMD3(0, 0.03, -0.09)
        body.addChildNode(tail)

        // Puntini luminosi sulla schiena
        let center = SIMD3<Float>(0, 0.07, -0.01)
        let radii = SIMD3<Float>(0.07, 0.0595, 0.0805)
        let spots: [(Float, Float)] = [(-0.022, 0.02), (0.022, 0.0), (-0.024, -0.025),
                                       (0.024, -0.045), (-0.018, -0.065), (0.016, -0.08)]
        for (x, z) in spots {
            let nx = x / radii.x, nz = (z - center.z) / radii.z
            let k = max(0, 1 - nx * nx - nz * nz)
            let y = center.y + radii.y * sqrt(k)
            sphere(0.0075, spotMaterial, at: SIMD3(x, y, z), in: body)
        }

        // Testa
        head.simdPosition = SIMD3(0, 0.135, 0.05)
        body.addChildNode(head)
        sphere(0.058, fur, at: .zero, in: head)
        sphere(0.03, white, at: SIMD3(0, -0.02, 0.04), scale: SIMD3(1.25, 0.8, 0.8), in: head)
        sphere(0.007, dark, at: SIMD3(0, -0.01, 0.062), in: head)

        // Orecchie basse e tonde
        for x: Float in [-0.05, 0.05] {
            sphere(0.016, fur, at: SIMD3(x, 0.035, -0.015), scale: SIMD3(1, 1, 0.6), in: head)
        }

        // Occhi grandi
        for x: Float in [-0.024, 0.024] {
            let eye = SCNNode()
            eye.simdPosition = SIMD3(x, 0.01, 0.045)
            head.addChildNode(eye)
            sphere(0.017, white, at: .zero, in: eye)
            let pupil = sphere(0.0125, dark, at: SIMD3(0, 0, 0.008), in: eye)
            sphere(0.004, shine, at: SIMD3(0.004, 0.005, 0.011), in: pupil)
            eyes.append(eye)
        }

        // Antennine con la punta luminosa
        for side: Float in [-1, 1] {
            let pivot = SCNNode()
            pivot.simdPosition = SIMD3(0.02 * side, 0.053, -0.005)
            let stalk = SCNCylinder(radius: 0.0022, height: 0.05)
            stalk.materials = [fur]
            let stalkNode = SCNNode(geometry: stalk)
            stalkNode.simdPosition = SIMD3(0, 0.025, 0)
            pivot.addChildNode(stalkNode)
            sphere(0.0075, tipMaterial, at: SIMD3(0, 0.052, 0), in: pivot)
            head.addChildNode(pivot)
            antennae.append(pivot)
        }
    }

    // MARK: - Interazioni

    func receiveTickle(_ amount: Float) {
        wakeIfNeeded()
        tickle = min(1.5, tickle + amount)
        if tickle > 0.3 {
            state = .tickled
            walkTarget = nil
        }
        idleTime = 0
    }

    func receivePet(_ amount: Float) {
        wakeIfNeeded()
        petting = min(1.2, petting + amount)
        idleTime = 0
    }

    func noticeHand() {
        idleTime = 0
    }

    func walk(to target: SIMD3<Float>) {
        if state == .sleeping {
            wakeIfNeeded()
            return
        }
        let clamped = SIMD3<Float>(min(max(target.x, bounds.minX), bounds.maxX), 0,
                                   min(max(target.z, bounds.minZ), bounds.maxZ))
        if let isWalkable, !isWalkable(clamped) { return }
        walkTarget = clamped
        if state != .tickled { state = .walking }
        idleTime = 0
    }

    func hop() {
        if jumpTime < 0 { jumpTime = 0 }
    }

    private func wakeIfNeeded() {
        if state == .sleeping {
            state = .idle
            hop()
        }
    }

    // MARK: - Aggiornamento a ogni fotogramma

    func update(dt: Float) {
        time += dt
        idleTime += dt

        if state == .idle && idleTime > 60 {
            state = .sleeping
        }

        tickle = max(0, tickle - dt * 0.8)
        petting = max(0, petting - dt * 0.6)
        if state == .tickled && tickle < 0.05 {
            state = walkTarget == nil ? .idle : .walking
        }

        // Ogni tanto va a fare un giro da solo
        if state == .idle {
            nextWander -= dt
            if nextWander <= 0 {
                nextWander = Float.random(in: 6...12)
                walk(to: SIMD3(Float.random(in: bounds.minX...bounds.maxX), 0,
                               Float.random(in: bounds.minZ...bounds.maxZ)))
            }
        }

        var bob: Float = 0
        let position = root.simdPosition

        if state == .walking, let target = walkTarget {
            var d = target - position
            d.y = 0
            let dist = simd_length(d)
            if dist < 0.01 {
                walkTarget = nil
                state = .idle
            } else {
                let step = min(dist, 0.14 * dt)
                root.simdPosition = position + d / dist * step
                yaw = approachAngle(yaw, atan2(d.x, d.z), rate: dt * 6)
                bob = abs(sin(time * 14)) * 0.012
            }
        } else {
            // Da fermo si gira piano verso ciò che guarda
            let look = lookTarget ?? defaultLook
            let desired = atan2(look.x - position.x, look.z - position.z)
            if abs(angleDiff(desired, yaw)) > 0.6 {
                yaw = approachAngle(yaw, desired, rate: dt * 2)
            }
        }
        root.simdEulerAngles = SIMD3(0, yaw, 0)

        if jumpTime >= 0 {
            jumpTime += dt
            let k = jumpTime / 0.45
            if k >= 1 { jumpTime = -1 } else { bob += sin(k * .pi) * 0.06 }
        }

        let breathe = state == .sleeping ? sin(time * 1.6) * 0.03 : sin(time * 3) * 0.012
        let wobble = state == .tickled ? sin(time * 32) * 0.14 * min(1, tickle) : 0
        body.simdPosition = SIMD3(0, bob, 0)
        body.simdScale = SIMD3(1 - breathe * 0.5, 1 + breathe, 1 - breathe * 0.5)
        body.simdEulerAngles = SIMD3(0, 0, wobble)

        updateHead(dt: dt)
        updateEyes(dt: dt)

        for (i, antenna) in antennae.enumerated() {
            let side: Float = i == 0 ? -1 : 1
            let wiggle: Float = state == .tickled
                ? sin(time * 25 + Float(i) * 1.7) * 0.45
                : sin(time * 2 + Float(i)) * 0.08
            let droop: Float = state == .sleeping ? 0.7 : 0
            antenna.simdEulerAngles = SIMD3(0.15, 0, -side * (0.3 + droop) + wiggle)
        }

        let wagSpeed: Float = state == .tickled ? 18 : (petting > 0.2 ? 10 : 3)
        tail.simdEulerAngles = SIMD3(-0.25, sin(time * wagSpeed) * 0.3, 0)

        let targetGlow: Float = state == .sleeping ? 0.08 : 0.3 + 0.7 * min(1, max(tickle, petting))
        glow += (targetGlow - glow) * min(1, dt * 4)
        let pulse = 0.85 + 0.15 * sin(time * 4)
        let g = CGFloat(glow * pulse)
        let emission = UIColor(red: 0.25 * g, green: 1.0 * g, blue: 0.92 * g, alpha: 1)
        spotMaterial.emission.contents = emission
        tipMaterial.emission.contents = emission
    }

    private func updateHead(dt: Float) {
        var targetYaw: Float = 0
        var targetPitch: Float = 0

        if state == .sleeping {
            targetPitch = 0.35
        } else {
            let look = lookTarget ?? defaultLook
            let local = body.simdConvertPosition(look, from: nil) - head.simdPosition
            targetYaw = max(-0.7, min(0.7, atan2(local.x, local.z)))
            targetPitch = max(-0.5, min(0.4, -atan2(local.y, simd_length(SIMD2(local.x, local.z)))))
        }
        if state == .tickled { targetPitch -= 0.25 }

        let k = min(1, dt * 6)
        headYaw += (targetYaw - headYaw) * k
        headPitch += (targetPitch - headPitch) * k
        head.simdEulerAngles = SIMD3(headPitch, headYaw, 0)
    }

    private func updateEyes(dt: Float) {
        var open: Float = 1

        switch state {
        case .sleeping:
            open = 0.08
        case .tickled:
            open = 0.25
        default:
            if petting > 0.3 { open = 0.35 }
            nextBlink -= dt
            if nextBlink <= 0 {
                blinkTime = 0
                nextBlink = Float.random(in: 2.5...5)
            }
            if blinkTime >= 0 {
                blinkTime += dt
                let k = blinkTime / 0.16
                if k >= 1 { blinkTime = -1 } else { open = min(open, abs(1 - 2 * k)) }
            }
        }

        for eye in eyes {
            var s = eye.simdScale
            s.y += (max(0.06, open) - s.y) * min(1, dt * 18)
            eye.simdScale = SIMD3(1, s.y, 1)
        }
    }

    // MARK: - Angoli

    private func angleDiff(_ a: Float, _ b: Float) -> Float {
        var d = a - b
        while d > .pi { d -= 2 * .pi }
        while d < -.pi { d += 2 * .pi }
        return d
    }

    private func approachAngle(_ current: Float, _ target: Float, rate: Float) -> Float {
        current + angleDiff(target, current) * min(1, rate)
    }
}
