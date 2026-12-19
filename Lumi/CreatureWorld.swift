import SceneKit
import UIKit

/// La scena 3D trasparente sopra l'immagine della fotocamera.
/// La telecamera virtuale sta dove sta l'iPhone, con la stessa inclinazione (dal giroscopio)
/// e lo stesso angolo di ripresa. Il pavimento si fissa toccando lo schermo.
final class CreatureWorld {
    let scene = SCNScene()
    let cameraNode = SCNNode()
    /// Contenitore all'altezza del pavimento: Lumì cammina su y = 0 al suo interno.
    let floorNode = SCNNode()
    let creature = Creature()
    private let keyNode = SCNNode()

    private(set) var isPlaced = false

    /// Distanza a cui compare Lumì lungo il punto toccato, in metri (se la profondità non è disponibile).
    private let placementDistance: Float = 0.3
    /// Distanze accettate per la profondità misurata: si gioca vicino alla fotocamera.
    private let placementRange: ClosedRange<Float> = 0.15...0.6

    /// Grandezza di Lumì (1 = circa 16 cm di lunghezza). Si regola col pizzico.
    private(set) var creatureScale: Float = 1

    init() {
        scene.background.contents = UIColor.clear

        let camera = SCNCamera()
        camera.projectionDirection = .horizontal
        camera.fieldOfView = 65
        camera.zNear = 0.01
        camera.zFar = 20
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)

        scene.rootNode.addChildNode(floorNode)

        // Pavimento invisibile che mostra solo l'ombra
        let floor = SCNPlane(width: 6, height: 6)
        let floorMaterial = SCNMaterial()
        floorMaterial.lightingModel = .shadowOnly
        floor.materials = [floorMaterial]
        let floorMesh = SCNNode(geometry: floor)
        floorMesh.simdEulerAngles = SIMD3(-.pi / 2, 0, 0)
        floorNode.addChildNode(floorMesh)

