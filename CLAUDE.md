# Chorus — project instructions

Native macOS app: a WKWebView multi-service browser (a Rambox/Franz alternative),
SwiftUI + SwiftData. Distributed directly — Developer ID-signed, notarized DMG
with Sparkle auto-updates. Not sandboxed, not on the App Store.

## Public-facing writing

Everything a user or the public reads — `README.md`, GitHub release notes, the
appcast and any website copy, in-app strings and error messages,
`release/DISTRIBUTION.md`, and every other doc in this public repo — must meet
two standards:

1. **Pass the mcp-humanizer check.** Draft the text, run `humanizer_check_text`
   on it, fix every finding, and re-run until `prohibitions_clear` is true. Then
   self-attest the manual-review items. Reading the rules alone leaves about half
   the problems in place — the check-then-fix loop is what does the work.

2. **Follow George Orwell's six rules** (from *Politics and the English
   Language*):
   1. Never use a metaphor, simile, or other figure of speech you are used to
      seeing in print.
   2. Never use a long word where a short one will do.
   3. If it is possible to cut a word out, always cut it out.
   4. Never use the passive where you can use the active.
   5. Never use a foreign phrase, a scientific word, or a jargon word if you can
      think of an everyday English equivalent.
   6. Break any of these rules sooner than say anything outright barbarous.

Write plain, direct, active, concrete prose. No marketing gloss, no AI tells.

## Build & test

- Test: `xcodebuild test -project Chorus.xcodeproj -scheme Chorus -destination 'platform=macOS'`
- The project is generated from `project.yml` via XcodeGen. When you change build
  settings (for example a version bump), edit both `project.yml` and the
  `.pbxproj` so a later `xcodegen generate` stays consistent.
- `xcodegen generate` reproduces the checked-in `.pbxproj` byte for byte, so add a new `.swift` file and run it; commit the regenerated project. To ship a file that is not under `Chorus/`, add a `sources:` entry with `buildPhase: resources`. A target-level `resources:` key is not XcodeGen's, and it ignores it silently. The installed XcodeGen also adds `buildArchitectures = "Automatic"` to `Chorus.xcscheme`; revert that file unless you meant to change the scheme. Run it only from a folder named `Chorus`: it names the package's folder reference after the folder it runs in, so a worktree at `../Chorus-release` writes "Chorus-release" into the project file. Put worktrees at `../wt-<name>/Chorus`.
- The minimum is macOS 15 and the code needs Xcode 26. Guard a macOS 26 symbol, such as `NSGlassEffectView` or `.glassEffect`, with `#available(macOS 26, *)`. A stored property holds it as a plain `NSView`, since it cannot name a type the deployment target lacks.
- **Do not run the tests while a Debug Chorus is open.** They start a second copy on the same `Chorus-debug` data. Quit the Debug app first, or use `xcodebuild build-for-testing` and let CI run the suite. A test host can outlive its run. It shows up as a Debug Chorus whose parent is gone, launched with `-NSTreatUnknownArgumentsAsOpen NO`, and the next run then reports TEST FAILED with no failing test. Check with `pgrep -f "Debug/Chorus.app"` before each run and quit any copy you find.
- **Run CI after every commit on a branch, not only before merging.** CI runs on macOS 15 and 26, and SwiftData acts differently on each (see below). CI starts by itself only on a pull request or a push to main. To run it on a branch with no PR, start it by hand: `gh workflow run test.yml --ref <branch>`.
- **Keep a SwiftUI `body` modifier chain short.** The macOS 15 runner's compiler gave up type-checking `ContentView.body` once one more dialog was added, while the dev machine built it fine. Move a dialog or `onChange` group into a `ViewModifier` of its own (see `RailMoveConfirmation`).
- **Never add `-configuration Release` to that test command.** `ChorusTests` is
  app-hosted, and `ChorusApp.init` builds an `AppState`, so every test run
  executes the launch path, including `StoreRepair.applyPendingRestore`, which
  writes files. Under Debug that is harmless — the store resolves to
  `Application Support/Chorus-debug` and the defaults domain to
  `com.nicojan.Chorus.debug`. Under Release it would aim that write at the real
  store and the release defaults domain, and this repo has already lost a real
  user's data to a careless run against live data.

## The engine package boundary

The WebKit layer is a Swift package, `ChorusEngine` (root `Package.swift`, sources in `ChorusEngine/Sources/ChorusEngine`). Another app builds on it, so the boundary runs one way:

