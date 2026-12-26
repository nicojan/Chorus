import Foundation
import SwiftData

// Explicit, versioned SwiftData schema + migration plan.
//
// Why this exists: Chorus used to open its store with a plain `Schema` and let
// SwiftData infer the migration. Inference is not deterministic — on some
// upgrades the store opened empty without throwing, silently losing data (the
// 1.5.11 → 1.5.12 incident). Pinning each shipped shape as a `VersionedSchema`
// and listing the steps in a `SchemaMigrationPlan` removes the "reconstruct the
// source shape at open time" guesswork: the store is matched to a declared
// version and walked through fixed, pre-declared stages.
//
// Scope (see docs/superpowers/specs/2026-07-24-versioned-schema-migration-plan.md):
// the floor is 1.5.11 — the incident's source version and the oldest shape worth
// covering for a Sparkle-auto-updated app. Every stage since is additive or
// only relaxes a constraint: `ServiceInstance` gained optional fields, and in
// 1.5.19 `SpaceServiceLink.space` and `.service` became optional (see V1.5.13
// below). Each version's comment says what it changed.
//
// Because `ServiceInstance`, `Space`, and `SpaceServiceLink` reference each other
// through relationships, each historical version freezes all three together in
// its own namespace so the relationship graph stays within-version. The
// standalone `AppPreferences` has no relationships; older versions use the
// frozen `ChorusSchemaV1_5_11.AppPreferences`, which
// `testFrozenAppPreferencesMatchesLiveModel` keeps in step.
//
// IMPORTANT — the frozen types below mirror ONLY the stored shape (persisted
// properties + relationships). Computed helpers, static tables, and
// `ServiceCatalog` lookups are deliberately omitted: they do not affect the
// on-disk schema and would only add dependencies. Do not "enrich" them.
//
// Discipline: any change to a `@Model` stored property is a NEW schema version.
// Freeze the prior shape as a new `ChorusSchemaV…`, bump `ChorusSchemaVCurrent`'s
// `versionIdentifier`, and add a `.lightweight` (additive) or `.custom`
// (reshape) stage plus a fixture test. The plan-shape unit test turns "forgot to
// do this" into a red test instead of field data loss.

// Each `versionIdentifier` below is `nonisolated(unsafe)`. `Schema.Version` is
// not marked `Sendable` in the Xcode 16 SDK, so a plain `static let` of one is a
// Swift 6 error there ("may have shared mutable state"); the Xcode 26 SDK marks
// it and accepts the same line. The value is an immutable struct of three
// integers that nothing writes to, so the annotation asserts what is already
// true rather than papering over a race. It is here so the project builds on
// both, which is what lets CI run the suite on macOS 14 as well as 15.

// MARK: - V1.5.11 (floor: before `stayActiveInBackground`)

enum ChorusSchemaV1_5_11: VersionedSchema {
    nonisolated(unsafe) static let versionIdentifier = Schema.Version(1, 5, 11)

    static var models: [any PersistentModel.Type] {
        [ServiceInstance.self, Space.self, SpaceServiceLink.self, AppPreferences.self]
    }  // AppPreferences here is this namespace's frozen copy.

    @Model
    final class ServiceInstance {
        @Attribute(.unique) var id: UUID
        var label: String
        var url: String
        var customIconData: Data?
        var fetchedIconData: Data?
        var faviconFetchedAt: Date?
        var catalogEntryID: String?
        var isMuted: Bool
        var showBadge: Bool
        var neverHibernate: Bool
        var userAgent: String?
        var dataStoreIdentifier: UUID
        var pageZoom: Double?
        var osNotificationsEnabled: Bool?
        var customCSS: String?
        var forceDarkMode: Bool?
        var darkModeRaw: String?
        var cameraPolicyRaw: String?
        var microphonePolicyRaw: String?
        var openExternalLinksInApp: Bool?
        var hasSeenPasskeyNotice: Bool?

        @Relationship(deleteRule: .cascade, inverse: \SpaceServiceLink.service)
        var spaceLinks: [SpaceServiceLink]

        var createdAt: Date
        var lastAccessedAt: Date

        init(id: UUID = UUID(), label: String = "", url: String = "") {
            self.id = id
            self.label = label
            self.url = url
            self.isMuted = false
            self.showBadge = true
            self.neverHibernate = false
            self.dataStoreIdentifier = UUID()
            self.spaceLinks = []
            self.createdAt = Date()
            self.lastAccessedAt = Date()
        }
    }

    @Model
    final class Space {
        @Attribute(.unique) var id: UUID
        var name: String
        var emoji: String
        var sortOrder: Int
        var isMuted: Bool?

