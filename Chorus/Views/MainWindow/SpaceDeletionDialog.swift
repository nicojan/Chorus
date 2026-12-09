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

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Delete \(space?.name ?? "space")?",
            isPresented: Binding(
                get: { space != nil },
                set: { if !$0 { space = nil } }
            ),
            titleVisibility: .visible,
            presenting: space.map { Pending(space: $0, appState: appState, spaces: spaces) }
        ) { pending in
            if pending.stranded.isEmpty {
                Button("Delete", role: .destructive) { finish(pending.spaceID, nil) }
            } else {
                Button("Move to Global") { finish(pending.spaceID, .global) }
                ForEach(pending.otherSpaces, id: \.id) { other in
                    Button("Move to \(other.label)") { finish(pending.spaceID, .space(other.id)) }
                }
                Button("Delete Services Too", role: .destructive) { finish(pending.spaceID, nil) }
            }
            Button("Cancel", role: .cancel) { space = nil }
        } message: { pending in
            Text(pending.message)
        }
    }

    /// Deletes the space, first moving its stranded services when told where.
    private func finish(_ spaceID: UUID, _ destination: SpaceDeletionDestination?) {
        let deleted = destination.map { appState.deleteSpace(spaceID, keepingServicesIn: $0) }
            ?? appState.deleteSpace(spaceID)
        space = nil
        if deleted { onDeleted?() }
    }

    /// What the dialog shows, read once as it opens.
    private struct Pending {
        let spaceID: UUID
        let stranded: [String]
        let otherSpaces: [(id: UUID, label: String)]
        let message: String

        @MainActor
        init(space: Space, appState: AppState, spaces: [Space]) {
            let spaceID = space.id
            self.spaceID = spaceID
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
