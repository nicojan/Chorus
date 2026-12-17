import SwiftData
import SwiftUI

/// The one question asked before a space is deleted, wherever the delete
/// starts. When some of its services are in no other space, it offers to move
/// them to Global or to another space, or to delete them with it.
struct SpaceDeletionDialog: ViewModifier {
    @Binding var space: Space?
    /// Runs after the space is gone, for a sheet that should close.
    var onDeleted: (() -> Void)?

    @Environment(AppState.self) private var appState
    @Query(sort: \Space.sortOrder) private var spaces: [Space]
    /// What the dialog shows, read once as it opens, so a change elsewhere
    /// cannot rearrange its buttons while the user is choosing.
    @State private var pending: Pending?
    /// Why the space was kept, after a move that did not go through.
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: space?.id, initial: true) { _, _ in
                pending = space.map { Pending(space: $0, appState: appState, spaces: spaces) }
            }
            .modifier(SpaceDeletionQuestion(
                prompt: pending?.prompt,
                cancel: { space = nil },
                // Captured now: by the time an answer runs, `pending` is gone.
                answer: { [pending] choice in
                    if let pending { finish(pending, choice.destination) }
                }
            ))
            .alert(
                "Couldn't delete the space",
                isPresented: Binding(
                    get: { failure != nil },
                    set: { if !$0 { failure = nil } }
                )
            ) {
                Button("OK", role: .cancel) { failure = nil }
            } message: {
                Text(failure ?? "")
            }
    }

    /// Deletes the space, first moving its stranded services when told where.
    private func finish(_ pending: Pending, _ destination: SpaceDeletionDestination?) {
        space = nil
        guard let destination else {
            if appState.deleteSpace(pending.spaceID) {
                onDeleted?()
            } else {
                failure = "Chorus couldn't delete \(pending.name), so it is still there."
            }
            return
        }
        guard let stoppedAt = appState.deleteSpace(pending.spaceID, keepingServicesIn: destination) else {
            onDeleted?()
            return
        }
        failure = stoppedAt.isEmpty
            ? "\(pending.name) is still there, with its services."
            : "Chorus couldn't move \(stoppedAt), so \(pending.name) is still there. Services that moved before it stay where they went."
    }

    private struct Pending {
        let spaceID: UUID
        let name: String
        let prompt: SpaceDeletionPrompt

        @MainActor
        init(space: Space, appState: AppState, spaces: [Space]) {
            let spaceID = space.id
            self.spaceID = spaceID
            name = space.name
            let stranded = appState.servicesOnlyIn(space: spaceID).map(\.label)
            let otherSpaces = spaces
                .filter { $0.modelContext != nil && $0.id != spaceID }
                .map { (id: $0.id, label: "\($0.emoji) \($0.name)") }
            prompt = SpaceDeletionPrompt(
                id: spaceID,
                spaceName: space.name,
                message: AppState.deleteSpaceMessage(
                    goingWithIt: stranded.sorted(),
                    hasServices: !appState.servicesForSpace(spaceID).isEmpty,
                    hasOtherSpaces: !otherSpaces.isEmpty
                ),
                choices: SpaceDeletionChoice.choices(hasStranded: !stranded.isEmpty, otherSpaces: otherSpaces)
            )
        }
    }
}

/// One answer to "Delete this space?", other than Cancel.
enum SpaceDeletionChoice: Hashable {
    /// Nothing would go with the space, so this is the plain yes.
    case delete
    case moveToGlobal
    case moveToSpace(UUID, label: String)
    case deleteServicesToo

    /// Where the space's own services go first, or nil when they go with it.
    var destination: SpaceDeletionDestination? {
        switch self {
        case .delete, .deleteServicesToo: nil
        case .moveToGlobal: .global
        case .moveToSpace(let id, _): .space(id)
        }
    }

    /// Every answer to offer, in order.
    static func choices(hasStranded: Bool, otherSpaces: [(id: UUID, label: String)]) -> [SpaceDeletionChoice] {
        guard hasStranded else { return [.delete] }
        return [.moveToGlobal] + otherSpaces.map { .moveToSpace($0.id, label: $0.label) } + [.deleteServicesToo]
    }
}