        @Relationship(deleteRule: .cascade, inverse: \SpaceServiceLink.space)
        var serviceLinks: [SpaceServiceLink]

        var createdAt: Date

        init(id: UUID = UUID(), name: String = "", emoji: String = "", sortOrder: Int = 0) {
            self.id = id
            self.name = name
            self.emoji = emoji
            self.sortOrder = sortOrder
            self.serviceLinks = []
            self.createdAt = Date()
        }
    }

    @Model
    final class SpaceServiceLink {
        @Attribute(.unique) var id: UUID
        var sortOrder: Int

        @Relationship var space: Space
        @Relationship var service: ServiceInstance

        init(id: UUID = UUID(), sortOrder: Int = 0, space: Space, service: ServiceInstance) {
            self.id = id
            self.sortOrder = sortOrder
            self.space = space
            self.service = service
        }
    }

    // `AppPreferences` has no relationships and is byte-identical from 1.5.11
    // through 1.5.30, so this ONE frozen copy is shared by every version up to
    // and including 1.5.29 (V1.5.12 references it too). V1.5.30 has its own copy. It is frozen rather than
    // pointing at the live `AppPreferences` on purpose: referencing the live type
    // would mean a future field added to app settings silently changes the
    // *declared* 1.5.11/1.5.12 schema, so a real old store would stop matching
    // its version and fall back to inference. Uses the shared top-level
    // `AppPresenceMode` enum (stable). Stored properties only.
    @Model
    final class AppPreferences {
        @Attribute(.unique) var id: UUID
        var appPresenceMode: AppPresenceMode
        var launchAtLogin: Bool
        var globalKeyboardShortcutsEnabled: Bool
        var showBadgeCountInDock: Bool
        var autoDismissCookieBanners: Bool
        var selectedSpaceID: UUID?
        var selectedServiceID: UUID?
        var defaultZoom: Double?
        var scheduledDNDEnabled: Bool?
        var dndStartMinutes: Int?
        var dndEndMinutes: Int?
        var appLockEnabled: Bool?
        var lockOnLaunch: Bool?
        var lockOnSleep: Bool?
        var railLayoutRaw: String?
        var appearanceModeRaw: String?
        var contentBlockingEnabled: Bool?
        var annoyanceBlockingEnabled: Bool?
        var defaultCameraPolicyRaw: String?
        var defaultMicrophonePolicyRaw: String?
        var googleFaviconFallbackEnabled: Bool?
        var autoHibernateIdleEnabled: Bool?
        var autoHibernateIdleMinutes: Int?

        init(id: UUID = UUID()) {
            self.id = id
            self.appPresenceMode = .dock
            self.launchAtLogin = false
            self.globalKeyboardShortcutsEnabled = true
            self.showBadgeCountInDock = true
            self.autoDismissCookieBanners = true
        }
    }
}

// MARK: - V1.5.12 (adds `stayActiveInBackground` — the incident field)

enum ChorusSchemaV1_5_12: VersionedSchema {
    nonisolated(unsafe) static let versionIdentifier = Schema.Version(1, 5, 12)

    // Reuses V1.5.11's frozen AppPreferences (unchanged between these versions);
    // ServiceInstance/Space/SpaceServiceLink are this namespace's own because the
    // relationship triangle must point at THIS version's ServiceInstance.
    static var models: [any PersistentModel.Type] {
        [ServiceInstance.self, Space.self, SpaceServiceLink.self, ChorusSchemaV1_5_11.AppPreferences.self]
    }

    @Model
    final class ServiceInstance {
        @Attribute(.unique) var id: UUID
        var label: String
        var url: String
        var customIconData: Data?
        var fetchedIconData: Data?
        var faviconFetchedAt: Date?
        var catalogEntryID: String?
        var isMuted: Bool
        var showBadge: Bool
        var neverHibernate: Bool
        var userAgent: String?
        var dataStoreIdentifier: UUID
        var pageZoom: Double?
        var osNotificationsEnabled: Bool?
        var customCSS: String?
        var forceDarkMode: Bool?
        var darkModeRaw: String?
        var cameraPolicyRaw: String?
        var microphonePolicyRaw: String?
        var openExternalLinksInApp: Bool?
        var stayActiveInBackground: Bool?
        var hasSeenPasskeyNotice: Bool?

        @Relationship(deleteRule: .cascade, inverse: \SpaceServiceLink.service)
        var spaceLinks: [SpaceServiceLink]

        var createdAt: Date
        var lastAccessedAt: Date

        init(id: UUID = UUID(), label: String = "", url: String = "") {
            self.id = id
            self.label = label
            self.url = url
            self.isMuted = false
            self.showBadge = true
            self.neverHibernate = false
            self.dataStoreIdentifier = UUID()
            self.spaceLinks = []
            self.createdAt = Date()
            self.lastAccessedAt = Date()
        }
    }

