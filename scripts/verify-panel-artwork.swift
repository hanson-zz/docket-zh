import AppKit
import SwiftUI

/// 用应用内同一条加载和绘制路径验证成品，防止仅检查文件存在却漏掉透明空图。
@main
struct VerifyPanelArtwork {
    @MainActor static func main() {
        let resources = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        for asset in PanelArtwork.allCases {
            guard let source = asset.load(in: resources) else {
                fatalError("面板图片未能加载：\(asset.rawValue)")
            }
            for scheme in [ColorScheme.light, .dark] {
                let view = asset.rendered(source).frame(width: 120, height: 100)
                    .environment(\.colorScheme, scheme)
                guard let result = ImageRenderer(content: view).cgImage else {
                    fatalError("面板图片渲染失败：\(asset.rawValue)")
                }
                let bitmap = NSBitmapImageRep(cgImage: result)
                var visible = 0
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
                    for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
                        if let color = bitmap.colorAt(x: x, y: y), color.alphaComponent > 0.5 {
                            visible += 1
                        }
                    }
                }
                precondition(visible > 100, "面板图片为空：\(asset.rawValue)")
                print("面板图片通过：\(asset.rawValue) \(scheme) \(visible)")
            }
        }
    }
}