- Chorus may import the engine. The engine never imports or names anything from Chorus: `ServiceInstance`, `Space`, `SpaceServiceLink`, `AppState`, `AppPreferences`, SwiftData, `ServiceCatalog` or its entries, or any type under `Chorus/`. It knows a page only as a `WebSurface`.
- Build a `WebSurface` only through `ServiceInstance.webSurface` in `WebViewPool+Services.swift`. Its store is `dataStoreIdentifier`, never the service's id. Checks that need the live model (a deleted service, a Mac app) stay on that side too.
- Engine resources load through `Bundle.module`, never `Bundle.main`. A missing file turns blocking or dark mode off without an error; a missing resource bundle stops the app at launch, which CI's Release build step checks for.
- Make a declaration `public` only when Chorus calls it. Add every public API change to "Engine API changes by release" in `docs/internal/ENGINE.md`; another app pins a Chorus tag with `exact:` and reads that list.
- Keep `Package.swift` at tools version 6.0 unless something needs newer: Stave, the other app on the engine, reads the manifest with its own toolchain.
- **Never take a page out of its window yourself.** Hand it to `WebViewParking.release`. WebKit suspends a page out of a window, and WhatsApp signs out when that cuts off a write; the measurements are in `docs/internal/OPEN-ITEMS.md` under the WhatsApp entry.
- The engine still carries Chorus names that pages and the logs see (`__chorus*` globals, the `com.nicojan.Chorus` logger subsystem, and others listed in `ENGINE.md`). Changing one changes Chorus's behavior; treat it as a feature, not a rename.

## The store path (never go back to the default)

Release builds open `Application Support/Chorus/default.store`, which
`StoreRelocation` moves them to. Never open a store through
`ModelConfiguration(isStoredInMemoryOnly: false)` or any other implicit default.
For an app that is not sandboxed that resolves to
`Application Support/default.store`, a path with no bundle id in it, so every
other non-sandboxed SwiftData app that takes the default opens the very same
file. Whichever app opens it second migrates it to its own model, and Core Data
drops the entities that model does not declare. Chorus shared that file with
Bartender 6 and both apps lost everything, at every launch, until 1.5.18 moved
out. Debug builds sit in `Chorus-debug` for the same reason.

## Sign-in stores are shared (read before removing one)

A service's cookies live in `WKWebsiteDataStore(forIdentifier: service.dataStoreIdentifier)`, and that id is not one per service. The services added to a space share the space's id as their store, the global services share `ServiceAdding.globalStore`, and a service can share another's from Edit Service. So:

- Never remove or clear a store because one service went. Go through `markDataStoreOrphaned`, which refuses a store a live service still uses, and `cleanUpOrphanedDataStores`, which checks again right before each removal.
- Store ids come back. Deleting the last service in a space and adding one there reuses the space's id, and WebKit can keep the old cookies in memory. Any code that puts a service on a store calls `AppState.prepareStore` first, which clears a store nobody uses.
- Existing services were never moved onto a shared store. Do not migrate them: it would sign people out of everything.

## SwiftData schema changes (read before editing any `@Model`)

The store opens through an explicit `VersionedSchema` + `SchemaMigrationPlan`
(`Chorus/Models/Schema/ChorusSchema.swift`), not inferred migration. Any change
to a **stored** property on `ServiceInstance`, `Space`, `SpaceServiceLink`,
`RailDivider` or `AppPreferences` (add, remove, rename, retype) is a new schema
version. Before
editing the live model:

1. Freeze the current shape as a new `ChorusSchemaV…` (copy `ChorusSchemaVCurrent`
   into a namespaced enum with the stored properties as they are now).
2. Make the model change, then bump `ChorusSchemaVCurrent.versionIdentifier`.
3. Add a `MigrationStage` for the step — `.lightweight` for additive-optional
   changes, `.custom` for a reshape/rename.
4. Add a migration test (see `testMigratesFrom1_5_11…`) and update the pinned
   sets in `testCurrentStoredShapeIsPinned`. Changing `AppPreferences` also needs
   its frozen copy updated — `testFrozenAppPreferencesMatchesLiveModel` will go
   red until you do.

That last test fails if you skip these steps — treat it as the reminder, not a
nuisance. A lossless-looking test does not prove the migration race is gone; the
auto-restore safety net (`StoreRepair` + `loadContainer`) stays as defense.

**Before shipping a schema change, migrate a copy of a real store.** Synthetic
fixtures only prove the stages are right about stores the test file wrote.
`testMigratesARealStoreCopy` opens a copy through the plan and prints what came
through; write the directory to `/tmp/chorus-real-store-copy` and run it. Copy
all three files — a store without its `-wal` and `-shm` cannot be opened
read-only. Never point it at the live store: it migrates in place.

## SwiftData behaves differently on macOS 15 and 26