    @Model
    final class Space {
        @Attribute(.unique) var id: UUID
        var name: String
        var emoji: String
        var sortOrder: Int
        var isMuted: Bool?

        @Relationship(deleteRule: .cascade, inverse: \SpaceServiceLink.space)
        var serviceLinks: [SpaceServiceLink]

        var createdAt: Date

        init(id: UUID = UUID(), name: String = "", emoji: String = "", sortOrder: Int = 0) {
            self.id = id
            self.name = name
            self.emoji = emoji
            self.sortOrder = sortOrder
            self.serviceLinks = []
            self.createdAt = Date()
        }
    }

    @Model
    final class SpaceServiceLink {
        @Attribute(.unique) var id: UUID
        var sortOrder: Int

        @Relationship var space: Space
        @Relationship var service: ServiceInstance

        init(id: UUID = UUID(), sortOrder: Int = 0, space: Space, service: ServiceInstance) {
            self.id = id
            self.sortOrder = sortOrder
            self.space = space
            self.service = service
        }
    }
}

// MARK: - V1.5.13 (the shape before SpaceServiceLink's ends became optional)
//
// Frozen on 2026-08-29. This is what shipped from 1.5.13 through 1.5.18, and it
// is the last version where `SpaceServiceLink.space` and `.service` are
// non-optional. That non-optionality is the bug: a `.cascade` delete of a Space
// or a ServiceInstance has to clear the link's end of the relationship, and on
// macOS 15 SwiftData traps rather than allow it —
//
//   Cannot remove Chorus.Space from relationship space on
//   Chorus.SpaceServiceLink because an appropriate default value is not
//   configured
//
// — so deleting a space killed the app. macOS 26 permits it, which is how the
// shape survived a dev machine. The current version relaxes both ends.

enum ChorusSchemaV1_5_13: VersionedSchema {
    nonisolated(unsafe) static let versionIdentifier = Schema.Version(1, 5, 13)

    // Reuses V1.5.11's frozen AppPreferences (unchanged since); the triangle is
    // this namespace's own so the relationships point at THIS ServiceInstance.
    static var models: [any PersistentModel.Type] {
        [ServiceInstance.self, Space.self, SpaceServiceLink.self, ChorusSchemaV1_5_11.AppPreferences.self]
    }

    @Model
    final class ServiceInstance {
        @Attribute(.unique) var id: UUID
        var label: String
        var url: String
        var customIconData: Data?
        var fetchedIconData: Data?
        var faviconFetchedAt: Date?
        var catalogEntryID: String?
        var isMuted: Bool
        var showBadge: Bool
        var neverHibernate: Bool
        var userAgent: String?
        var dataStoreIdentifier: UUID
        var pageZoom: Double?
        var osNotificationsEnabled: Bool?
        var customCSS: String?
        var forceDarkMode: Bool?
        var darkModeRaw: String?
        var cameraPolicyRaw: String?
        var microphonePolicyRaw: String?
        var openExternalLinksInApp: Bool?
        var stayActiveInBackground: Bool?
        var hasSeenPasskeyNotice: Bool?
        var hibernationPolicyRaw: String?
        var hibernateAfterMinutes: Int?

        @Relationship(deleteRule: .cascade, inverse: \SpaceServiceLink.service)
        var spaceLinks: [SpaceServiceLink]

        var createdAt: Date
        var lastAccessedAt: Date

        init(id: UUID = UUID(), label: String = "", url: String = "") {
            self.id = id
            self.label = label
            self.url = url
            self.isMuted = false
            self.showBadge = true
            self.neverHibernate = false
            self.dataStoreIdentifier = UUID()
            self.spaceLinks = []
            self.createdAt = Date()
            self.lastAccessedAt = Date()
        }
    }

    @Model
    final class Space {
        @Attribute(.unique) var id: UUID
        var name: String
        var emoji: String
        var sortOrder: Int
        var isMuted: Bool?

        @Relationship(deleteRule: .cascade, inverse: \SpaceServiceLink.space)
        var serviceLinks: [SpaceServiceLink]

        var createdAt: Date

        init(id: UUID = UUID(), name: String = "", emoji: String = "", sortOrder: Int = 0) {
            self.id = id
            self.name = name
            self.emoji = emoji
            self.sortOrder = sortOrder
            self.serviceLinks = []
            self.createdAt = Date()
        }
    }

    @Model
    final class SpaceServiceLink {
        @Attribute(.unique) var id: UUID
        var sortOrder: Int

        @Relationship var space: Space
        @Relationship var service: ServiceInstance

