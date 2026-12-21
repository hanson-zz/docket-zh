import SwiftUI
import Observation

/// 菜单和托盘共用同一份分组，写入后立即可见，不依赖托盘窗口是否打开。
@MainActor @Observable
final class MenuTrayStore {
    static let shared = MenuTrayStore()
    private static let key = "menuTray.layout.v1"
    var layout: MenuTrayLayout {
        didSet {
            guard layout != oldValue, let data = try? JSONEncoder().encode(layout) else { return }
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(MenuTrayLayout.self, from: data) {
            layout = saved
        } else {
            var initial = MenuTrayLayout()
            initial.saveName(tr("常用"))
            initial.saveName(tr("工作"))
            layout = initial
        }
    }

    /// 只允许切换仍存在的扩展栏布局，不写入苹果程序坞。
    func activate(_ id: UUID, in app: AppState) {
        guard app.state.setup != .macOSDockOnly else { return }
        let profiles = app.profiles(of: .customDock)
        guard let target = layout.linkedProfile(for: id, available: Set(profiles.map(\.id))),
              let profile = profiles.first(where: { $0.id == target }),
              app.customProfile?.id != target else { return }
        app.select(profile)
    }
}

extension MenuTrayView {
    var currentGroup: MenuTrayLayout.Group? {
        guard app.state.setup != .macOSDockOnly else { return nil }
        return layout.linkedGroup(for: app.customProfile?.id)
    }

    var linkedSections: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 12) {
                    if let selected = currentGroup { section(selected).id(selected.id) }
                    section(nil)
                    ForEach(layout.groups.filter { $0.id != currentGroup?.id }) { group in
                        section(group)
                    }
                }.padding(2)
            }
            .onChange(of: currentGroup?.id) { _, id in
                if let id { proxy.scrollTo(id, anchor: .top) }
            }
        }
    }

    @ViewBuilder
    func linkControls(_ group: MenuTrayLayout.Group) -> some View {
        if app.state.setup != .macOSDockOnly {
            let profiles = app.profiles(of: .customDock)
            let linked = profiles.first { $0.id == group.profileID }
            HStack(spacing: 8) {
                Menu {
                    if group.profileID != nil {
                        Button(tr("解除联动")) { bind(group.id, to: nil) }
                        Divider()
                    }
                    if profiles.isEmpty {
                        Text(tr("请先创建扩展栏布局"))
                    }
                    ForEach(profiles) { profile in
                        let owner = layout.linkedGroup(for: profile.id)
                        if let owner, owner.id != group.id {
                            Text(tr("\(profile.name) · 已绑定到\(owner.name)"))
                        } else {
                            Button { bind(group.id, to: profile.id) } label: {
                                if group.profileID == profile.id {
                                    Label(profile.name, systemImage: "checkmark")
                                } else {
                                    Text(verbatim: profile.name)
                                }
                            }
                        }
                    }
                } label: {
                    Label(linked?.name ?? (group.profileID == nil ? tr("绑定扩展栏布局") : tr("布局已删除，重新绑定")),
                          systemImage: "link").lineLimit(1)
                }
                .menuStyle(.borderlessButton)
                .help(tr("每个分组可绑定一个扩展栏布局，切换布局时自动置顶该组。"))
                Spacer()
                if currentGroup?.id == group.id {
                    Label(tr("当前布局"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.secondary)
                } else if linked != nil {
                    Button(tr("切换到此布局")) { MenuTrayStore.shared.activate(group.id, in: app) }
                }
            }
            .font(.system(size: 13))
        }
    }

    private func bind(_ id: UUID, to profile: UUID?) {
        let available = Set(app.profiles(of: .customDock).map(\.id))
        feedback = layout.link(id, to: profile, available: available)
            ? "" : tr("布局已删除或已被其他分组绑定。")
    }
}
