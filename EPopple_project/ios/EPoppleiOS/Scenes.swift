import SpriteKit

/// Draws one character frame by stacking its parts.
/// Part (x, y) = top-left corner, y pointing down. SpriteKit's y points up, so position = (x, -y).
final class FrameScene: SKScene {
    private let container = SKNode()
    private var data: FrameSetJSON?
    private(set) var setName = ""
    private(set) var current = 0
    private(set) var partCount = 0
    var onFrame: ((Int) -> Void)?
    /// Draws the attack hit point: the engine anchors it at the LAST part of the frame (see docs/HITBOX.md).
    var showHitPoint = false { didSet { show(frame: current) } }

    var frameCount: Int { data?.frames.count ?? 0 }
    var currentExtra: [Int] {
        guard let d = data, current >= 0, current < d.frames.count else { return [] }
        return d.frames[current].e ?? []
    }

    override init(size: CGSize) {
        super.init(size: size)
        scaleMode = .aspectFit
        backgroundColor = SKColor(white: 0.12, alpha: 1)
        container.position = CGPoint(x: size.width / 2, y: size.height / 2 + 60)
        addChild(container)
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) not used") }

    func load(set: String) {
        stop()
        setName = set
        data = Library.frameSet(set)
        show(frame: 0)
    }

    func show(frame: Int) {
        container.removeAllChildren()
        guard let d = data, !d.frames.isEmpty else { partCount = 0; return }
        current = max(0, min(frame, d.frames.count - 1))
        let p = d.frames[current].p
        let n = p.count / 3
        for i in 0..<n {
            guard let (tex, size) = Library.partTexture(set: setName, index: p[i * 3]) else { continue }
            let node = SKSpriteNode(texture: tex)
            node.anchorPoint = CGPoint(x: 0, y: 1)
            node.size = size
            node.position = CGPoint(x: p[i * 3 + 1], y: -p[i * 3 + 2])
            node.zPosition = CGFloat(i)
            container.addChild(node)
        }
        partCount = n
        if showHitPoint, n > 0 {
            let marker = SKShapeNode(circleOfRadius: 3)
            let active = Library.attackActive(setName).contains(current)
            marker.strokeColor = active ? .white : .red
            marker.fillColor = active ? .red : .yellow
            marker.position = CGPoint(x: p[(n - 1) * 3 + 1], y: -p[(n - 1) * 3 + 2])
            marker.zPosition = 1000
            container.addChild(marker)
        }
    }

    func play(_ r: AnimRange) {
        stop()
        guard frameCount > 0 else { return }
        let s = max(0, r.start)
        let e = min(frameCount - 1, r.end)
        guard e >= s else { return }
        var f = s
        show(frame: f)
        onFrame?(f)
        let step = SKAction.sequence([
            SKAction.wait(forDuration: 1.0 / max(0.1, r.fps)),
            SKAction.run { [weak self] in
                guard let self = self else { return }
                f += 1
                if f > e {
                    if r.loop { f = s } else { self.removeAction(forKey: "play"); return }
                }
                self.show(frame: f)
                self.onFrame?(f)
            }
        ])
        run(SKAction.repeatForever(step), withKey: "play")
    }

    func stop() { removeAction(forKey: "play") }
}

/// Plays one effect clip with its original frame times.
final class EffectScene: SKScene {
    private let sprite = SKSpriteNode()

    override init(size: CGSize) {
        super.init(size: size)
        scaleMode = .aspectFit
        backgroundColor = SKColor(white: 0.12, alpha: 1)
        sprite.position = CGPoint(x: size.width / 2, y: size.height / 2)
        sprite.setScale(3)
        addChild(sprite)
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) not used") }

    func play(_ clip: EffectClip) {
        sprite.removeAllActions()
        guard !clip.frames.isEmpty else { return }
        var actions: [SKAction] = []
        for (i, fr) in clip.frames.enumerated() {
            let next = i + 1 < clip.frames.count ? clip.frames[i + 1].time : fr.time + 1.0 / max(1.0, clip.fps)
            let dur = max(0.001, next - fr.time)
            let item = Library.textureWithSize("Effects/\(fr.file).png")
            actions.append(SKAction.run { [weak self] in
                guard let self = self, let (t, size) = item else { return }
                self.sprite.texture = t
                self.sprite.size = size
            })
            actions.append(SKAction.wait(forDuration: dur))
        }
        sprite.run(SKAction.repeatForever(SKAction.sequence(actions)))
    }
}