        init(id: UUID = UUID(), sortOrder: Int = 0, space: Space, service: ServiceInstance) {
            self.id = id
            self.sortOrder = sortOrder
            self.space = space
            self.service = service
        }
    }
}

// MARK: - V1.5.19 (the shape before global services and rail dividers)
//
// Frozen on 2026-10-22. This is what shipped from 1.5.19 through 1.5.28: the
// 1.5.13 triangle with `SpaceServiceLink.space` and `.service` made optional.
// The next version adds `ServiceInstance.isGlobal` and `.globalSortOrder`
// and a new `RailDivider` entity, all additive.

enum ChorusSchemaV1_5_19: VersionedSchema {
    nonisolated(unsafe) static let versionIdentifier = Schema.Version(1, 5, 19)

    // Reuses V1.5.11's frozen AppPreferences (unchanged since); the triangle is
    // this namespace's own so the relationships point at THIS ServiceInstance.
    static var models: [any PersistentModel.Type] {
        [ServiceInstance.self, Space.self, SpaceServiceLink.self, ChorusSchemaV1_5_11.AppPreferences.self]
    }

    @Model
    final class ServiceInstance {
        @Attribute(.unique) var id: UUID
        var label: String
        var url: String
        var customIconData: Data?
        var fetchedIconData: Data?
        var faviconFetchedAt: Date?
        var catalogEntryID: String?
        var isMuted: Bool
        var showBadge: Bool
        var neverHibernate: Bool
        var userAgent: String?
        var dataStoreIdentifier: UUID
        var pageZoom: Double?
        var osNotificationsEnabled: Bool?
        var customCSS: String?
        var forceDarkMode: Bool?
        var darkModeRaw: String?
        var cameraPolicyRaw: String?
        var microphonePolicyRaw: String?
        var openExternalLinksInApp: Bool?
        var stayActiveInBackground: Bool?
        var hasSeenPasskeyNotice: Bool?
        var hibernationPolicyRaw: String?
        var hibernateAfterMinutes: Int?

        @Relationship(deleteRule: .cascade, inverse: \SpaceServiceLink.service)
        var spaceLinks: [SpaceServiceLink]

        var createdAt: Date
        var lastAccessedAt: Date

        init(id: UUID = UUID(), label: String = "", url: String = "") {
            self.id = id
            self.label = label
            self.url = url
            self.isMuted = false
            self.showBadge = true
            self.neverHibernate = false
            self.dataStoreIdentifier = UUID()
            self.spaceLinks = []
            self.createdAt = Date()
            self.lastAccessedAt = Date()
        }
    }

    @Model
    final class Space {
        @Attribute(.unique) var id: UUID
        var name: String
        var emoji: String
        var sortOrder: Int
        var isMuted: Bool?

        @Relationship(deleteRule: .cascade, inverse: \SpaceServiceLink.space)
        var serviceLinks: [SpaceServiceLink]

        var createdAt: Date

        init(id: UUID = UUID(), name: String = "", emoji: String = "", sortOrder: Int = 0) {
            self.id = id
            self.name = name
            self.emoji = emoji
            self.sortOrder = sortOrder
            self.serviceLinks = []
            self.createdAt = Date()
        }
    }

    @Model
    final class SpaceServiceLink {
        @Attribute(.unique) var id: UUID
        var sortOrder: Int

        @Relationship var space: Space?
        @Relationship var service: ServiceInstance?

        init(id: UUID = UUID(), sortOrder: Int = 0, space: Space, service: ServiceInstance) {
            self.id = id
            self.sortOrder = sortOrder
            self.space = space
            self.service = service
        }
    }
}

// MARK: - V1.5.29 (the shape before service groups)
//
// Frozen on 2026-10-25. This is what 1.5.29 shipped: the
// 1.5.19 triangle plus `ServiceInstance.isGlobal` and `.globalSortOrder` and
// the `RailDivider` entity. The current version adds `SpaceServiceLink.groupID`
// and a new `ServiceGroup` entity, both additive.

enum ChorusSchemaV1_5_29: VersionedSchema {
    nonisolated(unsafe) static let versionIdentifier = Schema.Version(1, 5, 29)

    // Reuses V1.5.11's frozen AppPreferences (unchanged since); the triangle is
    // this namespace's own so the relationships point at THIS ServiceInstance.
    static var models: [any PersistentModel.Type] {
        [
            ServiceInstance.self, Space.self, SpaceServiceLink.self,
            ChorusSchemaV1_5_11.AppPreferences.self, RailDivider.self,
        ]
    }

