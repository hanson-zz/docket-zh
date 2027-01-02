import AppKit
import QuartzCore
import ImageIO

/// 小熊猫正面 PNG 的轻量局部动画。
/// 底图通过 even-odd 遮罩挖掉当前正在运动的区域，三个局部图层再把原图相同像素画回。
/// 挖空区比活动层遮罩向内缩一圈，头部转动、前爪抬起时边缘仍压在底图上，不露透明细缝。
/// 不运动时直接显示原图。
@MainActor
final class DesktopPetArticulatedLayers {
    private var typingLayers: DesktopPetKeyboardLayers?
    private var plush: DesktopPetTypingArt?
    private let base = CALayer()
    private let baseMask = CAShapeLayer()
    private let head = CALayer()
    private let leftPaw = CALayer()
    private let rightPaw = CALayer()
    private let headMask = CAShapeLayer()
    private let leftMask = CAShapeLayer()
    private let rightMask = CAShapeLayer()

    private var headPath: CGPath?
    private var leftPath: CGPath?
    private var rightPath: CGPath?
    /// 底图挖空用的路径：比活动层遮罩向内缩，见 `layout`。
    private var headHole: CGPath?
    private var leftHole: CGPath?
    private var rightHole: CGPath?
    /// 按图片尺寸换算的 1pt（以 56pt 高的小熊猫为基准），前爪位移跟着大小走。
    private var unit: CGFloat = 1
    private var maskedParts: (head: Bool, left: Bool, right: Bool)?
    private var lastName: String?
    private var lastSize: CGSize = .zero
    private var lastPose: DesktopPetArticulation?

    init(parent: CALayer) {
        base.contentsGravity = .resize
        base.minificationFilter = .linear
        base.magnificationFilter = .linear
        baseMask.fillColor = NSColor.white.cgColor
        baseMask.fillRule = .evenOdd
        parent.addSublayer(base)

        for (part, mask) in [(head, headMask), (leftPaw, leftMask), (rightPaw, rightMask)] {
            part.contentsGravity = .resize
            part.minificationFilter = .linear
            part.magnificationFilter = .linear
            part.isHidden = true
            part.mask = mask
            mask.fillColor = NSColor.white.cgColor
            parent.addSublayer(part)
        }
    }

    func setBackingScale(_ scale: CGFloat) {
        for part in [base, head, leftPaw, rightPaw] { part.contentsScale = scale }
        for mask in [baseMask, headMask, leftMask, rightMask] { mask.contentsScale = scale }
    }

    /// `image` 始终传入完整 PNG，不论有没有局部动作。
    /// 动画停下或素材缺失时，原底图继续可见，不留下空洞。
    func update(name: String, image: CGImage?, size: CGSize,
                pose: DesktopPetArticulation?, keyboard: DesktopPetKeyboardFrame?, contentsScale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if let keyboard, let parent = base.superlayer, size.width > 0, size.height > 0 {
            hide()
            base.isHidden = true
            if let frames = DesktopPetTypingArt.frames {
                if plush == nil { plush = DesktopPetTypingArt(parent: parent) }
                plush?.show(keyboard.spritePose, frames: frames, size: size, scale: contentsScale)
                return
            }
            if let image {
                if typingLayers == nil { typingLayers = DesktopPetKeyboardLayers(parent: parent) }
                typingLayers?.show(keyboard, image: image, size: size, scale: contentsScale)
                return
            }
        }
        plush?.root.isHidden = true
        typingLayers?.root.isHidden = true
        base.isHidden = false
        guard let image, size.width > 0, size.height > 0 else {
            hide()
            base.contents = nil
            for part in [head, leftPaw, rightPaw] { part.contents = nil }
            lastName = nil
            return
        }
        if name != lastName {
            base.contents = image
            for part in [head, leftPaw, rightPaw] { part.contents = image }
            lastName = name
            lastPose = nil
        }
        guard lastName != nil, size.width > 0, size.height > 0 else {
            hide()
            return
        }
        if lastSize != size {
            // 尺寸发生变化时，必须重建挖空路径；上一帧的姿态缓存不能沿用。
            base.mask = nil
            layout(size)
            lastSize = size
            maskedParts = nil
            lastPose = nil
        }
        setBackingScale(contentsScale)

        guard let pose, name.hasPrefix("pet-sprite-lively-") else {
            hide()
            return
        }
        if lastPose == pose { return }

        let movingHead = abs(pose.headYaw) > 0.005 || abs(pose.headPitch) > 0.005
        let movingLeft = pose.leftPaw > 0.005
        let movingRight = pose.rightPaw > 0.005
        updateKnockout(head: movingHead, left: movingLeft, right: movingRight)

        head.isHidden = !movingHead
        if movingHead {
            var transform = CATransform3DIdentity
            transform.m34 = -1 / 500
            transform = CATransform3DRotate(transform, CGFloat(pose.headPitch) * -.pi / 80, 1, 0, 0)
            transform = CATransform3DRotate(transform, CGFloat(pose.headYaw) * .pi / 80, 0, 1, 0)
            transform = CATransform3DTranslate(transform, CGFloat(pose.headYaw) * 0.35,
                                              CGFloat(pose.headPitch) * 0.3, 0)
            head.transform = transform
        }
        applyPaw(leftPaw, tap: pose.leftPaw, left: true)
        applyPaw(rightPaw, tap: pose.rightPaw, left: false)
        lastPose = pose
    }