        // Luci
        let key = SCNLight()
        key.type = .directional
        key.intensity = 900
        key.castsShadow = true
        key.shadowMode = .deferred
        key.shadowColor = UIColor(white: 0, alpha: 0.35)
        key.shadowRadius = 6
        key.shadowSampleCount = 8
        key.orthographicScale = 1.0
        keyNode.light = key
        scene.rootNode.addChildNode(keyNode)

        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 450
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        floorNode.addChildNode(creature.root)
        creature.root.addChildNode(Self.makeBlobShadow())
        creature.root.isHidden = true
        creature.defaultLook = .zero   // la telecamera, cioè chi gioca
    }

    /// Ombra morbida sotto Lumì: un disco sfumato appoggiato sul pavimento che lo segue sempre.
    private static func makeBlobShadow() -> SCNNode {
        let size = CGSize(width: 128, height: 128)
        let image = UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [UIColor(white: 0, alpha: 0.55).cgColor, UIColor(white: 0, alpha: 0).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                ctx.cgContext.drawRadialGradient(gradient, startCenter: c, startRadius: 0,
                                                 endCenter: c, endRadius: size.width / 2, options: [])
            }
        }
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = image
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        material.blendMode = .alpha

        let plane = SCNPlane(width: 0.2, height: 0.24)
        plane.materials = [material]
        let node = SCNNode(geometry: plane)
        node.simdEulerAngles = SIMD3(-.pi / 2, 0, 0)
        node.simdPosition = SIMD3(0, 0.002, -0.01)
        node.castsShadow = false
        node.renderingOrder = -1
        return node
    }

    func setFieldOfView(_ degrees: Float) {
        cameraNode.camera?.fieldOfView = CGFloat(degrees)
    }

    /// Inclinazione della fotocamera rispetto all'orizzonte (radianti, positivo = guarda in su).
    func setCameraPitch(_ pitch: Float) {
        cameraNode.simdEulerAngles = SIMD3(pitch, 0, 0)
    }

    var floorHeight: Float { floorNode.simdPosition.y }

    /// Distanza di Lumì dalla fotocamera lungo l'asse di ripresa (per capire cosa lo copre).
    var creatureDepth: Float {
        guard isPlaced else { return .infinity }
        let center = creature.root.simdWorldPosition + SIMD3<Float>(0, 0.08 * creatureScale, 0)
        return -cameraNode.simdConvertPosition(center, from: nil).z
    }

    func setCreatureScale(_ scale: Float) {
        creatureScale = min(1.2, max(0.12, scale))
        creature.root.simdScale = SIMD3(repeating: creatureScale)
    }

    /// Fissa il pavimento passando per il punto toccato e ci mette Lumì.
    /// `direction` è la direzione (nel mondo) del raggio che parte dalla fotocamera.
    /// `measuredFloorHeight` è l'altezza del pavimento misurata dal sensore TrueDepth, se disponibile.
    /// Restituisce la distanza a cui è stato messo Lumì, oppure nil se il punto è sopra
    /// l'orizzonte (non può essere pavimento).
    @discardableResult
    func place(alongRay direction: SIMD3<Float>, measuredFloorHeight: Float? = nil) -> Float? {
        let dir = simd_normalize(direction)
        guard dir.y < -0.05 else { return nil }

        var distance = placementDistance
        if let floorY = measuredFloorHeight, floorY < -0.02 {
            // Il pavimento misurato dal sensore: Lumì va dove il raggio lo tocca
            let t = floorY / dir.y
            if placementRange.contains(t) { distance = t }
        }
        let p = dir * distance
        floorNode.simdPosition = SIMD3(0, p.y, 0)
        creature.root.simdPosition = SIMD3(p.x, 0, p.z)
        // Più è vicino, più è piccolo: così a schermo ha sempre una grandezza simile
        setCreatureScale(distance)
        // Può muoversi su quasi tutto il pavimento inquadrato
        let half = max(0.15, distance * 1.1)
        creature.bounds = (minX: p.x - half, maxX: p.x + half,
                           minZ: p.z - distance * 1.2, maxZ: p.z + distance * 0.5)
        creature.root.isHidden = false
        creature.hop()

        keyNode.simdPosition = SIMD3(p.x + 0.3, p.y + 1.2, p.z + 0.6)
        keyNode.simdLook(at: p)

        isPlaced = true
        return distance
    }

    /// Corregge piano piano l'altezza del pavimento con quella misurata sotto Lumì,
    /// così resta appoggiato anche se il telefono si sposta un poco.
    func refineFloor(measuredHeight: Float) {
        guard isPlaced else { return }
        let current = floorNode.simdPosition.y
        guard abs(measuredHeight - current) < 0.08 else { return }   // valori strani: ignoro
        floorNode.simdPosition.y = current + (measuredHeight - current) * 0.25
    }

    /// Punto del pavimento (coordinate del pavimento) → coordinate del mondo.
    func worldPoint(fromFloor p: SIMD3<Float>) -> SIMD3<Float> {
        floorNode.simdConvertPosition(p, to: nil)
    }

    /// Piccola onda sul pavimento nel punto in cui si batte la mano.
    func showPat(at floorPoint: SIMD3<Float>) {
        let ring = SCNTorus(ringRadius: 0.035, pipeRadius: 0.004)
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = UIColor(red: 0.6, green: 1, blue: 0.95, alpha: 1)
        ring.materials = [material]
        let node = SCNNode(geometry: ring)
        node.simdPosition = SIMD3(floorPoint.x, 0.004, floorPoint.z)
        node.simdScale = SIMD3(repeating: creatureScale)
        floorNode.addChildNode(node)
        node.runAction(.sequence([
            .group([.scale(to: CGFloat(3.5 * creatureScale), duration: 0.6), .fadeOut(duration: 0.6)]),
            .removeFromParentNode()
        ]))
    }

    /// Distanza dalla fotocamera (lungo l'asse di ripresa) di un punto del pavimento.
    func depthOf(floorPoint: SIMD3<Float>) -> Float {
        let world = floorNode.simdConvertPosition(floorPoint, to: nil)
        return -cameraNode.simdConvertPosition(world, from: nil).z
    }

    /// Punto del pavimento (nelle coordinate del pavimento) colpito dal raggio, se c'è.
    func floorPoint(origin: SIMD3<Float>, direction: SIMD3<Float>) -> SIMD3<Float>? {
        let y = floorHeight
        guard abs(direction.y) > 0.0001 else { return nil }
        let t = (y - origin.y) / direction.y
        guard t > 0 else { return nil }
        let hit = origin + direction * t
        return SIMD3(hit.x, 0, hit.z)
    }
}