    @Model
    final class ServiceInstance {
        @Attribute(.unique) var id: UUID
        var label: String
        var url: String
        var customIconData: Data?
        var fetchedIconData: Data?
        var faviconFetchedAt: Date?
        var catalogEntryID: String?
        var isMuted: Bool
        var showBadge: Bool
        var neverHibernate: Bool
        var userAgent: String?
        var dataStoreIdentifier: UUID
        var pageZoom: Double?
        var osNotificationsEnabled: Bool?
        var customCSS: String?
        var forceDarkMode: Bool?
        var darkModeRaw: String?
        var cameraPolicyRaw: String?
        var microphonePolicyRaw: String?
        var openExternalLinksInApp: Bool?
        var stayActiveInBackground: Bool?
        var hasSeenPasskeyNotice: Bool?
        var hibernationPolicyRaw: String?
        var hibernateAfterMinutes: Int?
        var isGlobal: Bool?
        var globalSortOrder: Int?

        @Relationship(deleteRule: .cascade, inverse: \SpaceServiceLink.service)
        var spaceLinks: [SpaceServiceLink]

        var createdAt: Date
        var lastAccessedAt: Date

        init(id: UUID = UUID(), label: String = "", url: String = "") {
            self.id = id
            self.label = label
            self.url = url
            self.isMuted = false
            self.showBadge = true
            self.neverHibernate = false
            self.dataStoreIdentifier = UUID()
            self.spaceLinks = []
            self.createdAt = Date()
            self.lastAccessedAt = Date()
        }
    }

    @Model
    final class Space {
        @Attribute(.unique) var id: UUID
        var name: String
        var emoji: String
        var sortOrder: Int
        var isMuted: Bool?

        @Relationship(deleteRule: .cascade, inverse: \SpaceServiceLink.space)
        var serviceLinks: [SpaceServiceLink]

        var createdAt: Date

        init(id: UUID = UUID(), name: String = "", emoji: String = "", sortOrder: Int = 0) {
            self.id = id
            self.name = name
            self.emoji = emoji
            self.sortOrder = sortOrder
            self.serviceLinks = []
            self.createdAt = Date()
        }
    }

    @Model
    final class SpaceServiceLink {
        @Attribute(.unique) var id: UUID
        var sortOrder: Int

        @Relationship var space: Space?
        @Relationship var service: ServiceInstance?

        init(id: UUID = UUID(), sortOrder: Int = 0, space: Space, service: ServiceInstance) {
            self.id = id
            self.sortOrder = sortOrder
            self.space = space
            self.service = service
        }
    }

    @Model
    final class RailDivider {
        @Attribute(.unique) var id: UUID
        var kindRaw: String
        var spaceID: UUID?
        var sortOrder: Int
        var createdAt: Date

        init(
            id: UUID = UUID(),
            kindRaw: String,
            spaceID: UUID? = nil,
            sortOrder: Int = 0,
            createdAt: Date = Date()
        ) {
            self.id = id
            self.kindRaw = kindRaw
            self.spaceID = spaceID
            self.sortOrder = sortOrder
            self.createdAt = createdAt
        }
    }
}

// MARK: - V1.5.30 (the shape before custom JavaScript and the two settings)
//
// Frozen on 2026-11-09. This is what 1.5.37 shipped: the 1.5.29 shape plus
// `SpaceServiceLink.groupID` and the `ServiceGroup` entity. The current version
// adds `ServiceInstance.customJS` and `AppPreferences.lockAfterIdleMinutes` and
// `.hideNotificationText`, all optional.

enum ChorusSchemaV1_5_30: VersionedSchema {
    nonisolated(unsafe) static let versionIdentifier = Schema.Version(1, 5, 30)

    // The triangle is this namespace's own so the relationships point at THIS
    // ServiceInstance. AppPreferences is frozen here too, because the live
    // model gains two fields in the next version.
    static var models: [any PersistentModel.Type] {
        [
            ServiceInstance.self, Space.self, SpaceServiceLink.self,
            AppPreferences.self, RailDivider.self, ServiceGroup.self,
        ]
    }

    @Model
    final class ServiceInstance {
        @Attribute(.unique) var id: UUID
        var label: String
        var url: String
        var customIconData: Data?
        var fetchedIconData: Data?
        var faviconFetchedAt: Date?
        var catalogEntryID: String?
        var isMuted: Bool
        var showBadge: Bool
        var neverHibernate: Bool
        var userAgent: String?
        var dataStoreIdentifier: UUID
        var pageZoom: Double?
        var osNotificationsEnabled: Bool?
        var customCSS: String?
        var forceDarkMode: Bool?
        var darkModeRaw: String?
        var cameraPolicyRaw: String?
        var microphonePolicyRaw: String?
        var openExternalLinksInApp: Bool?
        var stayActiveInBackground: Bool?
        var hasSeenPasskeyNotice: Bool?
        var hibernationPolicyRaw: String?
        var hibernateAfterMinutes: Int?
        var isGlobal: Bool?
        var globalSortOrder: Int?

