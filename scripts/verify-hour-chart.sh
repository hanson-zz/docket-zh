#!/bin/bash
set -euo pipefail
mkdir -p chart-evidence
python3 - <<'PY'
from pathlib import Path
core = Path('Sources/Core/TimeInsightsStats.swift').read_text()
view = Path('Sources/Widgets/Details/TimeInsightsCharts.swift').read_text()
parts = [
  'import AppKit\nimport SwiftUI\nimport Charts\nimport Vision\n',
  core[core.index('public struct TimeInsightsHourSlice:'):core.index('///',core.index('\n}',core.index('public struct TimeInsightsHourSlice:')))],
  'enum TimeInsightsChart {\n' + core[core.index('    public static func minuteAxis('):core.index('\n}',core.index('    public static func minuteAxis('))] + '\n}\n',
  view[view.index('struct TimeInsightsHourChart:'):view.index('/// 分类占比环形图')],
]
Path('chart-evidence/ProductionChart.swift').write_text('\n'.join(parts))
PY
cat > chart-evidence/main.swift <<'SWIFT'
import AppKit
import SwiftUI
import Vision

func tr(_ value: String) -> String { value }
extension Color {
    init(hex: String) { self.init(red: 0.05, green: 0.55, blue: 0.35) }
}
extension ShapeStyle where Self == Color {
    static var panelTertiary: Color { Color(white: 0.51) }
    static var panelSeparator: Color { Color(white: 0.9) }
}

@MainActor func verify(width: CGFloat, compact: Bool) throws {
    let slice = TimeInsightsHourSlice(hour: 14, key: "work", label: "Work",
                                      seconds: 60, colorHex: "#0D8C59", order: 0)
    let view = TimeInsightsHourChart(slices: [slice], compactAxis: compact)
        .frame(width: width)
        .padding(16)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    let renderer = ImageRenderer(content: view)
    renderer.scale = 3
    guard let image = renderer.cgImage,
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { fatalError("Chart did not render") }
    try png.write(to: URL(fileURLWithPath: "chart-evidence/chart-\(Int(width)).png"))

    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    request.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: image).perform([request])
    let labels = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    let bottom = (request.results ?? []).filter { $0.boundingBox.midY < 0.19 }
        .compactMap { $0.topCandidates(1).first?.string }
        .joined(separator: " ")
    let widthPixels = image.width, heightPixels = image.height
    let rgba = CGContext(data: nil, width: widthPixels, height: heightPixels, bitsPerComponent: 8,
                         bytesPerRow: widthPixels * 4, space: CGColorSpaceCreateDeviceRGB(),
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    rgba.draw(image, in: CGRect(x: 0, y: 0, width: widthPixels, height: heightPixels))
    let bytes = rgba.data!.assumingMemoryBound(to: UInt8.self)
    var low = heightPixels, high = 0
    for y in 0..<heightPixels {
        for x in 0..<widthPixels {
            let offset = (y * widthPixels + x) * 4
            if bytes[offset + 1] > 95 && Int(bytes[offset + 1]) - Int(bytes[offset]) > 55,
               Int(bytes[offset + 1]) - Int(bytes[offset + 2]) > 20 {
                low = min(low, y)
                high = max(high, y)
            }
        }
    }
    let columnHeight = max(0, high - low + 1)
    print("Width \(Int(width)) pt | OCR \(labels) | Bottom axis \(bottom) | Column \(columnHeight) px")
    guard columnHeight >= 90, bottom.replacingOccurrences(of: " ", with: "").contains("0时")
    else { fatalError("Missing the midnight label or a visibly tall one-minute column") }
}
try MainActor.assumeIsolated {
    try verify(width: 452, compact: false)
    try verify(width: 270, compact: true)
}
SWIFT
xcrun swiftc -o "$RUNNER_TEMP/verify-hour-chart" chart-evidence/ProductionChart.swift chart-evidence/main.swift
"$RUNNER_TEMP/verify-hour-chart"
