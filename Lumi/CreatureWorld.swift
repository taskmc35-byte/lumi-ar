import SceneKit
import UIKit

/// La scena 3D trasparente sopra l'immagine della fotocamera:
/// una telecamera virtuale simile a quella dell'iPhone appoggiato,
/// un pavimento invisibile che riceve solo l'ombra, e Lumì.
final class CreatureWorld {
    let scene = SCNScene()
    let cameraNode = SCNNode()
    let creature = Creature()

    init() {
        scene.background.contents = UIColor.clear

        let camera = SCNCamera()
        camera.fieldOfView = 48
        camera.projectionDirection = .vertical
        camera.zNear = 0.01
        camera.zFar = 10
        cameraNode.camera = camera
        cameraNode.simdPosition = SIMD3(0, 0.28, 0.85)
        cameraNode.simdLook(at: SIMD3(0, 0.06, 0))
        scene.rootNode.addChildNode(cameraNode)

        // Pavimento che mostra solo l'ombra
        let floor = SCNPlane(width: 4, height: 4)
        let floorMaterial = SCNMaterial()
        floorMaterial.lightingModel = .shadowOnly
        floor.materials = [floorMaterial]
        let floorNode = SCNNode(geometry: floor)
        floorNode.simdEulerAngles = SIMD3(-.pi / 2, 0, 0)
        scene.rootNode.addChildNode(floorNode)

        // Luci
        let key = SCNLight()
        key.type = .directional
        key.intensity = 900
        key.castsShadow = true
        key.shadowMode = .deferred
        key.shadowColor = UIColor(white: 0, alpha: 0.35)
        key.shadowRadius = 6
        key.shadowSampleCount = 8
        key.orthographicScale = 0.6
        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.simdPosition = SIMD3(0.3, 1.2, 0.6)
        keyNode.simdLook(at: .zero)
        scene.rootNode.addChildNode(keyNode)

        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 450
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        scene.rootNode.addChildNode(creature.root)
        creature.defaultLook = cameraNode.simdPosition
        // In orizzontale c'è più spazio ai lati
        creature.bounds = (minX: -0.38, maxX: 0.38, minZ: -0.25, maxZ: 0.15)
    }
}
