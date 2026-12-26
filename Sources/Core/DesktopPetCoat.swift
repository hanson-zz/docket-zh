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

    /// 只在桌宠图片缓存未命中时调用。转换失败直接沿用原图。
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
                                 alpha: Int(pixels[i + 3]))
            pixels[i] = UInt8(r)
            pixels[i + 1] = UInt8(g)
            pixels[i + 2] = UInt8(b)
        }
        return context.makeImage() ?? source
    }
}
