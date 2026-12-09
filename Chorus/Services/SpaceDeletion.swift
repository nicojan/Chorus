import ChorusEngine
import Foundation
import SwiftData

/// Where the services that are in a space and no other go when the space is
/// deleted, instead of going with it.
enum SpaceDeletionDestination: Equatable {
    /// Shown in every space, or alone in the rail when no space is left.
    case global
    /// Into another space, at the end of its list.
    case space(UUID)
}

/// The store half of deleting a space while keeping its services. Reads links
/// from a fetch, never from the inverses, for the reasons `RailEdits` gives.
@MainActor
enum SpaceDeletion {
    /// The services in this space and in no other, each with its link here,
    /// in rail order. A global service is in no space, so it is never one.
    static func strandedServices(
        inSpace spaceID: UUID,
        context: ModelContext
    ) -> [(linkID: UUID, sortOrder: Int, service: ServiceInstance)] {
        let links = (try? context.fetch(FetchDescriptor<SpaceServiceLink>())) ?? []
        let ends = links.filter { $0.modelContext != nil }.compactMap { link in
            link.liveEnds.map { (link: link, space: $0.space.id, service: $0.service) }
        }
        return ends
            .filter { $0.space == spaceID && !$0.service.isGlobalEffective }
            .filter { here in !ends.contains { $0.service.id == here.service.id && $0.space != spaceID } }
            .map { (linkID: $0.link.id, sortOrder: $0.link.sortOrder, service: $0.service) }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    /// What a move-out did: the services that went, and the one it stopped
    /// at, if any.
    struct MoveResult: Equatable {
        var moved: [UUID] = []
        /// The label of the service that could not be moved, or of the space
        /// itself when the destination was refused. Nil when all went.
        var stoppedAt: String?
        var finished: Bool { stoppedAt == nil }
    }

    /// Moves every stranded service of `spaceID` to `destination`, one save
    /// each, in rail order so they land in the order they had. Their sign-ins
    /// and settings go with them. Stops at the first move that fails; the
    /// ones before it stay where they went, which loses nothing, and are
    /// listed in the result. Refuses a destination that is the space itself
    /// or that does not exist, moving nothing.
    static func moveStrandedServices(
        outOf spaceID: UUID,
        to destination: SpaceDeletionDestination,
        context: ModelContext
    ) -> MoveResult {
        if case .space(let targetID) = destination {
            guard targetID != spaceID,
                  ((try? context.fetchCount(FetchDescriptor<Space>(predicate: #Predicate { $0.id == targetID }))) ?? 0) > 0
            else { return MoveResult(stoppedAt: "") }
        }
        var result = MoveResult()
        for entry in strandedServices(inSpace: spaceID, context: context) {
            let serviceID = entry.service.id
            let done: Bool
            switch destination {
            case .global:
                done = RailEdits.makeGlobal(serviceID, context: context)
            case .space(let targetID):
                done = RailEdits.moveMembership(entry.linkID, toSpace: targetID, context: context)
            }
            guard done else {
                AppLogger.dataStore.error("Moving service \(serviceID) out of space \(spaceID) failed")
                result.stoppedAt = entry.service.label
                return result
            }
            result.moved.append(serviceID)
        }
        return result
    }
}
