import Foundation

/// 只保存分组、布局和应用标识。系统进程号和辅助功能控件随刷新重建。
struct MenuTrayLayout: Codable, Equatable {
    struct Group: Codable, Equatable, Identifiable {
        let id: UUID
        var name: String
        var items: [String] = []
        // 旧版没有该字段，解码后自然保持未绑定。
        var profileID: UUID? = nil
    }

    private(set) var groups: [Group] = []

    @discardableResult
    mutating func saveName(_ raw: String, for id: UUID? = nil) -> Bool {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 24, !name.contains(where: { $0.isNewline }),
              !groups.contains(where: { $0.id != id && $0.name.lowercased() == name.lowercased() })
        else { return false }
        if let id {
            guard let index = groups.firstIndex(where: { $0.id == id }) else { return false }
            groups[index].name = name
        } else {
            groups.append(Group(id: UUID(), name: name))
        }
        return true
    }

    /// 布局决定当前组，不额外保存选中状态，避免双向联动的循环触发。
    func linkedGroup(for profile: UUID?) -> Group? {
        guard let profile else { return nil }
        return groups.first { $0.profileID == profile }
    }

    /// 一对一绑定。不可抢占其他组的布局，也不接受已删除或系统程序坞的布局。
    @discardableResult
    mutating func link(_ group: UUID, to profile: UUID?, available: Set<UUID>) -> Bool {
        guard let index = groups.firstIndex(where: { $0.id == group }) else { return false }
        if let profile {
            guard available.contains(profile),
                  !groups.contains(where: { $0.id != group && $0.profileID == profile }) else { return false }
        }
        groups[index].profileID = profile
        return true
    }

    func linkedProfile(for group: UUID, available: Set<UUID>) -> UUID? {
        guard let id = groups.first(where: { $0.id == group })?.profileID, available.contains(id) else { return nil }
        return id
    }

    mutating func delete(_ id: UUID) {
        groups.removeAll { $0.id == id }
    }

    mutating func remove(_ app: String, from group: UUID) {
        guard let i = groups.firstIndex(where: { $0.id == group }) else { return }
        groups[i].items.removeAll { $0 == app }
    }

    /// 在目标图标前插入，空位表示末尾。校验完成后才改动来源，拒绝过期的拖放。
    @discardableResult
    mutating func place(_ app: String, from source: UUID?, in destination: UUID,
                        before anchor: String? = nil, copy: Bool = false) -> Bool {
        guard !app.isEmpty, let i = groups.firstIndex(where: { $0.id == destination }),
              anchor.map({ groups[i].items.contains($0) }) ?? true else { return false }
        if let source {
            guard groups.contains(where: { $0.id == source && $0.items.contains(app) }) else { return false }
        }
        if source == destination && anchor == app { return true }
        if let source, source != destination, !copy { remove(app, from: source) }
        if source != destination && groups[i].items.contains(app) { return true }
        groups[i].items.removeAll { $0 == app }
        let index = anchor.flatMap { groups[i].items.firstIndex(of: $0) } ?? groups[i].items.count
        groups[i].items.insert(app, at: index)
        return true
    }
}
