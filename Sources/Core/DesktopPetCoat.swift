import CoreGraphics

/// 以指针伴侣的原始图集为基准。整段动作共享一条曲线，避免眨眼、转身时逐帧漂色。
enum DesktopPetCoat: Equatable {
    case lively, movement, standard

    static func profile(for name: String) -> Self? {
        if name.hasPrefix("pet-sprite-lively-") { return .lively }
        guard let pose = DesktopPetSkin.parse(name) else { return nil }
        switch pose.strip {
        case .walk, .run, .carry: return .movement
        default: return .standard
        }
    }

    /// 输入和输出都是预乘透明度的 sRGB。只收敛橙棕色，保留亮度纹理和原有阴影。
    func tone(_ red: Int, _ green: Int, _ blue: Int, alpha: Int) -> (Int, Int, Int) {
        guard alpha > 32, red > green, green > blue else { return (red, green, blue) }
        let r = red * 255 / alpha
        let g = green * 255 / alpha
        let b = blue * 255 / alpha
        // 软边遮罩保护白眉、脸颊、深色爪尖、电脑和半透明轮廓。
        let warmth = min(r - g - 24, (g - b - 7) * 2)
        let weight = min(32, alpha - 32, warmth, r - 88, 164 - b)
        guard weight > 0 else { return (red, green, blue) }

        let target: Int
        let strength: Int
        switch self {
        case .lively:
            // 打字和正视素材偏红，压低最亮的橙色。
            target = r - max(0, r - 155) / 6
            strength = 7
        case .movement:
            // 侧身走跑素材偏暗，提亮中间调，两端平滑收回。
            target = r + min(12, (255 - r) / 3, (r - 88) / 4)
            strength = 6
        case .standard:
            target = r
            strength = 4
        }
        // 图集里中间调约为 (196, 114, 64)，高光约为 (226, 146, 94)。
        let highlight = max(0, target - 196)
        let greenTone = target * 3 / 5 - 3 + highlight / 2
        let blueTone = target / 3 - 1 + highlight * 2 / 3
        let amount = weight * strength
        func mix(_ source: Int, _ shade: Int) -> Int {
            source + (shade * alpha / 255 - source) * amount / 256
        }
        return (mix(red, target), mix(green, greenTone), mix(blue, blueTone))
    }
}

/// 指针图集作为基准，其他吉祥物、骷髅和单独的道具不套用小熊猫配色。
struct PandaCoat {
    private enum Layout { case seated, laptop, charger, general }
    private let layout: Layout
    private let profile: DesktopPetCoat

    init?(name: String) {
        let sprite = DesktopPetCoat.profile(for: name)
        guard !name.contains("skeleton") else { return nil }
        switch name {
        case "magnetic-awake", "magnetic-sleep": layout = .charger
        case "panda-state-idle", "panda-state-idle-blink", "panda-scene-sunny": layout = .seated
        case "panda-scene-ai-input": layout = .laptop
        default:
            let families = ["panda-scene-", "panda-state-", "pet-panda-", "pet-sprite-file-",
                            "focus-mascot-panda-", "slacker-panda-", "notch-panda-", "desk-panda-", "tooth-panda-"]
            guard sprite != nil || families.contains(where: { name.hasPrefix($0) }) ||
                    ["magnetic-badge", "water-glass-panda", "WaterPanda", "lid-panda"].contains(name)
            else { return nil }
            layout = .general
        }
        profile = sprite ?? .lively
    }

    /// 以图像左上角为原点，归一到千分比。只在已知构图里加深橙色爪子和尾纹。
    private func cocoa(_ x: Int, _ y: Int) -> Int {
        func oval(_ cx: Int, _ cy: Int, _ rx: Int, _ ry: Int) -> Int {
            let dx = (x - cx) * 16 / rx
            let dy = (y - cy) * 16 / ry
            return min(32, max(0, (320 - dx * dx - dy * dy) / 6))
        }
        switch layout {
        case .seated:
            return max(oval(340, 950, 130, 190), oval(590, 950, 130, 190), oval(875, 790, 140, 210) / 2)
        case .laptop:
            return max(oval(560, 800, 130, 90), oval(900, 730, 115, 200) / 2)
        case .charger:
            return max(oval(410, 540, 130, 80), oval(835, 540, 130, 80),
                       oval(420, 910, 110, 110), oval(850, 910, 110, 110), oval(155, 640, 165, 330) / 2)
        case .general: return 0
        }
    }

    func tone(_ red: Int, _ green: Int, _ blue: Int, alpha: Int, x: Int, y: Int) -> (Int, Int, Int) {
        let original = (red, green, blue)
        guard alpha > 32, red > green, green > blue else { return original }
        if layout == .laptop && x < 400 && y >= 590 { return original }
        let r = red * 255 / alpha
        let g = green * 255 / alpha
        let b = blue * 255 / alpha
        func blend(_ base: (Int, Int, Int), _ target: (Int, Int, Int), _ weight: Int) -> (Int, Int, Int) {
            let amount = max(0, min(32, alpha - 32, weight))
            func mix(_ a: Int, _ t: Int) -> Int { a + (t * alpha / 255 - a) * amount / 32 }
            return (mix(base.0, target.0), mix(base.1, target.1), mix(base.2, target.2))
        }
        // 奶油色随亮度变化，避开中性白、粉色肉垫和冷色道具。
        if b > 165 && g > 190 {
            let warmth = min(r - b - 8, g - b - 2, 68 - (r - b), b - 165)
            return blend(original, (r, r - 15, r - 33), warmth * 2)
        }
        guard g - b > 7, r - g > 12 else { return original }
        // 橙色高光的红通道容易饱和，借绿通道找回细毛明暗，避免整片发亮。
        let detail = min(12, max(0, r - 232), max(0, 160 - g) / 4)
        let body = profile.tone(red - detail * alpha / 255, green, blue, alpha: alpha)
        let paws = cocoa(x, y)
        let shadow = min(32, r - 32, 143 - r)
        let weight = min(max(shadow, paws), (g - b - 7) * 2, r - g - 12, 165 - b)
        // 不铺纯色，保留毛尖高光和尾巴的深浅条纹。
        let brown = r - max(0, r - 92) * 3 / 5
        return blend(body, (brown, brown * 55 / 100, brown * 36 / 100), weight)
    }

    /// 只在图片首次填充缓存时转换。转换失败直接沿用原图。
    func render(_ source: CGImage) -> CGImage {
        let width = source.width
        let height = source.height
        let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: format),
              let data = context.data else { return source }
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        for i in stride(from: 0, to: width * height * 4, by: 4) where pixels[i + 3] > 32 {
            let (r, g, b) = tone(Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2]),
                                 alpha: Int(pixels[i + 3]), x: (i / 4 % width) * 1000 / width,
                                 y: (i / 4 / width) * 1000 / height)
            pixels[i] = UInt8(r)
            pixels[i + 1] = UInt8(g)
            pixels[i + 2] = UInt8(b)
        }
        return context.makeImage() ?? source
    }
}