        @Relationship(deleteRule: .cascade, inverse: \SpaceServiceLink.service)
        var spaceLinks: [SpaceServiceLink]

        var createdAt: Date
        var lastAccessedAt: Date

        init(id: UUID = UUID(), label: String = "", url: String = "") {
            self.id = id
            self.label = label
            self.url = url
            self.isMuted = false
            self.showBadge = true
            self.neverHibernate = false
            self.dataStoreIdentifier = UUID()
            self.spaceLinks = []
            self.createdAt = Date()
            self.lastAccessedAt = Date()
        }
    }

    @Model
    final class Space {
        @Attribute(.unique) var id: UUID
        var name: String
        var emoji: String
        var sortOrder: Int
        var isMuted: Bool?

        @Relationship(deleteRule: .cascade, inverse: \SpaceServiceLink.space)
        var serviceLinks: [SpaceServiceLink]

        var createdAt: Date

        init(id: UUID = UUID(), name: String = "", emoji: String = "", sortOrder: Int = 0) {
            self.id = id
            self.name = name
            self.emoji = emoji
            self.sortOrder = sortOrder
            self.serviceLinks = []
            self.createdAt = Date()
        }
    }

    @Model
    final class SpaceServiceLink {
        @Attribute(.unique) var id: UUID
        var sortOrder: Int
        var groupID: UUID?

        @Relationship var space: Space?
        @Relationship var service: ServiceInstance?

        init(id: UUID = UUID(), sortOrder: Int = 0, space: Space, service: ServiceInstance) {
            self.id = id
            self.sortOrder = sortOrder
            self.space = space
            self.service = service
        }
    }

    @Model
    final class RailDivider {
        @Attribute(.unique) var id: UUID
        var kindRaw: String
        var spaceID: UUID?
        var sortOrder: Int
        var createdAt: Date

        init(
            id: UUID = UUID(),
            kindRaw: String,
            spaceID: UUID? = nil,
            sortOrder: Int = 0,
            createdAt: Date = Date()
        ) {
            self.id = id
            self.kindRaw = kindRaw
            self.spaceID = spaceID
            self.sortOrder = sortOrder
            self.createdAt = createdAt
        }
    }

    @Model
    final class ServiceGroup {
        @Attribute(.unique) var id: UUID
        var spaceID: UUID
        var name: String?
        var createdAt: Date

        init(id: UUID = UUID(), spaceID: UUID, name: String? = nil, createdAt: Date = Date()) {
            self.id = id
            self.spaceID = spaceID
            self.name = name
            self.createdAt = createdAt
        }
    }

    // Frozen copy of the live AppPreferences as 1.5.37 shipped it. Same stored
    // attributes as `ChorusSchemaV1_5_11.AppPreferences`.
    @Model
    final class AppPreferences {
        @Attribute(.unique) var id: UUID
        var appPresenceMode: AppPresenceMode
        var launchAtLogin: Bool
        var globalKeyboardShortcutsEnabled: Bool
        var showBadgeCountInDock: Bool
        var autoDismissCookieBanners: Bool
        var selectedSpaceID: UUID?
        var selectedServiceID: UUID?
        var defaultZoom: Double?
        var scheduledDNDEnabled: Bool?
        var dndStartMinutes: Int?
        var dndEndMinutes: Int?
        var appLockEnabled: Bool?
        var lockOnLaunch: Bool?
        var lockOnSleep: Bool?
        var railLayoutRaw: String?
        var appearanceModeRaw: String?
        var contentBlockingEnabled: Bool?
        var annoyanceBlockingEnabled: Bool?
        var defaultCameraPolicyRaw: String?
        var defaultMicrophonePolicyRaw: String?
        var googleFaviconFallbackEnabled: Bool?
        var autoHibernateIdleEnabled: Bool?
        var autoHibernateIdleMinutes: Int?

        init(id: UUID = UUID()) {
            self.id = id
            self.appPresenceMode = .dock
            self.launchAtLogin = false
            self.globalKeyboardShortcutsEnabled = true
            self.showBadgeCountInDock = true
            self.autoDismissCookieBanners = true
        }
    }
}

// MARK: - V1.5.38 (the shape before the location permission)
//
// Frozen on 2026-12-26. This is what 1.5.38 to 1.5.44 shipped: the 1.5.30 shape
// plus `ServiceInstance.customJS` and `AppPreferences.lockAfterIdleMinutes` and
// `.hideNotificationText`. The current version adds
// `ServiceInstance.locationPolicyRaw`, optional.

