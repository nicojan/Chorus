import SwiftUI
import SwiftData
#if canImport(AppKit)
import AppKit
#endif
#if canImport(Sparkle)
import Sparkle
#endif

struct SettingsView: View {
    #if canImport(Sparkle)
    let updater: SPUUpdater

    init(updater: SPUUpdater) {
        self.updater = updater
    }
    #else
    init() {}
    #endif

    @Environment(AppState.self) private var appState

    var body: some View {
        // Settings is its own window, which the lock screen doesn't cover.
        // Without this, anyone at the Mac could open it while Chorus is locked
        // and switch the lock off.
        if appState.isLocked {
            ContentUnavailableView {
                Label("Chorus is locked", systemImage: "lock.fill")
            } description: {
                Text("Unlock Chorus to change its settings.")
            } actions: {
                Button("Unlock") { appState.authenticate() }
            }
            .frame(width: 520, height: 460)
        } else {
            settingsTabs
        }
    }

    private var settingsTabs: some View {
        TabView {
            GeneralSettingsView()
                .tabItem {
                    Label("General", systemImage: "gear")
                }

            NotificationSettingsView()
                .tabItem {
                    Label("Notifications", systemImage: "bell")
                }

            PrivacySettingsView()
                .tabItem {
                    Label("Privacy", systemImage: "lock")
                }

            ExtensionsSettingsView()
                .tabItem {
                    Label("Extensions", systemImage: "puzzlepiece.extension")
                }

            aboutTab
                .tabItem {
                    Label("About", systemImage: "info.circle")
                }
        }
        .frame(width: 520, height: 460)
    }

    @ViewBuilder
    private var aboutTab: some View {
        #if canImport(Sparkle)
        AboutSettingsView(updater: updater)
        #else
        AboutSettingsView()
        #endif
    }
}

struct GeneralSettingsView: View {
    @Query private var preferences: [AppPreferences]
    @Environment(\.modelContext) private var modelContext
    @Environment(AppState.self) private var appState
    // Settings is its own scene (`Settings { … }` in ChorusApp), separate from
    // `Window("Chorus", id: "main")`. The recovery sheet is only attached to
    // the main window, so setting `isShowingStoreRecovery` from here alone
    // would attach it behind Settings — or, if the user had closed the main
    // window (the MenuBarExtra keeps the app alive), attach it to nothing at
    // all, latching the flag `true` with no sheet visible. `openWindow(id:)`
    // on a `Window` (a singleton scene, not a `WindowGroup`) brings that
    // existing window to the front rather than creating a duplicate — or
    // reopens it if it was closed — per SwiftUI's `OpenWindowAction` docs:
    // "If the targeted scene is a Window, the system orders it to the front."
    @Environment(\.openWindow) private var openWindow

    /// Window chrome rather than user data, so it sits in defaults instead of
    /// `AppPreferences` — see `ServiceNameVisibility`.
    @AppStorage(ServiceNameVisibility.defaultsKey) private var showServiceNames = true
    /// How big the icons are once the names are off. See `RailIconSize`.
    @AppStorage(RailIconSize.defaultsKey) private var railIconSizeRaw = RailIconSize.standard.rawValue
    /// The same, for the hybrid layout's strip of spaces — see `SpaceStripMetrics`.
    @AppStorage(SpaceStripMetrics.defaultsKey) private var showSpaceNames = true
    @AppStorage(OutsideLinkDefault.defaultsKey) private var linksOpenInChorus = false
    @AppStorage(GlobalPlacement.edgeKey) private var globalEdgeRaw = GlobalEdge.start.rawValue
    @AppStorage(GlobalPlacement.barKey) private var globalBarRaw = GlobalBar.spaces.rawValue
    @AppStorage(WindowGlassStyle.defaultsKey) private var glassStyleRaw = WindowGlassStyle.defaultStyle.rawValue

    private let presenceManager = AppPresenceManager()

    private var prefs: AppPreferences {
        preferences.first ?? AppPreferences()
    }

