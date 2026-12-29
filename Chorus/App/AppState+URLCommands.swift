import Foundation
import SwiftData

/// Carries out a `chorus://` link. See `ChorusURL` for the links themselves.
extension AppState {
    /// Selects what the link names. A link that names nothing Chorus can find,
    /// or more than one thing, changes nothing; when it was after a service,
    /// the Quick Switcher opens on its text so you can pick. The caller brings
    /// the window forward either way.
    func open(_ url: URL) {
        guard let command = ChorusURL.command(from: url) else { return }
        let context = modelContainer.mainContext
        switch command {
        case .space(let name):
            let spaces = (try? context.fetch(FetchDescriptor<Space>())) ?? []
            let candidates = spaces.map { ChorusURL.Candidate(id: $0.id, name: $0.name) }
            if case .found(let id) = ChorusURL.match(name, in: candidates) {
                selectedSpaceID = id
            }
        case .service(let name, let spaceName):
            let services = linkServiceCandidates(inSpaceNamed: spaceName, context: context)
            guard case .found(let id) = ChorusURL.match(name, in: services.map(\.candidate)),
                  let service = services.first(where: { $0.candidate.id == id })?.service
            else {
                quickSwitcherQuery = name
                showQuickSwitcher = true
                return
            }
            select(service)
        }
    }

    /// The services a link can name: the global ones and those in a space.
    /// With a space named, only that space's services and the global ones,
    /// which show in every space; a space name that fits no single space
    /// leaves none. Links whose ends are gone are skipped, as the rail skips
    /// them.
    private func linkServiceCandidates(
        inSpaceNamed spaceName: String?,
        context: ModelContext
    ) -> [(candidate: ChorusURL.Candidate, service: ServiceInstance)] {
        let links = ((try? context.fetch(FetchDescriptor<SpaceServiceLink>())) ?? []).compactMap(\.liveEnds)
        var spaceID: UUID?
        if let spaceName {
            let spaces = Dictionary(links.map { ($0.space.id, $0.space.name) }, uniquingKeysWith: { first, _ in first })
            let candidates = spaces.map { ChorusURL.Candidate(id: $0.key, name: $0.value) }
            guard case .found(let id) = ChorusURL.match(spaceName, in: candidates) else { return [] }
            spaceID = id
        }
        let inSpaces = links
            .filter { spaceID == nil || $0.space.id == spaceID }
            .map(\.service)
        return (RailEdits.globalServices(in: context) + inSpaces).map {
            (ChorusURL.Candidate(id: $0.id, name: $0.label), $0)
        }
    }
}
