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

    /// Distanza a cui compare Lumì lungo il punto toccato, in metri.
    private let placementDistance: Float = 1.0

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
        creature.root.isHidden = true
        creature.defaultLook = .zero   // la telecamera, cioè chi gioca
    }

    func setFieldOfView(_ degrees: Float) {
        cameraNode.camera?.fieldOfView = CGFloat(degrees)
    }

    /// Inclinazione della fotocamera rispetto all'orizzonte (radianti, positivo = guarda in su).
    func setCameraPitch(_ pitch: Float) {
        cameraNode.simdEulerAngles = SIMD3(pitch, 0, 0)
    }

    var floorHeight: Float { floorNode.simdPosition.y }

    /// Fissa il pavimento passando per il punto toccato e ci mette Lumì.
    /// `direction` è la direzione (nel mondo) del raggio che parte dalla fotocamera.
    /// Restituisce false se il punto è sopra l'orizzonte (non può essere pavimento).
    @discardableResult
    func place(alongRay direction: SIMD3<Float>) -> Bool {
        let dir = simd_normalize(direction)
        guard dir.y < -0.05 else { return false }

        let p = dir * placementDistance
        floorNode.simdPosition = SIMD3(0, p.y, 0)
        creature.root.simdPosition = SIMD3(p.x, 0, p.z)
        creature.bounds = (minX: p.x - 0.45, maxX: p.x + 0.45, minZ: p.z - 0.35, maxZ: p.z + 0.25)
        creature.root.isHidden = false
        creature.hop()

        keyNode.simdPosition = SIMD3(p.x + 0.3, p.y + 1.2, p.z + 0.6)
        keyNode.simdLook(at: p)

        isPlaced = true
        return true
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
