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
            .confirmationDialog(
                "Delete \(pending?.name ?? String(localized: "space"))?",
                isPresented: Binding(
                    get: { pending != nil },
                    set: { if !$0 { space = nil } }
                ),
                titleVisibility: .visible,
                presenting: pending
            ) { pending in
                if pending.stranded.isEmpty {
                    Button("Delete", role: .destructive) { finish(pending, nil) }
                } else {
                    Button("Move to Global") { finish(pending, .global) }
                    ForEach(pending.otherSpaces, id: \.id) { other in
                        Button("Move to \(other.label)") { finish(pending, .space(other.id)) }
                    }
                    Button("Delete Services Too", role: .destructive) { finish(pending, nil) }
                }
                Button("Cancel", role: .cancel) { space = nil }
            } message: { pending in
                Text(pending.message)
            }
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
                failure = String(localized: "Chorus couldn't delete \(pending.name), so it is still there.")
            }
            return
        }
        guard let stoppedAt = appState.deleteSpace(pending.spaceID, keepingServicesIn: destination) else {
            onDeleted?()
            return
        }
        failure = stoppedAt.isEmpty
            ? String(localized: "\(pending.name) is still there, with its services.")
            : String(localized: "Chorus couldn't move \(stoppedAt), so \(pending.name) is still there. Services that moved before it stay where they went.")
    }

    private struct Pending {
        let spaceID: UUID
        let name: String
        let stranded: [String]
        let otherSpaces: [(id: UUID, label: String)]
        let message: String

        @MainActor
        init(space: Space, appState: AppState, spaces: [Space]) {
            let spaceID = space.id
            self.spaceID = spaceID
            name = space.name
            stranded = appState.servicesOnlyIn(space: spaceID).map(\.label)
            otherSpaces = spaces
                .filter { $0.modelContext != nil && $0.id != spaceID }
                .map { (id: $0.id, label: "\($0.emoji) \($0.name)") }
            message = AppState.deleteSpaceMessage(
                goingWithIt: stranded.sorted(),
                hasServices: !appState.servicesForSpace(spaceID).isEmpty,
                hasOtherSpaces: !otherSpaces.isEmpty
            )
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
