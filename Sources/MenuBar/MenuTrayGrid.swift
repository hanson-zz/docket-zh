import AppKit
import SwiftUI

extension MenuTrayView {
    func section(_ group: MenuTrayLayout.Group?) -> some View {
        let apps = group?.items ?? inventory.keys.sorted {
            title($0).localizedStandardCompare(title($1)) == .orderedAscending
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: group?.name ?? tr("已发现的菜单栏应用")).fontWeight(.semibold)
                Text(verbatim: String(apps.count)).foregroundStyle(.secondary)
                Spacer()
                if let group {
                    Menu {
                        Button(tr("重命名分组")) { edit(group) }
                        Button(tr("删除分组"), role: .destructive) { deleting = group }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel(tr("管理分组"))
                }
            }
            if let group { linkControls(group) }
            if group == nil && apps.isEmpty && trusted && !scanning {
                Text(tr("未发现可访问的图标。请展开菜单栏后刷新。")).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 6)], spacing: 6) {
                ForEach(apps, id: \.self) { id in
                    if let group {
                        slot(group, before: id) { tile(id, group: group) }
                    } else {
                        tile(id, group: nil)
                    }
                }
                if let group {
                    slot(group, before: nil) {
                        VStack(spacing: 6) {
                            Image(systemName: "plus").font(.system(size: 18))
                            Text(tr("拖到这里"))
                        }
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 68)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.45),
                                  style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    }
                }
            }
        }
        .padding(12)
        .readableGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func title(_ id: String) -> String {
        if let pid = inventory[id]?.first?.pid,
           let name = NSRunningApplication(processIdentifier: pid)?.localizedName { return name }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?
            .deletingPathExtension().lastPathComponent ?? id
    }

    private func icon(_ id: String) -> NSImage? {
        if let pid = inventory[id]?.first?.pid,
           let icon = NSRunningApplication(processIdentifier: pid)?.icon { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private func tile(_ id: String, group: MenuTrayLayout.Group?) -> some View {
        let items = inventory[id] ?? []
        let label = title(id)
        return VStack(spacing: 5) {
            if let image = icon(id) {
                Image(nsImage: image).resizable().scaledToFit().frame(width: 34, height: 34)
            } else {
                Image(systemName: "app.dashed").font(.system(size: 28)).frame(height: 34)
            }
            Text(verbatim: label).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, minHeight: 68)
        .opacity(items.isEmpty ? 0.5 : 1)
        .contentShape(Rectangle())
        .help(items.isEmpty ? tr("暂不可用，分组已保留") : label)
        .onTapGesture {
            if items.count == 1, let item = items.first { open(item, id: id) }
            else { feedback = items.isEmpty ? tr("暂不可用，分组已保留") : tr("此应用有多个图标，请右键选择。") }
        }
        .draggable(session.uuidString + "|" + (group?.id.uuidString ?? "") + "|" + id)
        .contextMenu {
            ForEach(items.indices, id: \.self) { i in
                let name = items[i].label
                Button(name.isEmpty ? tr("打开菜单项 \(i + 1)") : name) { open(items[i], id: id) }
            }
            ForEach(layout.groups.filter { $0.id != group?.id }) { destination in
                Button(tr("添加到“\(destination.name)”")) {
                    layout.place(id, from: nil, in: destination.id)
                }
            }
            if let group {
                Button(tr("从本组移除"), role: .destructive) { layout.remove(id, from: group.id) }
            }
        }
    }

    private func slot<Content: View>(_ group: MenuTrayLayout.Group, before anchor: String?,
                                     @ViewBuilder content: () -> Content) -> some View {
        let key = group.id.uuidString + "|" + (anchor ?? "")
        return content()
            .background(Color.primary.opacity(target == key ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { values, _ in
                defer { target = nil }
                guard values.count == 1, let first = values.first else { return false }
                let parts = first.components(separatedBy: "|")
                guard parts.count == 3, parts[0] == session.uuidString else { return false }
                let source = UUID(uuidString: parts[1])
                let id = parts[2]
                if source == nil && (!parts[1].isEmpty || inventory[id] == nil) { return false }
                return layout.place(id, from: source, in: group.id, before: anchor,
                                    copy: NSEvent.modifierFlags.contains(.option))
            } isTargeted: { inside in
                if inside { target = key }
                else if target == key { target = nil }
            }
    }

}
