import Foundation

/// 分隔线只能收起自己左侧的图标。始终给用户留出可见的恢复入口。
enum MenuBarDividerPolicy {
    enum State: Equatable { case multipleDisplays, unavailable, misplaced, ready }

    static func check(screens: Int, visible: Bool, bounds: CGRect, entrance: CGRect,
                      divider: CGRect, rightArea: CGRect?) -> State {
        guard screens == 1 else { return .multipleDisplays }
        guard visible, !entrance.isEmpty, !divider.isEmpty,
              bounds.contains(entrance), bounds.contains(divider) else { return .unavailable }
        if let rightArea, !rightArea.isEmpty,
           entrance.minX < rightArea.minX || divider.minX < rightArea.minX { return .unavailable }
        guard divider.maxX <= entrance.minX + 1 else { return .misplaced }
        return .ready
    }
}
