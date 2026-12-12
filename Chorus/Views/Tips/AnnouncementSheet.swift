import SwiftUI

/// Shows the message for everyone. A modifier of its own, since ContentView's
/// chain is already as long as the macOS 15 runner's compiler will take.
struct AnnouncementPresenter: ViewModifier {
    @Environment(AppState.self) private var appState

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { appState.announcement != nil },
            // Esc, or any close that isn't Don't Show Again, means Later.
            set: { if !$0 { appState.dismissAnnouncement(forever: false) } }
        )) {
            if let message = appState.announcement {
                AnnouncementSheet(message: message) {
                    appState.dismissAnnouncement(forever: true)
                }
                .coveredWhenLocked()
            }
        }
    }
}

struct AnnouncementSheet: View {
    let message: Announcement
    /// Don't Show Again.
    let dismissForever: () -> Void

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

            if let link = message.link {
                Button(link.title) { openURL(link.url) }
                    .buttonStyle(.link)
                    .padding(.top, 10)
            }

            HStack(spacing: 10) {
                Button("Don't Show Again", action: dismissForever)
                Spacer()
                if let share = message.share {
                    Button("Later") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    ShareLink(item: share.url, subject: Text(message.title), message: Text(verbatim: share.text)) {
                        Text(share.title)
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button("Later") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.top, 24)
        }
        .padding(28)
        .frame(width: 460)
    }
}