    /// The rail's names and icon size, set together. See `RailStyle`.
    private var railStyle: Binding<RailStyle> {
        Binding(
            get: {
                RailStyle(
                    showsNames: showServiceNames,
                    iconSize: RailIconSize(rawValue: railIconSizeRaw) ?? .standard
                )
            },
            set: { style in
                let current = RailIconSize(rawValue: railIconSizeRaw) ?? .standard
                railIconSizeRaw = style.iconSize(keeping: current).rawValue
                showServiceNames = style.showsNames
            }
        )
    }

    var body: some View {
        Form {
            Section("Dock & Menu Bar") {
                Picker("Show Chorus in", selection: Binding(
                    get: { prefs.appPresenceMode },
                    set: { mode in
                        ensurePrefs().appPresenceMode = mode
                        presenceManager.apply(mode: mode)
                        save("app presence mode")
                    }
                )) {
                    Text("Dock only").tag(AppPresenceMode.dock)
                    Text("Menu bar only").tag(AppPresenceMode.menuBar)
                    Text("Both").tag(AppPresenceMode.both)
                }

                Toggle("Show badge count on Dock icon", isOn: Binding(
                    get: { prefs.showBadgeCountInDock },
                    set: { value in
                        ensurePrefs().showBadgeCountInDock = value
                        appState.badgeManager.showBadgeCountInDock = value
                        save("badge count in dock")
                    }
                ))
            }

            Section("Appearance") {
                Picker("Appearance", selection: Binding(
                    get: { prefs.appearanceMode },
                    set: { mode in
                        ensurePrefs().appearanceModeRaw = mode.rawValue
                        appState.appearanceMode = mode
                        save("appearance mode")
                        // Re-theme dark-opted-in services for the new appearance.
                        appState.applyEffectiveAppearanceChange()
                    }
                )) {
                    ForEach(AppearanceMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                // Glass needs macOS 26. Below it the window is always the flat
                // grey, so a picker there would change nothing.
                if WindowGlassStyle.isGlassAvailable {
                    Picker("Window glass", selection: Binding(
                        get: { WindowGlassStyle.resolve(glassStyleRaw) },
                        set: { glassStyleRaw = $0.rawValue }
                    )) {
                        ForEach(WindowGlassStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    Text("Glass lets the desktop show through behind the rail and the bars, and Clear lets more of it through than Regular. Pages stay solid. So does the whole window while Reduce Transparency is on.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Picker("Layout", selection: Binding(
                    get: { prefs.railLayout },
                    set: { layout in
                        ensurePrefs().railLayoutRaw = layout.rawValue
                        appState.railLayout = layout
                        FeatureTips.markUsed(.showLayouts)
                        save("rail layout")
                    }
                )) {
                    ForEach(RailLayout.allCases, id: \.self) { layout in
                        Text(layout.displayName).tag(layout)
                    }
                }

                Picker("Global services", selection: Binding(
                    get: {
                        GlobalPlacement(edgeRaw: globalEdgeRaw, barRaw: globalBarRaw)
                            .spot(in: prefs.railLayout)
                    },
                    set: { GlobalPlacement.choose($0) }
                )) {
                    ForEach(GlobalPlacement.pickerChoices(for: prefs.railLayout), id: \.spot) { choice in
                        Text(choice.title).tag(choice.spot)
                    }
                }

                Picker("Service rail", selection: railStyle) {
                    ForEach(RailStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                Text("Icons leave the page more room. Large icons take a little more of it but are easier to find and click, and without names you can hold the pointer over any icon to see its name.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                // Only the layout with a strip of spaces down the left has
                // anything to apply this to, so it appears with that layout
                // rather than sitting inert under the other two.
                if prefs.railLayout == .hybrid {
                    Toggle("Show space names in the strip", isOn: $showSpaceNames)
                    Text("The same, for the strip of spaces down the left. Off, it is a narrow column of emoji.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Web Content") {
                Toggle("Accept cookie banners automatically", isOn: Binding(
                    get: { prefs.autoDismissCookieBanners },
                    set: { value in
                        ensurePrefs().autoDismissCookieBanners = value
                        appState.userScriptManager.autoDismissCookieBanners = value
                        save("cookie banner preference")
                    }
                ))
                Text("This accepts consent pop-ups for you. That includes advertising and tracking cookies, so turn it off to answer each site's banner yourself.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Open outside links in a Chorus window", isOn: $linksOpenInChorus)
                Text("A link to a site no service covers opens here instead of in your browser. A link to a site one of your services covers still switches to it. You can change this for each service when you edit it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Performance") {
                Toggle("Hibernate idle background services", isOn: Binding(
                    get: { prefs.autoHibernateIdleEnabledEffective },
                    set: { value in
                        appState.setAutoHibernateIdleEnabled(value)
                    }
                ))

                if prefs.autoHibernateIdleEnabledEffective {
                    Picker("After", selection: Binding(
                        get: { prefs.autoHibernateIdleMinutesEffective },
                        set: { value in
                            ensurePrefs().autoHibernateIdleMinutes = value
                            appState.autoHibernateIdleMinutes = value
                            save("auto-hibernate interval")
                        }
                    )) {
                        Text("5 minutes").tag(5)
                        Text("10 minutes").tag(10)
                        Text("15 minutes").tag(15)
                        Text("30 minutes").tag(30)
                        Text("1 hour").tag(60)
                    }
                }

                Text("Frees the memory and CPU of a service you haven't opened in a while, releasing its process until you return. Chat apps (Slack, Teams, WhatsApp, and the like) stay live so their notifications still arrive the instant a message lands, even when many services are open. A hibernated service still refreshes its unread badge every few minutes, though that count only climbs until you open it again. Mark any service \"Keep Loaded\" to exempt it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Startup") {
                Toggle("Open at login", isOn: Binding(
                    get: { presenceManager.isLaunchAtLoginEnabled },
                    set: { presenceManager.setLaunchAtLogin($0) }
                ))
            }

            Section("Data") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Restore from a backup")
                        Text("Chorus keeps a copy of your spaces and services before each update.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Restore from a backup…") {
                        openWindow(id: "main")
                        appState.isShowingStoreRecovery = true
                    }
                }
                SetupTransferSection()
            }

            Section("Accessibility") {
                Picker("Default zoom", selection: Binding(
                    get: { prefs.defaultZoomEffective },
                    set: { value in
                        ensurePrefs().defaultZoom = value
                        appState.applyDefaultZoom(value)
                        save("default zoom")
                    }
                )) {
                    ForEach(Self.zoomLevels, id: \.self) { level in
                        Text("\(Int((level * 100).rounded()))%").tag(level)
                    }
                }
                Text("Applies to every service. Zoom a single service with ⌘- / ⌘+ to override this.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private static let zoomLevels: [Double] = [0.8, 0.9, 1.0, 1.1, 1.25, 1.5]

    private func save(_ context: String) {
        modelContext.saveOrRollBack("setting: \(context)")
    }

    private func ensurePrefs() -> AppPreferences {
        // Route creation through the single accessor so two first-time setters
        // (rapid toggles, or toggles across two Settings tabs) can't each insert
        // a duplicate row — a fresh fetch there sees pending inserts, unlike this
        // view's @Query, which refreshes a tick later.
        appState.ensurePreferences()
    }
}

struct NotificationSettingsView: View {
    @Query private var services: [ServiceInstance]
    @Query(sort: \Space.sortOrder) private var spaces: [Space]
    @Environment(\.modelContext) private var modelContext
    @Environment(AppState.self) private var appState

    var body: some View {
        Form {
            Section {
                Toggle("Do Not Disturb", isOn: Binding(
                    get: { appState.doNotDisturb },
                    set: { value in
                        appState.doNotDisturb = value
                        appState.refreshEffectiveDoNotDisturb()
                    }
                ))
                Text("Silences all badge counts and notification banners.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            scheduledDNDSection

            privateNotificationsSection

            Section("Per-Service") {
                if services.isEmpty {
                    Text("No services added yet.")
                        .foregroundStyle(.secondary)
                } else {
                    serviceTable
                    Text("Turning a service off silences its banners and badge — mute is the master switch.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var serviceTable: some View {
        let grouped = NotificationGrouping.grouped(spaces: spaces, services: services)
        return Grid(alignment: .center, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                Text("Service")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .gridColumnAlignment(.leading)
                Text("On").frame(width: 44)
                Text("macOS").frame(width: 52)
                Text("Badge").frame(width: 52)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Divider()

            ForEach(grouped.groups) { group in
                if grouped.showsHeaders {
                    GridRow {
                        Text(headerTitle(group))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                            .gridCellColumns(4)
                    }
                }

                ForEach(group.services) { service in
                    serviceRow(service)
                }
            }
        }
    }

    /// A space's "emoji  name", "Global" for services shown in every space, or
    /// "Ungrouped" for services in no space. The same service can appear under
    /// several space headers; every row binds to the same model object, so
    /// their toggles stay in sync.
    private func headerTitle(_ group: NotificationGrouping.Group) -> String {
        if group.isGlobal { return "🌐  Global" }
        guard let space = group.space else { return "Ungrouped" }
        return "\(space.emoji)  \(space.name)"
    }

    @ViewBuilder
    private func serviceRow(_ service: ServiceInstance) -> some View {
        GridRow {
            Text(service.label)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(1)
                .truncationMode(.tail)

            Toggle("", isOn: enabledBinding(service))
                .labelsHidden()
                .toggleStyle(.checkbox)
                .accessibilityLabel("Notifications for \(service.label)")

            Toggle("", isOn: macOSBinding(service))
                .labelsHidden()
                .toggleStyle(.checkbox)
                .disabled(service.isMuted)
                .accessibilityLabel("macOS notifications for \(service.label)")

            Toggle("", isOn: badgeBinding(service))
                .labelsHidden()
                .toggleStyle(.checkbox)
                .disabled(service.isMuted)
                .accessibilityLabel("Badge count for \(service.label)")
        }
    }

    /// Master switch: on means not muted. Muting silences banners and badge.
    private func enabledBinding(_ service: ServiceInstance) -> Binding<Bool> {
        Binding(
            get: { !service.isMuted },
            set: { enabled in
                service.isMuted = !enabled
                save("toggle mute for \(service.label)")
                appState.refreshBadgeState(for: service.id)
            }
        )
    }

    private func macOSBinding(_ service: ServiceInstance) -> Binding<Bool> {
        Binding(
            get: { service.notifiesOSEffective },
            set: { enabled in
                service.osNotificationsEnabled = enabled
                save("toggle macOS notifications for \(service.label)")
            }
        )
    }

    private func badgeBinding(_ service: ServiceInstance) -> Binding<Bool> {
        Binding(
            get: { service.showBadge },
            set: { enabled in
                service.showBadge = enabled
                save("toggle badge for \(service.label)")
                appState.refreshBadgeState(for: service.id)
            }
        )
    }

    @ViewBuilder
    private var privateNotificationsSection: some View {
        Section("Privacy") {
            Toggle("Hide message text in notifications", isOn: Binding(
                get: { appState.hideNotificationText },
                set: { value in
                    appState.hideNotificationText = value
                    ensurePrefs().hideNotificationText = value
                    save("hide notification text")
                }
            ))
            Text("Banners show only the service name and \"New notification\".")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var scheduledDNDSection: some View {
        Section("Quiet Hours") {
            Toggle("Do Not Disturb on a schedule", isOn: Binding(
                get: { appState.scheduledDNDEnabled },
                set: { value in
                    appState.scheduledDNDEnabled = value
                    let p = ensurePrefs()
                    p.scheduledDNDEnabled = value
                    if value {
                        // Seed the stored window from the current defaults so the
                        // pickers below have values to show.
                        if p.dndStartMinutes == nil { p.dndStartMinutes = appState.dndStartMinutes }
                        if p.dndEndMinutes == nil { p.dndEndMinutes = appState.dndEndMinutes }
                    }
                    appState.refreshEffectiveDoNotDisturb()
                    save("scheduled DND")
                }
            ))

            if appState.scheduledDNDEnabled {
                DatePicker("From", selection: timeBinding(
                    get: { appState.dndStartMinutes },
                    set: { appState.dndStartMinutes = $0; ensurePrefs().dndStartMinutes = $0 }
                ), displayedComponents: .hourAndMinute)

                DatePicker("To", selection: timeBinding(
                    get: { appState.dndEndMinutes },
                    set: { appState.dndEndMinutes = $0; ensurePrefs().dndEndMinutes = $0 }
                ), displayedComponents: .hourAndMinute)
            }

            Text("Silences badges and notification banners during these hours.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Bridges a minutes-since-midnight value to the Date a time-only DatePicker
    /// expects. Re-evaluates effective DND and saves on every change.
    private func timeBinding(get: @escaping () -> Int, set: @escaping (Int) -> Void) -> Binding<Date> {
        Binding(
            get: {
                var comps = DateComponents()
                comps.hour = get() / 60
                comps.minute = get() % 60
                return Calendar.current.date(from: comps) ?? Date()
            },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                set((c.hour ?? 0) * 60 + (c.minute ?? 0))
                appState.refreshEffectiveDoNotDisturb()
                save("quiet hours time")
            }
        )
    }

    private func ensurePrefs() -> AppPreferences {
        // Route creation through the single accessor so two first-time setters
        // (rapid toggles, or toggles across two Settings tabs) can't each insert
        // a duplicate row — a fresh fetch there sees pending inserts, unlike this
        // view's @Query, which refreshes a tick later.
        appState.ensurePreferences()
    }

    private func save(_ context: String) {
        modelContext.saveOrRollBack("setting: \(context)")
    }
}

struct PrivacySettingsView: View {
    @Query private var preferences: [AppPreferences]
    @Environment(\.modelContext) private var modelContext
    @Environment(AppState.self) private var appState

    private var prefs: AppPreferences {
        preferences.first ?? AppPreferences()
    }

    var body: some View {
        Form {
            Section("Service Icons") {
                Toggle("Ask Google for icons Chorus can't find", isOn: Binding(
                    get: { prefs.googleFaviconFallbackEnabledEffective },
                    set: { value in
                        appState.setGoogleFaviconFallbackEnabled(value)
                    }
                ))

                Text("Chorus fetches each service's icon from that service's own site. When a site serves none, this asks Google for one, which tells Google the hostname — including a private or self-hosted one. Off by default; services without an icon show their initial instead.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("App Lock") {
                Toggle("Require Touch ID or password", isOn: Binding(
                    get: { appState.appLockEnabled },
                    set: { value in
                        appState.appLockEnabled = value
                        ensurePrefs().appLockEnabled = value
                        save("app lock enabled")
                    }
                ))

                if appState.appLockEnabled {
                    Toggle("Lock on launch", isOn: Binding(
                        get: { appState.lockOnLaunch },
                        set: { value in
                            appState.lockOnLaunch = value
                            ensurePrefs().lockOnLaunch = value
                            save("lock on launch")
                        }
                    ))
                    Toggle("Lock when the Mac sleeps or the screen locks", isOn: Binding(
                        get: { appState.lockOnSleep },
                        set: { value in
                            appState.lockOnSleep = value
                            ensurePrefs().lockOnSleep = value
                            save("lock on sleep")
                        }
                    ))
                    Picker("Lock after no activity", selection: Binding(
                        get: { appState.lockAfterIdleMinutes },
                        set: { value in
                            appState.lockAfterIdleMinutes = value
                            ensurePrefs().lockAfterIdleMinutes = value
                            save("lock after idle")
                        }
                    )) {
                        Text("Never").tag(0)
                        ForEach([1, 5, 15, 30, 60], id: \.self) { minutes in
                            Text(minutes == 1 ? "1 minute" : "\(minutes) minutes").tag(minutes)
                        }
                    }
                }

                Text("Uses Touch ID, with your login password as a fallback. Lock immediately from the File menu (⇧⌘L).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Content Blocking") {
                Toggle("Block ads and trackers", isOn: Binding(
                    get: { appState.contentBlockingEnabled },
                    set: { appState.setContentBlockingEnabled($0) }
                ))

                Text("Blocks known ad and tracking domains across your services. It won't remove ads a site serves from its own domain, so YouTube and Facebook ads still get through.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Hide annoyances", isOn: Binding(
                    get: { appState.annoyanceBlockingEnabled },
                    set: { appState.setAnnoyanceBlockingEnabled($0) }
                ))

                Text("Hides cookie notices, newsletter pop-ups, floating share bars, and similar clutter. It's more aggressive than ad blocking and can occasionally hide something you wanted, so it's off by default.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Camera & Microphone") {
                Picker("Camera", selection: Binding(
                    get: { appState.defaultCameraPolicy },
                    set: { appState.setDefaultCameraPolicy($0) }
                )) {
                    ForEach(MediaPermissionPolicy.allCases, id: \.self) { policy in
                        Text(policy.displayName).tag(policy)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Microphone", selection: Binding(
                    get: { appState.defaultMicrophonePolicy },
                    set: { appState.setDefaultMicrophonePolicy($0) }
                )) {
                    ForEach(MediaPermissionPolicy.allCases, id: \.self) { policy in
                        Text(policy.displayName).tag(policy)
                    }
                }
                .pickerStyle(.segmented)

                Text("The default for new services. \"Ask\" prompts the first time a service wants your camera or microphone and remembers the answer. Set a single service's own rule in its Edit sheet. Mute every live microphone at once with ⇧⌘M.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func ensurePrefs() -> AppPreferences {
        // Route creation through the single accessor so two first-time setters
        // (rapid toggles, or toggles across two Settings tabs) can't each insert
        // a duplicate row — a fresh fetch there sees pending inserts, unlike this
        // view's @Query, which refreshes a tick later.
        appState.ensurePreferences()
    }

    private func save(_ context: String) {
        modelContext.saveOrRollBack("setting: \(context)")
    }
}

struct AboutSettingsView: View {
    #if canImport(Sparkle)
    let updater: SPUUpdater
    #endif

    #if canImport(Sparkle)
    /// Writes straight through to Sparkle, which persists the choice itself.
    private var automaticChecks: Binding<Bool> {
        Binding(
            get: { updater.automaticallyChecksForUpdates },
            set: { updater.automaticallyChecksForUpdates = $0 }
        )
    }
    #endif

    private let repoURL = URL(string: "https://github.com/nicojan/Chorus")!
    private let licenseURL = URL(string: "https://github.com/nicojan/Chorus/blob/main/LICENSE")!
    private let noticesURL = URL(string: "https://github.com/nicojan/Chorus/blob/main/THIRD_PARTY_NOTICES.md")!
    private let authorURL = URL(string: "https://nicojan.com/")!
    private let blocklistURL = URL(string: "https://github.com/hagezi/dns-blocklists")!
    private let annoyanceListURL = URL(string: "https://easylist.to/")!
    private let darkReaderURL = URL(string: "https://github.com/darkreader/darkreader")!

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    appIcon
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Chorus")
                            .font(.title2)
                            .bold()
                        Text(AppVersion.current)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                #if canImport(Sparkle)
                CheckForUpdatesView(updater: updater)
                Toggle("Automatically check for updates", isOn: automaticChecks)
                Text("The daily check tells the update server your IP address and which version you run, and it is counted there. Turn it off and Chorus asks only when you press the button.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                #endif
            }

            Section {
                Link("GitHub Repository", destination: repoURL)
                Link("MIT License", destination: licenseURL)
                Link("Third-Party Notices", destination: noticesURL)
                // The copies that ship inside the app, for anyone offline or on
                // an older release than GitHub's main branch describes.
                Button("Show License Files in Finder") {
                    if let notices = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md") {
                        NSWorkspace.shared.activateFileViewerSelecting([notices])
                    }
                }
            }

            Section("Content blocking") {
                Text("Ad and tracker blocking uses the HaGezi DNS blocklist. Annoyance hiding uses Fanboy's Annoyance List from EasyList.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Link("HaGezi blocklists (GPL-3.0)", destination: blocklistURL)
                Link("EasyList / Fanboy Annoyance List", destination: annoyanceListURL)
            }

            Section("Dark theme") {
                Text("Per-service dark theming uses Dark Reader.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Link("Dark Reader (MIT)", destination: darkReaderURL)
            }

            Section {
                HStack(spacing: 4) {
                    Text("Built with")
                    Image(systemName: "heart.fill")
                        .foregroundStyle(.pink)
                        .accessibilityHidden(true)
                    Text("by")
                    Link("Nico Jan", destination: authorURL)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var appIcon: some View {
        #if canImport(AppKit)
        if let icon = NSApp.applicationIconImage {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
        }
        #endif
    }
}

/// Formats the app version for display. Kept as a pure helper (fed a bundle's
/// info dictionary) so it can be unit-tested without a running app.
enum AppVersion {
    static func string(from info: [String: Any]?) -> String {
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "Version \(short) (\(build))"
    }

    static var current: String {
        string(from: Bundle.main.infoDictionary)
    }
}

/// Groups services by space for the per-service notifications list. Pure (fed
/// plain arrays) so the ordering and bucketing rules can be unit-tested without
/// a running app or a model container.
///
/// Rules: spaces appear in the caller's order (the view sorts by `sortOrder`);
/// within a space, services follow their link `sortOrder`; a service in several
/// spaces appears under each; services in no space fall into a trailing
/// "Ungrouped" bucket (`space == nil`), sorted by label. Spaces with no
/// services are skipped. When nothing is grouped — no spaces have members —
/// `showsHeaders` is false and a single flat, headerless bucket holds every
/// service, matching the pre-grouping layout.
enum NotificationGrouping {
    struct Group: Identifiable {
        /// The space, or `nil` for the ungrouped / flat bucket.
        let space: Space?
        let services: [ServiceInstance]
        /// True for the group of global services, which has no space either.
        var isGlobal = false

        var id: String { isGlobal ? "global" : (space?.id.uuidString ?? "ungrouped") }
    }

    struct Result {
        let groups: [Group]
        /// False only when no space has members and no service is global, so
        /// the view renders a plain flat list with no space headers.
        let showsHeaders: Bool
    }

    static func grouped(spaces: [Space], services: [ServiceInstance]) -> Result {
        // Globals have no links, so they would land in "Ungrouped". They get
        // their own group, first, as they sit first in the rail.
        let globals = RailItems.orderedGlobals(services.filter(\.isGlobalEffective))
        let globalGroups = globals.isEmpty ? [] : [Group(space: nil, services: globals, isGlobal: true)]

        var spaceGroups: [Group] = []
        for space in spaces {
            let members = space.serviceLinks
                // Skip dangling links (a link whose ServiceInstance is gone).
                // `liveService` covers both shapes that means — cleared by the
                // cascade, or still pointing at a deleted model.
                .filter { $0.modelContext != nil }
                .sorted { $0.sortOrder < $1.sortOrder }
                .compactMap(\.liveService)
            if !members.isEmpty {
                spaceGroups.append(Group(space: space, services: members))
            }
        }

        // No space has members → flat, headerless list of everything.
        guard !spaceGroups.isEmpty || !globalGroups.isEmpty else {
            let flat = services.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
            return Result(groups: [Group(space: nil, services: flat)], showsHeaders: false)
        }

        let ungrouped = services
            .filter { $0.spaceLinks.isEmpty && !$0.isGlobalEffective }
            .sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }

        var groups = globalGroups + spaceGroups
        if !ungrouped.isEmpty {
            groups.append(Group(space: nil, services: ungrouped))
        }
        return Result(groups: groups, showsHeaders: true)
    }
}
