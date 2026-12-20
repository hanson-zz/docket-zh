import Foundation

/// 只保存用户创建的组和应用标识。系统进程号和辅助功能控件随刷新重建。
struct MenuTrayLayout: Codable, Equatable {
    struct Group: Codable, Equatable, Identifiable {
        let id: UUID
        var name: String
        var items: [String] = []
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
