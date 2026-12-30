import AppKit
import SwiftUI

/// 这些是独立 PNG，按文件路径加载，仅对小熊猫素材调整毛色。
@MainActor
enum PanelArtwork: String, CaseIterable {
    case board = "magnetic-board"
    case awake = "magnetic-awake"
    case sleep = "magnetic-sleep"
    case badge = "magnetic-badge"
    case water = "water-glass-panda"
    case lid = "lid-panda"

    private static var cache: [PanelArtwork: NSImage] = [:]

    var image: Image? {
        if let cached = Self.cache[self] { return rendered(cached) }
        guard let resources = Bundle.main.resourceURL, let source = load(in: resources) else { return nil }
        Self.cache[self] = source
        return rendered(source)
    }

    func load(in resources: URL) -> NSImage? {
        let url = resources.appendingPathComponent(rawValue + ".png")
        guard let source = NSImage(contentsOf: url), source.isValid else { return nil }
        return PandaCoat(name: rawValue, sprite: nil)?.styled(source) ?? source
    }

    func rendered(_ source: NSImage) -> Image {
        Image(nsImage: source).renderingMode(.original).resizable().interpolation(.high)
    }
}

extension PandaCoat {
    /// 校验工具与应用共用相同的高分辨率绘制路径。
    @MainActor func styled(_ source: NSImage) -> NSImage {
        let best = source.representations.compactMap { $0 as? NSBitmapImageRep }
            .max { $0.pixelsWide < $1.pixelsWide }
        guard let bitmap = best?.cgImage ?? source.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return source }
        return NSImage(cgImage: render(bitmap), size: source.size)
    }
}
