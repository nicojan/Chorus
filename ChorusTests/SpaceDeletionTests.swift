import AppKit
import SwiftUI
import XCTest
import SwiftData
@testable import Chorus

/// Deleting a space while keeping its services: which services would go with
/// it, and moving them to Global or another space first.
@MainActor
final class SpaceDeletionTests: XCTestCase {
    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(versionedSchema: ChorusSchemaVCurrent.self)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [config])
    }

    /// Links `services` into `space` in order. The ends are saved first:
    /// building a link wires the inverses, and a second insert is fatal on
    /// macOS 14.
    private func link(_ services: [ServiceInstance], into space: Space, in ctx: ModelContext) throws {
        for (index, service) in services.enumerated() {
            let link = SpaceServiceLink(sortOrder: index, space: space, service: service)
            if link.modelContext == nil { ctx.insert(link) }
        }
        try ctx.save()
    }

    /// Work holds Gmail, Slack and Drive; Home holds Slack and Notes.
    private func makeFixture(_ ctx: ModelContext) throws -> (work: Space, home: Space, services: [String: ServiceInstance]) {
        let work = Space(name: "Work", emoji: "💼", sortOrder: 0)
        let home = Space(name: "Home", emoji: "🏠", sortOrder: 1)
        let labels = ["Gmail", "Slack", "Drive", "Notes"]
        let services = Dictionary(uniqueKeysWithValues: labels.map { ($0, ServiceInstance(label: $0, url: "https://\($0).example")) })
        ctx.insert(work)
        ctx.insert(home)
        services.values.forEach(ctx.insert)
        try ctx.save()
        try link([services["Gmail"]!, services["Slack"]!, services["Drive"]!], into: work, in: ctx)
        try link([services["Slack"]!, services["Notes"]!], into: home, in: ctx)
        return (work, home, services)
    }

    private func labels(inSpace spaceID: UUID, _ ctx: ModelContext) -> [String] {
        RailEdits.links(inSpace: spaceID, context: ctx)
            .sorted { $0.sortOrder < $1.sortOrder }
            .compactMap { $0.liveService?.label }
    }

    func testStrandedServicesAreTheOnesInNoOtherSpaceInRailOrder() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let fixture = try makeFixture(ctx)
        XCTAssertEqual(SpaceDeletion.strandedServices(inSpace: fixture.work.id, context: ctx).map(\.service.label), ["Gmail", "Drive"])
        XCTAssertEqual(SpaceDeletion.strandedServices(inSpace: fixture.home.id, context: ctx).map(\.service.label), ["Notes"])
    }

    func testMovingToGlobalKeepsTheServicesAndTheirSignIns() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let fixture = try makeFixture(ctx)
        let stores = fixture.services.mapValues(\.dataStoreIdentifier)

        let moved = SpaceDeletion.moveStrandedServices(outOf: fixture.work.id, to: .global, context: ctx)

        XCTAssertEqual(moved, .init(moved: [fixture.services["Gmail"]!.id, fixture.services["Drive"]!.id]))
        XCTAssertEqual(RailEdits.globalServices(in: ctx).map(\.label), ["Gmail", "Drive"], "in the order they had")
        XCTAssertEqual(labels(inSpace: fixture.work.id, ctx), ["Slack"], "a service also in another space stays put")
        XCTAssertEqual(labels(inSpace: fixture.home.id, ctx), ["Slack", "Notes"])
        XCTAssertTrue(SpaceDeletion.strandedServices(inSpace: fixture.work.id, context: ctx).isEmpty, "nothing goes with the space now")
        for service in fixture.services.values {
            XCTAssertEqual(service.dataStoreIdentifier, stores[service.label], "\(service.label) keeps its sign-in")
        }
    }

    func testMovingToAnotherSpaceAppendsThemThere() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let fixture = try makeFixture(ctx)

        let moved = SpaceDeletion.moveStrandedServices(outOf: fixture.work.id, to: .space(fixture.home.id), context: ctx)

        XCTAssertTrue(moved.finished)
        XCTAssertEqual(moved.moved.count, 2)
        XCTAssertEqual(labels(inSpace: fixture.home.id, ctx), ["Slack", "Notes", "Gmail", "Drive"])
        XCTAssertEqual(labels(inSpace: fixture.work.id, ctx), ["Slack"])
        XCTAssertTrue(RailEdits.globalServices(in: ctx).isEmpty)
    }

    func testRefusesTheSpaceItselfOrOneThatIsGone() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let fixture = try makeFixture(ctx)

        XCTAssertFalse(SpaceDeletion.moveStrandedServices(outOf: fixture.work.id, to: .space(fixture.work.id), context: ctx).finished)
        XCTAssertFalse(SpaceDeletion.moveStrandedServices(outOf: fixture.work.id, to: .space(UUID()), context: ctx).finished)
        XCTAssertEqual(labels(inSpace: fixture.work.id, ctx), ["Gmail", "Slack", "Drive"], "nothing moved")
    }

    func testAnEmptySpaceHasNothingToMove() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let empty = Space(name: "Empty", emoji: "📦", sortOrder: 0)
        ctx.insert(empty)
        try ctx.save()
        XCTAssertEqual(SpaceDeletion.moveStrandedServices(outOf: empty.id, to: .global, context: ctx), .init())
    }

    /// With no space at all, a new service goes in the global group, on the
    /// global sign-in.
    func testAddingWithNoSpaceMakesItGlobal() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        let destination = ServiceAdding.Destination(spaceID: nil)
        XCTAssertNil(destination.space)
        XCTAssertEqual(ServiceAdding.store(for: destination), ServiceAdding.globalStore)

        let service = ServiceInstance(label: "Gmail", url: "https://mail.google.com")
        ctx.insert(service)
        XCTAssertTrue(ServiceAdding.place(service, at: destination, context: ctx))
        try ctx.save()
        XCTAssertEqual(RailEdits.globalServices(in: ctx).map(\.id), [service.id])
    }

    /// Spaces and global services are the user's; an orphan is not.
    func testContentCountIgnoresOrphans() throws {
        let container = try makeContainer()
        let ctx = container.mainContext
        ctx.insert(ServiceInstance(label: "Orphan", url: "https://o.example"))
        try ctx.save()
        XCTAssertEqual(AppState.contentCount(ctx), 0)

        let global = ServiceInstance(label: "Global", url: "https://g.example")
        global.isGlobal = true
        ctx.insert(global)
        try ctx.save()
        XCTAssertEqual(AppState.contentCount(ctx), 1)
    }

    // MARK: - The question

    /// macOS shows three buttons of a confirmation dialog at most, plus Cancel,
    /// and drops the rest without a word. With two other spaces that lost both
    /// Delete Services Too and Cancel, in 1.5.39 and 1.5.40.
    func testTheQuestionShowsEveryChoiceAndCancel() async throws {
        for spaceCount in 0...5 {
            let others = (0..<spaceCount).map { (id: UUID(), label: "S\($0)") }
            let shown = try await buttonsShown(choices: SpaceDeletionChoice.choices(hasStranded: true, otherSpaces: others))
            XCTAssertEqual(
                Set(shown),
                Set(["Move to Global", "Delete Services Too", "Cancel"] + others.map { "Move to \($0.label)" }),
                "with \(spaceCount) other spaces"
            )
        }
    }

    func testASpaceWithNothingToKeepAsksOnlyDeleteOrCancel() async throws {
        let shown = try await buttonsShown(choices: SpaceDeletionChoice.choices(hasStranded: false, otherSpaces: [(id: UUID(), label: "S0")]))
        XCTAssertEqual(Set(shown), ["Delete", "Cancel"])
    }

    /// Each answer reaches the store half as the move, or the plain delete, it names.
    func testEachChoiceNamesItsDestination() {
        let home = UUID()
        XCTAssertNil(SpaceDeletionChoice.delete.destination)
        XCTAssertNil(SpaceDeletionChoice.deleteServicesToo.destination)
        XCTAssertEqual(SpaceDeletionChoice.moveToGlobal.destination, .global)
        XCTAssertEqual(SpaceDeletionChoice.moveToSpace(home, label: "Home").destination, .space(home))
    }

    /// Puts the question on screen and reads the buttons off its sheet.
    private func buttonsShown(choices: [SpaceDeletionChoice]) async throws -> [String] {
        let prompt = SpaceDeletionPrompt(id: UUID(), spaceName: "Work", message: "Gmail is in no other space.", choices: choices)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Color.clear.modifier(SpaceDeletionQuestion(prompt: prompt, cancel: {}, answer: { _ in })))
        window.orderFrontRegardless()
        Self.setAccessibilityInUse(true)
        defer {
            Self.setAccessibilityInUse(false)
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.orderOut(nil)
        }
        for _ in 0..<50 where window.attachedSheet == nil { try await Task.sleep(for: .milliseconds(100)) }
        let sheet = try XCTUnwrap(window.attachedSheet, "the question never came up")
        try await Task.sleep(for: .milliseconds(500))
        return Self.buttonLabels(in: sheet)
    }

    /// SwiftUI builds its accessibility tree only once something asks for one,
    /// as VoiceOver does.
    private static func setAccessibilityInUse(_ inUse: Bool) {
        NSApp.perform(Selector(("accessibilitySetValue:forAttribute:")), with: inUse as NSNumber, with: "AXEnhancedUserInterface" as NSString)
    }

    /// The label of every button under `element`, read through accessibility so
    /// AppKit and SwiftUI buttons both count. Through selectors, because
    /// SwiftUI's nodes answer them without conforming to the protocol.
    private static func buttonLabels(in element: Any) -> [String] {
        guard let element = element as? NSObject else { return [] }
        func read(_ name: String) -> Any? {
            let selector = Selector((name))
            return element.responds(to: selector) ? element.perform(selector)?.takeUnretainedValue() : nil
        }
        if read("accessibilityRole") as? String == NSAccessibility.Role.button.rawValue {
            let texts = [read("accessibilityLabel"), read("accessibilityTitle")].compactMap { $0 as? String }
            return texts.first { !$0.isEmpty }.map { [$0] } ?? []
        }
        return (read("accessibilityChildren") as? [Any] ?? []).flatMap(buttonLabels)
    }
}
