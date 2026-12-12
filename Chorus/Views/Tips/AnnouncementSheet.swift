import SwiftUI

/// Shows the message for everyone. A modifier of its own, since ContentView's
/// chain is already as long as the macOS 15 runner's compiler will take.
struct AnnouncementPresenter: ViewModifier {
    @Environment(AppState.self) private var appState

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { appState.announcement != nil },
            set: { if !$0 { appState.dismissAnnouncement() } }
        )) {
            if let message = appState.announcement {
                AnnouncementSheet(message: message)
                    .coveredWhenLocked()
            }
        }
    }
}

struct AnnouncementSheet: View {
    let message: Announcement

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(message.title)
                .font(.title2.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 14)

            // Plain text on purpose: never Markdown, so the file cannot put a
            // link in the words. See `Announcement`.
            Text(verbatim: message.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            HStack(spacing: 10) {
                if let link = message.link {
                    Button(link.title) { openURL(link.url) }
                }
                Spacer()
                if let share = message.share {
                    Button("Close") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    ShareLink(item: share.url, subject: Text(message.title), message: Text(verbatim: share.text)) {
                        Text(share.title)
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button("Close") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.top, 24)
        }
        .padding(28)
        .frame(width: 460)
    }
}