enum ChorusSchemaV1_5_38: VersionedSchema {
    nonisolated(unsafe) static let versionIdentifier = Schema.Version(1, 5, 38)

    // The triangle is this namespace's own so the relationships point at THIS
    // ServiceInstance. AppPreferences is frozen here too, so a later settings
    // field cannot change this version.
    static var models: [any PersistentModel.Type] {
        [
            ServiceInstance.self, Space.self, SpaceServiceLink.self,
            AppPreferences.self, RailDivider.self, ServiceGroup.self,
        ]
    }

    @Model
    final class ServiceInstance {
        @Attribute(.unique) var id: UUID
        var label: String
        var url: String
        var customIconData: Data?
        var fetchedIconData: Data?
        var faviconFetchedAt: Date?
        var catalogEntryID: String?
        var isMuted: Bool
        var showBadge: Bool
        var neverHibernate: Bool
        var userAgent: String?
        var dataStoreIdentifier: UUID
        var pageZoom: Double?
        var osNotificationsEnabled: Bool?
        var customCSS: String?
        var forceDarkMode: Bool?
        var darkModeRaw: String?
        var cameraPolicyRaw: String?
        var microphonePolicyRaw: String?
        var openExternalLinksInApp: Bool?
        var stayActiveInBackground: Bool?
        var hasSeenPasskeyNotice: Bool?
        var hibernationPolicyRaw: String?
        var hibernateAfterMinutes: Int?
        var isGlobal: Bool?
        var globalSortOrder: Int?
        var customJS: String?

        @Relationship(deleteRule: .cascade, inverse: \SpaceServiceLink.service)
        var spaceLinks: [SpaceServiceLink]

        var createdAt: Date
        var lastAccessedAt: Date

        init(id: UUID = UUID(), label: String = "", url: String = "") {
            self.id = id
            self.label = label
            self.url = url
            self.isMuted = false
            self.showBadge = true
            self.neverHibernate = false
            self.dataStoreIdentifier = UUID()
            self.spaceLinks = []
            self.createdAt = Date()
            self.lastAccessedAt = Date()
        }
    }

    @Model
    final class Space {
        @Attribute(.unique) var id: UUID
        var name: String
        var emoji: String
        var sortOrder: Int
        var isMuted: Bool?

        @Relationship(deleteRule: .cascade, inverse: \SpaceServiceLink.space)
        var serviceLinks: [SpaceServiceLink]

        var createdAt: Date

        init(id: UUID = UUID(), name: String = "", emoji: String = "", sortOrder: Int = 0) {
            self.id = id
            self.name = name
            self.emoji = emoji
            self.sortOrder = sortOrder
            self.serviceLinks = []
            self.createdAt = Date()
        }
    }

    @Model
    final class SpaceServiceLink {
        @Attribute(.unique) var id: UUID
        var sortOrder: Int
        var groupID: UUID?

        @Relationship var space: Space?
        @Relationship var service: ServiceInstance?

        init(id: UUID = UUID(), sortOrder: Int = 0, space: Space, service: ServiceInstance) {
            self.id = id
            self.sortOrder = sortOrder
            self.space = space
            self.service = service
        }
    }

    @Model
    final class RailDivider {
        @Attribute(.unique) var id: UUID
        var kindRaw: String
        var spaceID: UUID?
        var sortOrder: Int
        var createdAt: Date

        init(
            id: UUID = UUID(),
            kindRaw: String,
            spaceID: UUID? = nil,
            sortOrder: Int = 0,
            createdAt: Date = Date()
        ) {
            self.id = id
            self.kindRaw = kindRaw
            self.spaceID = spaceID
            self.sortOrder = sortOrder
            self.createdAt = createdAt
        }
    }

    @Model
    final class ServiceGroup {
        @Attribute(.unique) var id: UUID
        var spaceID: UUID
        var name: String?
        var createdAt: Date

        init(id: UUID = UUID(), spaceID: UUID, name: String? = nil, createdAt: Date = Date()) {
            self.id = id
            self.spaceID = spaceID
            self.name = name
            self.createdAt = createdAt
        }
    }

    // Frozen copy of the live AppPreferences as 1.5.44 shipped it.
    @Model
    final class AppPreferences {
        @Attribute(.unique) var id: UUID
        var appPresenceMode: AppPresenceMode
        var launchAtLogin: Bool
        var globalKeyboardShortcutsEnabled: Bool
        var showBadgeCountInDock: Bool
        var autoDismissCookieBanners: Bool
        var selectedSpaceID: UUID?
        var selectedServiceID: UUID?
        var defaultZoom: Double?
        var scheduledDNDEnabled: Bool?
        var dndStartMinutes: Int?
        var dndEndMinutes: Int?
        var appLockEnabled: Bool?
        var lockOnLaunch: Bool?
        var lockOnSleep: Bool?
        var railLayoutRaw: String?
        var appearanceModeRaw: String?
        var contentBlockingEnabled: Bool?
        var annoyanceBlockingEnabled: Bool?
        var defaultCameraPolicyRaw: String?
        var defaultMicrophonePolicyRaw: String?
        var googleFaviconFallbackEnabled: Bool?
        var autoHibernateIdleEnabled: Bool?
        var autoHibernateIdleMinutes: Int?
        var lockAfterIdleMinutes: Int?
        var hideNotificationText: Bool?