    private func updateKnockout(head: Bool, left: Bool, right: Bool) {
        if let previous = maskedParts, previous.head == head,
           previous.left == left, previous.right == right { return }
        maskedParts = (head, left, right)
        guard head || left || right else {
            base.mask = nil
            return
        }
        // 挖空区比活动层遮罩小一圈，活动层边缘与底图重叠；全部停下时 mask=nil，底图是原始 PNG。
        let shape = CGMutablePath()
        shape.addRect(CGRect(origin: .zero, size: lastSize))
        if head, let headHole { shape.addPath(headHole) }
        if left, let leftHole { shape.addPath(leftHole) }
        if right, let rightHole { shape.addPath(rightHole) }
        baseMask.frame = CGRect(origin: .zero, size: lastSize)
        baseMask.path = shape
        base.mask = baseMask
    }

    private func applyPaw(_ layer: CALayer, tap: Double, left: Bool) {
        layer.isHidden = tap < 0.005
        guard !layer.isHidden else { return }
        let angle = CGFloat(left ? -1 : 1) * CGFloat(tap) * Self.pawAngle
        var transform = CATransform3DMakeRotation(angle, 0, 0, 1)
        transform = CATransform3DTranslate(transform, 0, CGFloat(tap) * Self.pawLift * unit, 0)
        layer.transform = transform
    }

    /// 鼠标点击时前爪最多抬起的距离（56pt 高时约 3pt）与最大转角。
    private static let pawLift: CGFloat = 3
    private static let pawAngle: CGFloat = .pi / 70

    private func hide() {
        if lastPose == nil && maskedParts == nil { return }
        for part in [head, leftPaw, rightPaw] { part.isHidden = true }
        base.mask = nil
        maskedParts = nil
        lastPose = nil
    }

    private func layout(_ size: CGSize) {
        let w = size.width, h = size.height
        base.frame = CGRect(origin: .zero, size: size)
        for part in [head, leftPaw, rightPaw] {
            part.bounds = CGRect(origin: .zero, size: size)
        }
        head.anchorPoint = CGPoint(x: 0.5, y: 0.62)
        head.position = CGPoint(x: w * 0.5, y: h * 0.62)

        // 采用一个连续的头部区域，避免 even-odd 规则把重叠耳朵误挖回来。
        // 轻微移动时有原始 PNG 作为像素来源，不会重绘脸部细节。
        headPath = CGPath(roundedRect: CGRect(x: w * 0.02, y: h * 0.33,
                                               width: w * 0.96, height: h * 0.665),
                          cornerWidth: w * 0.17, cornerHeight: h * 0.15, transform: nil)

        leftPaw.anchorPoint = CGPoint(x: 0.29, y: 0.14)
        leftPaw.position = CGPoint(x: w * 0.29, y: h * 0.14)
        rightPaw.anchorPoint = CGPoint(x: 0.71, y: 0.14)
        rightPaw.position = CGPoint(x: w * 0.71, y: h * 0.14)
        leftPath = CGPath(ellipseIn: CGRect(x: w * 0.135, y: h * 0.01,
                                           width: w * 0.32, height: h * 0.255), transform: nil)
        rightPath = CGPath(ellipseIn: CGRect(x: w * 0.545, y: h * 0.01,
                                            width: w * 0.32, height: h * 0.255), transform: nil)
        unit = max(0.5, min(w, h) / 56)
        // 头部最多转约 2.25° 再加 m34 透视，边缘位移约 1～2pt：挖空区向内缩约 2pt，至少 1.5pt。
        let inset = max(1.5, 2 * unit)
        let headRect = CGRect(x: w * 0.02, y: h * 0.33, width: w * 0.96, height: h * 0.665)
            .insetBy(dx: inset, dy: inset)
        headHole = CGPath(roundedRect: headRect,
                          cornerWidth: max(0, w * 0.17 - inset), cornerHeight: max(0, h * 0.15 - inset),
                          transform: nil)
        // 前爪会向上抬 `pawLift`：取「原位」与「抬到最高」两个内缩椭圆的交集，
        // 抬起过程中任意高度的前爪都盖得住这个挖空区（凸形平移的性质），下缘不露缝。
        let lift = Self.pawLift * unit
        func pawHole(_ rect: CGRect) -> CGPath {
            let rest = CGPath(ellipseIn: rect.insetBy(dx: inset, dy: inset), transform: nil)
            let raised = CGPath(ellipseIn: rect.insetBy(dx: inset, dy: inset).offsetBy(dx: 0, dy: lift),
                                transform: nil)
            let both = rest.intersection(raised)
            return both.isEmpty ? rest : both
        }
        leftHole = pawHole(CGRect(x: w * 0.135, y: h * 0.01, width: w * 0.32, height: h * 0.255))
        rightHole = pawHole(CGRect(x: w * 0.545, y: h * 0.01, width: w * 0.32, height: h * 0.255))
        for (mask, path) in [(headMask, headPath), (leftMask, leftPath), (rightMask, rightPath)] {
            mask.frame = CGRect(origin: .zero, size: size)
            mask.path = path
        }
    }
}