/// What the question says and offers.
struct SpaceDeletionPrompt: Equatable, Identifiable {
    /// The space's id.
    let id: UUID
    let spaceName: String
    let message: String
    let choices: [SpaceDeletionChoice]
}

/// The button for one answer.
private struct SpaceDeletionChoiceButton: View {
    let choice: SpaceDeletionChoice
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            label.frame(maxWidth: .infinity)
        }
    }

    private var role: ButtonRole? {
        switch choice {
        case .delete, .deleteServicesToo: .destructive
        case .moveToGlobal, .moveToSpace: nil
        }
    }

    private var label: Text {
        switch choice {
        case .delete: Text("Delete")
        case .moveToGlobal: Text("Move to Global")
        case .moveToSpace(_, let label): Text("Move to \(label)")
        case .deleteServicesToo: Text("Delete Services Too")
        }
    }
}

/// Shows the question. Apart from the store, so a test can put it on screen.
///
/// macOS shows the first three buttons of a confirmation dialog, plus Cancel,
/// and drops the rest: with two other spaces to move to, Delete Services Too
/// and Cancel both went missing. Longer lists get a sheet of their own.
struct SpaceDeletionQuestion: ViewModifier {
    let prompt: SpaceDeletionPrompt?
    let cancel: () -> Void
    let answer: (SpaceDeletionChoice) -> Void

    private static let dialogLimit = 3
    /// The lock cover reads it. Nil only in a test.
    @Environment(AppState.self) private var appState: AppState?
    /// The answer picked in the sheet. It runs once the sheet is gone, so an
    /// alert it raises, or a sheet around this one that it closes, has no
    /// sheet in its way.
    @State private var picked: (() -> Void)?

    private var fitsDialog: Bool { (prompt?.choices.count ?? 0) <= Self.dialogLimit }

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "Delete \(prompt?.spaceName ?? "space")?",
                isPresented: Binding(get: { prompt != nil && fitsDialog }, set: { if !$0 { cancel() } }),
                titleVisibility: .visible,
                presenting: prompt
            ) { prompt in
                ForEach(prompt.choices, id: \.self) { choice in
                    SpaceDeletionChoiceButton(choice: choice) { answer(choice) }
                }
                Button("Cancel", role: .cancel, action: cancel)
            } message: { prompt in
                Text(prompt.message)
            }
            .sheet(
                item: Binding(get: { fitsDialog ? nil : prompt }, set: { if $0 == nil { cancel() } }),
                onDismiss: {
                    picked?()
                    picked = nil
                }
            ) { prompt in
                let sheet = SpaceDeletionSheet(prompt: prompt, cancel: cancel) { choice in
                    picked = { answer(choice) }
                    cancel()
                }
                if appState == nil { sheet } else { sheet.coveredWhenLocked() }
            }
    }
}

/// The question as a sheet, for more choices than a dialog can show.
private struct SpaceDeletionSheet: View {
    let prompt: SpaceDeletionPrompt
    let cancel: () -> Void
    let pick: (SpaceDeletionChoice) -> Void

    /// Past this many choices the list scrolls.
    private static let scrollsPast = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Delete \(prompt.spaceName)?")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(prompt.message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            if prompt.choices.count > Self.scrollsPast {
                ScrollView { choices }
                    .frame(height: 300)
            } else {
                choices
            }
            Button(role: .cancel, action: cancel) {
                Text("Cancel").frame(maxWidth: .infinity)
            }
            .keyboardShortcut(.cancelAction)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .padding(20)
        .frame(width: 320)
    }

    private var choices: some View {
        VStack(spacing: 8) {
            ForEach(prompt.choices, id: \.self) { choice in
                SpaceDeletionChoiceButton(choice: choice) { pick(choice) }
            }
        }
    }
}

extension View {
    /// Asks before deleting `space`, offering to keep its services. See
    /// `SpaceDeletionDialog`.
    func spaceDeletionDialog(_ space: Binding<Space?>, onDeleted: (() -> Void)? = nil) -> some View {
        modifier(SpaceDeletionDialog(space: space, onDeleted: onDeleted))
    }
}