The dev machine is the newest and the most forgiving, so it is the worst place to conclude anything. CI runs the suite on macOS 15 and 26 for this reason; do not delete a job to make a red build green. The rules below came from crashes on 14 and 15. Chorus has needed 15 since 1.5.36, but keep them: they are right on every OS, and nobody has shown 15 is safe without them.

- **`.cascade` is not a promise.** Deleting a `Space` takes its `SpaceServiceLink` rows on 15 and 26; on 14 it left them with `space` nulled. Delete join rows explicitly rather than leaning on the rule.
- **A to-one relationship that a cascade must clear has to be optional.** While `SpaceServiceLink.space` and `.service` were not, macOS 15 trapped with "an appropriate default value is not configured" and deleting a space killed the app for five releases. macOS 26 allowed it, which is why nobody saw it.
- **Do not double-register a model.** Building a join row wires the inverses, so when both ends are in the context the row is already registered and a following `insert` is a second registration (fatal on 14, tolerated on 26). Insert only when `modelContext == nil`, and never `append` to a relationship the initializer already set.
- **Do not wire detached models to each other.** Fabricating a dangling link from never-inserted objects crashed 14 several different ways. Make a real link and null one end instead.

## Releasing

See `release/DISTRIBUTION.md`. In short: the notarized, stapled `Chorus.app` is placed at
the repo root; package a DMG with `hdiutil`, cut a `gh release`, then sign and
regenerate `docs/appcast.xml`.

Every release must also attach an unversioned copy, `Chorus.dmg`, next to `Chorus-X.Y.Z.dmg` (step 6 there). The README's Download button links to `releases/latest/download/Chorus.dmg`, so a release without it serves the previous version.

Every release also needs the Homebrew cask bumped (step 9 there): put the new
version and the stapled DMG's sha256 into `release/homebrew/chorus.rb`, copy it to
`Casks/chorus.rb` in the `nicojan/homebrew-tap` repo, and check it with
`brew style` / `brew livecheck` / `brew audit --cask --online` before pushing both.
Skipping it leaves `brew` users on the old version; Sparkle still updates them, so
it's cosmetic, not a break.

## The two update feeds (never take the old one down)

From 1.5.20 `SUFeedURL` is `https://updates.nicojan.com/chorus/appcast.xml`, a
Cloudflare Worker in `release/appcast-worker` that passes `docs/appcast.xml`
through and counts how many copies check each day. Releasing does not change:
commit the appcast as before and the Worker serves it within five minutes.

**`https://nicojan.github.io/Chorus/appcast.xml` must stay up forever.** Every
build up to 1.5.19 asks it for updates and always will. Taking the Pages site
down, or pointing `/docs` elsewhere, strands those users on the version they
have with no way to tell them.

To see how many people run Chorus, run `release/appcast-worker/stats.sh`. Only
1.5.20 and later report, so the number climbs as people update and that is not
growth. The rest of the caveats are in that folder's README; read them before
quoting a figure.

## Ending a session

When I say I am starting a new session, or ask to wrap up, update the docs first:

1. `docs/internal/OPEN-ITEMS.md`: move anything that shipped or got closed out of
   the open list, and fix any status that has gone stale.
2. `CHANGELOG.md`: add or amend the entry for the work done this session.
3. `.remember/remember.md`: the handoff note. Where things stand, what to pick up
   next, and any gotcha worth carrying over.
4. `CLAUDE.md` and `release/DISTRIBUTION.md`: only when a rule or a release step
   actually changed.

Skip a file when nothing about it changed, and say which ones you skipped.
Public-facing text still goes through the humanizer loop above.

## Text the app shows (English and Traditional Chinese)

Every string a user can read needs a Traditional Chinese (`zh-Hant`, Taiwan terms) translation, and CI fails without one.

- SwiftUI literals (`Text("…")`, `Button("…")`) are found by the compiler. Text typed as `String` is not: wrap it in `String(localized: "…")`, or in the engine `String(localized: "…", bundle: .module)`. Nothing catches a `String` you forget to wrap, or words inside an HTML or script literal (the error page's Try Again button), so check each new one.
- Write whole sentences, one per case. Never build one from "is"/"are", "it"/"them" or a trailing "s". Join names, facts and sentences with `LocalizedText`.
- After adding or changing text, build with `-derivedDataPath build/l10n`, run `python3 scripts/localization.py sync build/l10n`, translate the new entries, then run it again with `check`.
- The app's strings are in `Chorus/Resources/Localizable.xcstrings`, the service list's in `ServiceCatalog.xcstrings`, and the engine's in `Resources/<language>.lproj/Localizable.strings` (the `en` file is written by the script).
- Do not translate text that code compares: catalog categories, `rawValue`s, log text, or the "Personal" and "Work" names that `StoreInventory` uses to tell a fresh store from a real one.