/// 四个姿势共享键盘基线。直接读取原色，避免重复应用毛色校正。
@MainActor
final class DesktopPetTypingArt {
    typealias Pose = DesktopPetKeyboardFrame.Pose
    static let width: CGFloat = 608
    static let height: CGFloat = 480
    private static let inset: CGFloat = 72

    static let frames: [CGImage]? = {
        guard let url = Bundle.main.url(forResource: "dockling-typing-plush", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let sheet = CGImageSourceCreateImageAtIndex(source, 0, nil),
              sheet.width == 1536, sheet.height == 1024 else { return nil }
        var result: [CGImage] = []
        for pose in Pose.allCases {
            let rect = CGRect(x: inset + CGFloat(pose.rawValue % 2) * 768,
                              y: CGFloat(pose.rawValue / 2) * 512, width: width, height: height)
            guard let image = sheet.cropping(to: rect) else { return nil }
            result.append(image)
        }
        return result
    }()

    let root = CALayer()
    private let light = CALayer()
    private var previous: Pose?

    init(parent: CALayer) {
        parent.addSublayer(root)
        root.minificationFilter = .trilinear
        root.addSublayer(light)
        light.backgroundColor = NSColor.orange.cgColor
        light.borderColor = NSColor(white: 1, alpha: 0.92).cgColor
    }

    func show(_ pose: Pose, frames: [CGImage], size: CGSize, scale: CGFloat) {
        root.isHidden = false
        guard previous != pose || root.bounds.size != size || root.contentsScale != scale else { return }
        previous = pose
        root.frame = CGRect(origin: .zero, size: size)
        root.contentsScale = scale
        root.contents = frames[pose.rawValue]
        light.isHidden = pose.keyCenterX == nil
        if let x = pose.keyCenterX {
            // 图集从左上角计数，桌宠图层从左下角计数。
            let unit = size.height / Self.height
            light.frame = CGRect(x: (x - Self.inset - 23) * unit, y: (Self.height - 441) * unit,
                                 width: 46 * unit, height: 16 * unit)
            light.cornerRadius = 4 * unit
            light.borderWidth = 3 * unit
            light.contentsScale = scale
        }
    }
}

/// 图集缺失时复用正面素材的毛色、表情和前爪。
@MainActor
private final class DesktopPetKeyboardLayers {
    let root = CALayer()
    private let body = CALayer()
    private let head = CALayer()
    private let ear = CALayer()
    private let board = CAGradientLayer()
    private let caps = CAShapeLayer()
    private let paws = [CALayer(), CALayer()]
    private let lights = [CALayer(), CALayer()]
    private var previousSize: CGSize = .zero
    private var previousFrame: DesktopPetKeyboardFrame?
    private var previousImage: CGImage?
    private var previousScale: CGFloat = 0

    init(parent: CALayer) {
        parent.addSublayer(root)
        for layer in [body, head, ear, board] {
            root.addSublayer(layer)
        }
        board.colors = [NSColor(white: 0.96, alpha: 1).cgColor, NSColor(white: 0.65, alpha: 1).cgColor]
        board.borderColor = NSColor(white: 0.35, alpha: 0.55).cgColor
        board.borderWidth = 0.5
        board.addSublayer(caps)
        caps.fillColor = NSColor(white: 1, alpha: 0.94).cgColor
        for i in 0..<2 {
            lights[i].backgroundColor = NSColor(red: 1, green: 0.64, blue: 0.25, alpha: 1).cgColor
            board.addSublayer(lights[i])
            root.addSublayer(paws[i])
        }
    }

