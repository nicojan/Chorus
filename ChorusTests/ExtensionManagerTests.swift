import XCTest
import WebKit
@testable import Chorus
@testable import ChorusEngine

/// Adding, switching off and removing extensions through the app's manager,
/// against a library in a temporary folder.
@MainActor
final class ExtensionManagerTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: "ext-manager-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeManager() -> ExtensionManager {
        ExtensionManager(
            library: WebExtensionLibrary(directory: root.appending(path: "Library", directoryHint: .isDirectory)),
            storageIdentifier: nil
        )
    }

    private func makeExtensionFolder(permissions: [String] = ["storage"]) throws -> URL {
        let folder = root.appending(path: "ext-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let list = permissions.map { "\"\($0)\"" }.joined(separator: ", ")
        let manifest = #"{"manifest_version": 3, "name": "Probe", "version": "2.1", "permissions": [\#(list)], "action": {}}"#
        try Data(manifest.utf8).write(to: folder.appending(path: "manifest.json"))
        return folder
    }

    func testAddSwitchOffAndRemove() async throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("Web extensions need macOS 15.4") }
        let manager = makeManager()
        XCTAssertFalse(manager.host?.isActive ?? true, "no extensions, no controller on pages")

        let source = try await manager.importPackage(at: makeExtensionFolder(permissions: ["storage", "nativeMessaging"]))
        let summary = try await manager.inspect(source)
        XCTAssertTrue(summary.needsNativeApp)
        let record = await manager.add(source, summary: summary)

        XCTAssertEqual(record.grantedPermissions, ["storage"], "talking to the Mac app is never granted")
        XCTAssertTrue(manager.isRunning(record.id))
        XCTAssertTrue(manager.host?.isActive ?? false)
        XCTAssertTrue(manager.needsRestart, "pages built before the first extension need a restart")
        XCTAssertEqual(makeManager().records.map(\.id), [record.id], "the list is saved")

        await manager.setEnabled(record.id, false)
        XCTAssertFalse(manager.isRunning(record.id))
        XCTAssertEqual(makeManager().records.first?.isEnabled, false)

        guard case .package(let folder) = source else { return XCTFail("expected a package") }
        let packageURL = manager.library.packageURL(folder: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: packageURL.path))
        await manager.remove(record.id)
        XCTAssertTrue(manager.records.isEmpty)
        XCTAssertFalse(manager.isRunning(record.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: packageURL.path), "the copied files go with it")
        XCTAssertTrue(makeManager().records.isEmpty)
    }

    // MARK: - Changes while an extension starts

    /// An extension whose background keeps something in storage, so a removal
    /// has something to delete.
    private func makeStoringExtension() throws -> URL {
        let folder = root.appending(path: "ext-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("""
        {"manifest_version": 3, "name": "Probe", "version": "2.1", "permissions": ["storage"],
         "background": {"service_worker": "bg.js"}, "action": {}}
        """.utf8).write(to: folder.appending(path: "manifest.json"))
        try Data("chrome.storage.local.set({token: 'secret'});".utf8).write(to: folder.appending(path: "bg.js"))
        return folder
    }

    /// Starts an add and returns once WebKit has the extension, with its
    /// background still starting.
    @available(macOS 15.4, *)
    private func beginAdding(to manager: ExtensionManager, host: WebExtensionHost) async throws -> (id: UUID, adding: Task<Void, Never>) {
        let source = try await manager.importPackage(at: makeStoringExtension())
        let summary = try await manager.inspect(source)
        let adding = Task { @MainActor in _ = await manager.add(source, summary: summary) }
        let deadline = Date().addingTimeInterval(5)
        while host.contexts.isEmpty, Date() < deadline { await Task.yield() }
        return (try XCTUnwrap(manager.records.first).id, adding)
    }

    /// Removed while its background starts. The start still counted as under
    /// way, so the load that reaches the stored data was turned down, and the
    /// data stayed on disk with an alert saying so.
    func testRemovedWhileItsBackgroundStarts() async throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("Web extensions need macOS 15.4") }
        let manager = makeManager()
        let host = try XCTUnwrap(manager.host)
        let (id, adding) = try await beginAdding(to: manager, host: host)

        let dataRemoved = await manager.remove(id)
        await adding.value

        XCTAssertTrue(dataRemoved, "the stored data was reached")
        XCTAssertFalse(manager.isRunning(id))
        XCTAssertTrue(manager.records.isEmpty)
        XCTAssertTrue(manager.failures.isEmpty, "\(manager.failures)")
    }

    /// Off and on again while it starts. The second start was turned down as
    /// already under way, and the first had been called off, so the switch
    /// read on with nothing running.
    func testOffAndOnAgainWhileItStartsLeavesItRunning() async throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("Web extensions need macOS 15.4") }
        let manager = makeManager()
        let host = try XCTUnwrap(manager.host)
        let (id, adding) = try await beginAdding(to: manager, host: host)

        await manager.setEnabled(id, false)
        await manager.setEnabled(id, true)
        await adding.value

        XCTAssertTrue(manager.isRunning(id))
        await manager.remove(id)
    }

    /// And off for good: whichever start finishes last, it stays off.
    func testOffOnOffWhileItStartsLeavesItOff() async throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("Web extensions need macOS 15.4") }
        let manager = makeManager()
        let host = try XCTUnwrap(manager.host)
        let (id, adding) = try await beginAdding(to: manager, host: host)

        await manager.setEnabled(id, false)
        let again = Task { @MainActor in await manager.setEnabled(id, true) }
        await Task.yield()
        await manager.setEnabled(id, false)
        await again.value
        await adding.value

        XCTAssertFalse(manager.isRunning(id))
        await manager.remove(id)
    }

    func testDiscardDropsAPackageNobodyAdded() async throws {
        let manager = makeManager()
        let source = try await manager.importPackage(at: makeExtensionFolder())
        guard case .package(let folder) = source else { return XCTFail("expected a package") }
        manager.discard(source)
        XCTAssertFalse(FileManager.default.fileExists(atPath: manager.library.packageURL(folder: folder).path))
    }

    func testAMissingSafariExtensionShowsWhy() async throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("Web extensions need macOS 15.4") }
        let library = WebExtensionLibrary(directory: root.appending(path: "Library", directoryHint: .isDirectory))
        let gone = WebExtensionRecord(
            source: .appExtension(path: root.appending(path: "Gone.app/Contents/PlugIns/Gone.appex").path),
            name: "Gone", grantedPermissions: [], grantedMatchPatterns: []
        )
        try library.saveRecords([gone])
        let manager = ExtensionManager(library: library, storageIdentifier: nil)
        await manager.startEnabled()
        XCTAssertFalse(manager.isRunning(gone.id))
        XCTAssertNotNil(manager.failures[gone.id], "Settings shows why it is not running")
    }

    func testDebugAndReleaseKeepSeparateLists() {
        XCTAssertTrue(ExtensionManager.defaultDirectory.path.contains("Chorus-debug"),
                      "tests run Debug, which must never read the release list")
    }
}
