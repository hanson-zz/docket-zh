import SwiftUI
import UniformTypeIdentifiers

struct WeChatDropList: View {
    let chats: [WeChatChatReader.Chat]
    let change: Int
    let choose: (WeChatChatReader.Chat, [URL]) -> Void
    @State private var target: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(tr("拖到微信会话，松手确认"), systemImage: "bubble.left.and.bubble.right")
                .foregroundStyle(.secondary)
                .padding(8)
            ForEach(chats, id: \.title) { chat in
                HStack {
                    Image(systemName: "message")
                    Text(verbatim: chat.title).lineLimit(1)
                    Spacer()
                    if target == chat.title { Image(systemName: "arrow.down.doc") }
                }
                .padding(10)
                .background(Color.primary.opacity(target == chat.title ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
                .onDrop(of: [.fileURL], delegate: WeChatRowDrop(chat: chat, change: change,
                                                              target: $target, choose: choose))
            }
        }
        .font(.system(size: 13, weight: .medium))
        .padding(8)
        .frame(width: 256)
        .readableGlass(in: RoundedRectangle(cornerRadius: 18))
    }
}

@MainActor
private struct WeChatRowDrop: DropDelegate {
    let chat: WeChatChatReader.Chat
    let change: Int
    @Binding var target: String?
    let choose: (WeChatChatReader.Chat, [URL]) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        NSPasteboard(name: .drag).changeCount == change && !NSEvent.modifierFlags.contains(.option)
            && info.hasItemsConforming(to: [.fileURL])
    }

    func dropEntered(info: DropInfo) { target = chat.title }
    func dropExited(info: DropInfo) {
        if target == chat.title { target = nil }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: validateDrop(info: info) ? .copy : .forbidden)
    }

    func performDrop(info: DropInfo) -> Bool {
        guard validateDrop(info: info) else { return false }
        let payload = DockIconDropPayload.current()
        guard !payload.urls.isEmpty, !payload.sources.contains(.app) else { return false }
        choose(chat, payload.urls)
        return true
    }
}