    private func layout(_ size: CGSize) {
        let w = size.width, h = size.height
        root.frame = CGRect(origin: .zero, size: size)
        func part(_ layer: CALayer, _ rect: CGRect, oval: Bool = false) {
            layer.frame = root.bounds
            let mask = CAShapeLayer()
            mask.frame = root.bounds
            mask.path = oval ? CGPath(ellipseIn: rect, transform: nil) : CGPath(rect: rect, transform: nil)
            layer.mask = mask
        }
        // 正面坐姿的两只前爪在中间，外侧带肉垫的是后脚。
        part(body, CGRect(x: 0, y: h * 0.12, width: w, height: h * 0.35))
        part(head, CGRect(x: 0, y: h * 0.41, width: w, height: h * 0.59))
        part(ear, CGRect(x: w * 0.66, y: h * 0.76, width: w * 0.34, height: h * 0.24))
        // 右耳与头部只在接缝处重叠，避免轻颤时出现双轮廓。
        let outline = CGMutablePath()
        outline.addRect(CGRect(x: 0, y: h * 0.41, width: w, height: h * 0.38))
        outline.addRect(CGRect(x: 0, y: h * 0.79, width: w * 0.68, height: h * 0.21))
        (head.mask as? CAShapeLayer)?.path = outline
        board.frame = CGRect(x: w * 0.05, y: 0, width: w * 0.9, height: h * 0.18)
        board.cornerRadius = h * 0.04
        caps.frame = board.bounds
        let keys = CGMutablePath()
        let dx = board.bounds.width / 11
        let dy = board.bounds.height / 3.5
        for row in 0..<3 {
            for col in 0..<10 {
                let key = CGRect(x: (CGFloat(col) + 0.55) * dx, y: (CGFloat(row) + 0.35) * dy,
                                 width: dx * 0.88, height: dy * 0.78)
                keys.addRoundedRect(in: key, cornerWidth: dy * 0.2, cornerHeight: dy * 0.2)
                if row == 0 && (col == 3 || col == 6) {
                    let light = lights[col == 3 ? 0 : 1]
                    light.frame = key
                    light.cornerRadius = dy * 0.2
                }
            }
        }
        caps.path = keys
        for i in 0..<2 {
            let x: CGFloat = i == 0 ? 0.44 : 0.59
            part(paws[i], CGRect(x: w * (x - 0.079), y: h * 0.012, width: w * 0.158, height: h * 0.165), oval: true)
        }
    }

    func show(_ frame: DesktopPetKeyboardFrame, image: CGImage, size: CGSize, scale: CGFloat) {
        root.isHidden = false
        // 停手后画面不变时，跳过遮罩、内容与变换的重复提交。
        if previousFrame == frame, previousImage === image, previousSize == size, previousScale == scale { return }
        previousFrame = frame
        previousImage = image
        previousScale = scale
        let parts = [body, head, ear] + paws
        if previousSize != size {
            for layer in parts { layer.transform = CATransform3DIdentity }
            layout(size)
            previousSize = size
        }
        for layer in parts {
            layer.contents = image
            layer.contentsScale = scale
            layer.mask?.contentsScale = scale
        }
        caps.contentsScale = scale
        let h = size.height
        board.opacity = Float(frame.visibility)
        let nod = h * (0.018 * frame.raise - 0.009 * frame.lean - 0.02 * (1 - frame.seated))
        head.setAffineTransform(CGAffineTransform(translationX: 0, y: nod))
        ear.setAffineTransform(CGAffineTransform(translationX: h * 0.012 * frame.ear,
                                                 y: nod + h * 0.016 * frame.ear))
        body.setAffineTransform(CGAffineTransform(translationX: h * 0.013 * frame.tail, y: 0))
        for i in 0..<2 {
            let tap = CGFloat(frame.pawPressure(left: i == 0))
            // 固定在对应键列，前排键帽亮起，避免被爪尖挡住。
            let reach: CGFloat = i == 0 ? -0.064 : 0.034
            paws[i].setAffineTransform(CGAffineTransform(translationX: size.width * reach,
                                                         y: h * CGFloat(frame.pawOffsetY(left: i == 0))))
            lights[i].opacity = Float(min(1, tap * 1.5))
        }
    }
}
