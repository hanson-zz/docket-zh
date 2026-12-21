import AppKit
import SwiftUI

@MainActor
final class MenuTrayWindow: NSObject, NSWindowDelegate {
    static let shared = MenuTrayWindow()
    private var window: NSWindow?

    func show(manager: MenuBarManager, app: AppState) {
        NSApp.activate()
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 540),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable],
                             backing: .buffered, defer: false)
        panel.title = tr("菜单栏图标托盘")
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: MenuTrayView(manager: manager, app: app))
        panel.contentMinSize = NSSize(width: 390, height: 350)
        panel.setContentSize(NSSize(width: 600, height: 540))
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        window = panel
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

struct MenuTrayView: View {
    let manager: MenuBarManager
    let app: AppState
    var layout: MenuTrayLayout {
        get { MenuTrayStore.shared.layout }
        nonmutating set { MenuTrayStore.shared.layout = newValue }
    }
    @State var inventory: [String: [MenuTrayReader.Item]] = [:]
    @State var scanning = false
    @State var trusted = false
    @State var refresh = UUID()
    @State var session = UUID()
    @State var target: String?
    @State var feedback = ""
    @State var editing: UUID?
    @State var name = ""
    @State var naming = false
    @State var deleting: MenuTrayLayout.Group?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(tr("图标分组"), systemImage: "square.grid.2x2").font(.title3.bold())
                Spacer()
                if scanning { ProgressView().controlSize(.small) }
                Button { refresh = UUID() } label: {
                    Label(tr("刷新"), systemImage: "arrow.clockwise")
                }.disabled(scanning)
                Button { edit(nil) } label: {
                    Label(tr("新建分组"), systemImage: "plus")
                }
            }
            Text(tr("拖到图标前排序，拖到组末添加。按住 ⌥ 跨组复制。绑定布局后，对应分组会置顶，不改变系统菜单栏顺序。"))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            WeChatTrayReminder()
            if !trusted {
                HStack {
                    Text(tr("允许辅助功能后，可读取菜单栏项目并打开对应菜单。"))
                    Spacer()
                    Button(tr("去授权")) { AppWindows.requestAccess() }
                }
            }
            if !feedback.isEmpty { Text(feedback).fixedSize(horizontal: false, vertical: true) }
            linkedSections
        }
        .font(.system(size: 13))
        .padding(18)
        .task(id: refresh) { await scan() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if trusted != AppWindows.isTrusted { refresh = UUID() }
        }
        .alert(editing == nil ? tr("新建分组") : tr("重命名分组"), isPresented: $naming) {
            TextField(tr("分组名称"), text: $name)
            Button(tr("取消"), role: .cancel) {}
            Button(tr("保存")) {
                feedback = layout.saveName(name, for: editing) ? "" : tr("请输入不重复的分组名称，最多 24 个字符。")
            }
        }
        .alert(tr("删除这个分组？"), isPresented: Binding(get: { deleting != nil },
              set: { if !$0 { deleting = nil } }), presenting: deleting) { group in
            Button(tr("取消"), role: .cancel) {}
            Button(tr("删除"), role: .destructive) { layout.delete(group.id) }
        } message: { _ in
            Text(tr("只移除托盘中的分组，不会退出应用或删除系统图标。"))
        }
    }

    func edit(_ group: MenuTrayLayout.Group?) {
        editing = group?.id
        name = group?.name ?? ""
        naming = true
    }

}