        init(id: UUID = UUID()) {
            self.id = id
            self.appPresenceMode = .dock
            self.launchAtLogin = false
            self.globalKeyboardShortcutsEnabled = true
            self.showBadgeCountInDock = true
            self.autoDismissCookieBanners = true
        }
    }
}

// MARK: - Current (1.5.45: location permission per service)
//
// Reuses the live top-level model types — today's model files are the single
// source of truth for the shipping shape. When a stored property changes, freeze
// THIS shape into a new `ChorusSchemaV…` before editing the live models, then
// bump the identifier here.

enum ChorusSchemaVCurrent: VersionedSchema {
    // NOTE: `versionIdentifier` is a schema-SHAPE label, not the app's marketing
    // version. Bump it only when the stored shape changes — and to a value not
    // already used by a different shape (do not blindly mint the next marketing
    // number). (1,5,38) now belongs to the frozen `ChorusSchemaV1_5_38`; this
    // one is (1,5,45) because `ServiceInstance.locationPolicyRaw` first ships
    // there.
    nonisolated(unsafe) static let versionIdentifier = Schema.Version(1, 5, 45)

    static var models: [any PersistentModel.Type] {
        [
            ServiceInstance.self, Space.self, SpaceServiceLink.self, AppPreferences.self, RailDivider.self,
            ServiceGroup.self,
        ]
    }
}

// MARK: - Migration plan

enum ChorusMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [
            ChorusSchemaV1_5_11.self, ChorusSchemaV1_5_12.self, ChorusSchemaV1_5_13.self,
            ChorusSchemaV1_5_19.self, ChorusSchemaV1_5_29.self, ChorusSchemaV1_5_30.self,
            ChorusSchemaV1_5_38.self, ChorusSchemaVCurrent.self,
        ]
    }

    static var stages: [MigrationStage] {
        [
            // 1.5.11 → 1.5.12: adds ServiceInstance.stayActiveInBackground (optional).
            .lightweight(fromVersion: ChorusSchemaV1_5_11.self, toVersion: ChorusSchemaV1_5_12.self),
            // 1.5.12 → 1.5.13: adds ServiceInstance.hibernationPolicyRaw + hibernateAfterMinutes (optional).
            .lightweight(fromVersion: ChorusSchemaV1_5_12.self, toVersion: ChorusSchemaV1_5_13.self),
            // 1.5.13 → 1.5.19: relaxes SpaceServiceLink.space and .service to
            // optional. Lightweight because it only drops a constraint: every
            // existing row already has both ends set, so nothing has to be
            // rewritten and no row can fail to satisfy the looser shape.
            .lightweight(fromVersion: ChorusSchemaV1_5_13.self, toVersion: ChorusSchemaV1_5_19.self),
            // 1.5.19 → 1.5.29: adds ServiceInstance.isGlobal and
            // .globalSortOrder (both optional, nil on every existing row) and a
            // new RailDivider entity that starts empty. Nothing existing is
            // reshaped.
            .lightweight(fromVersion: ChorusSchemaV1_5_19.self, toVersion: ChorusSchemaV1_5_29.self),
            // 1.5.29 → 1.5.30: adds SpaceServiceLink.groupID (optional, nil on
            // every existing row) and a new ServiceGroup entity that starts
            // empty. Nothing existing is reshaped.
            .lightweight(fromVersion: ChorusSchemaV1_5_29.self, toVersion: ChorusSchemaV1_5_30.self),
            // 1.5.30 → 1.5.38: adds ServiceInstance.customJS and
            // AppPreferences.lockAfterIdleMinutes and .hideNotificationText (all
            // optional, nil on every existing row). Nothing existing is reshaped.
            .lightweight(fromVersion: ChorusSchemaV1_5_30.self, toVersion: ChorusSchemaV1_5_38.self),
            // 1.5.38 → current: adds ServiceInstance.locationPolicyRaw
            // (optional, nil on every existing row). Nothing existing is reshaped.
            .lightweight(fromVersion: ChorusSchemaV1_5_38.self, toVersion: ChorusSchemaVCurrent.self),
        ]
    }
}
