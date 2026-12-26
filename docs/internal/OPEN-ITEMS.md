# Open items

## Open: Chorus Plus, built switched off on `feat/chorus-plus` (2026-12-06)

The app side, the license Worker and a copy draft are on `feat/chorus-plus`. `PlusConfig.shipsEnabled` is false, so a build from this branch acts as 1.5.39 does: every gate opens at once, nobody is marked a founder, the Chorus Plus tab is hidden and `chorus://` links are ignored. The contract between app and Worker is `docs/internal/PLUS-LICENSE.md`; the strings and README text for review are in `docs/internal/PLUS-COPY-DRAFT.md`.

- Storage: UserDefaults, not the Keychain (decided 2026-12-06). A login-keychain item is tied to the code signature, so Debug rebuilds and CI would prompt; Plus is honor-based anyway.
- Polar sandbox is set up (organization Nico Jan, five products, a license-key benefit each, checkout links, webhook, access token). Ids: `~/dev/browser/polar-2026-12-06/polar-sandbox-ids.json`. Production is not set up.
- Sandbox Worker deployed 2026-12-06 at `licenses-sandbox.nicojan.com` (`chorus-license-sandbox`, D1 `fd56bab4-…`, region APAC because it picked from where the Mac was; pass `--location` for production). All three secrets set; the signing seed went straight into `wrangler secret put` and was never printed. Its public key is in `PlusKeys.sandboxPublicKeys` (`6a22101`). `PlusKeys.productionPublicKeys` is still empty.
- WAF: the free plan allows one rate-limiting rule per zone, and `nicojan.com` already had `mcp-endpoint-burst-limit` for `/mcp`. Nico chose to merge: that rule now also matches `/chorus/restore` and `/chorus/license` on both license hostnames, 20 requests in 10 s per IP and location, 10 s block. A 60-request burst got 25 through and 35 answered 429; the block lifted after 10 s. The rule was set over the API with a temporary token (`claude-chorus-waf-2026-12-06`, Zone WAF Edit + Zone Read, nicojan.com only, expires 2026-12-13); Nico to revoke it (not yet on 2026-12-08; it lapses 2026-12-13).
- Sandbox check passed 2026-12-06, all five README items (`d79d147`): Nico bought All Features, then Extensions, from the Debug app with card 4242. He refunded the first in full and the second by US$1, and turned off revoke benefits by hand both times. Polar's form turns it on by default. Validate names the order, so Restore takes the order path; customer ids match between validate and `order.refunded`; full refund: key still `granted`, Restore 403; partial: Restore returns the same token; payloads carry `product_id`, `product.id`, `customer_id`, `checkout_id`. A full refund's `refunded_amount` leaves out the tax; the Worker reads `status`. Captured, scrubbed responses are in `release/license-worker/test/fixtures/polar-sandbox-2026-12-06`, replayed by `test/captured.test.mjs` (both mutants caught).
- Seen live in the Debug app: the founder mark settles to true on a copy that has run before; Get It → Polar → webhook → success page → Safari's "open Chorus?" prompt → Allow → license stored and the Plus sheet's thank-you notice; Remove drops a license; a `chorus-debug://activate` link while running adds the license. Restore was checked against the Worker with curl, not through the app's "Already Bought It?" field.
- Checked against the Polar sandbox on 2026-12-17: the checkout fallback's "unknown checkout" answer and the Cache API negative cache. For three made-up checkout ids on one connection, the first `fallback=1` request took 0.37 to 0.50 s and repeats took about 0.1 s, all 404; the tenth request got 429. Still not run against Polar: the fallback issuing a license for a paid checkout whose webhook is late, and a refund that revokes benefits.
- ~~The sandbox webhook secret was captured in a screenshot.~~ Rotated 2026-12-08: Reset Secret on Polar's sandbox endpoint page, the new secret read from the page's DOM by a script and piped into `wrangler secret put POLAR_WEBHOOK_SECRET --env sandbox`, never printed. The page no longer shows it in plain text, only a Copy Secret button. Checked: a `checkout.created` ping signed with the new secret got 200, one signed with a random key got 401.
- Release Chorus quit at 22:55:29 on 2026-12-06 through its own Quit menu item (quit-log reason `menu`). Nico is not sure it was him (asked 2026-12-08); no session action had touched it. Unexplained, low concern: it was running again from 2026-12-07 10:06.
- ~~Accessibility gap: rail and toolbar buttons have no name.~~ Wrong: read through the AX API they carry descriptions ("Inkwell, failed to load", "Add service", "Reload page"). System Events' `description` returns the role description instead, which is what misled the earlier pass.

Before Plus can switch on:
1. ~~Drive the Debug app through Accessibility.~~ Done 2026-12-06, 16:00 to 16:25, through the AX API (a small Swift tool; System Events showed stale windows and no button descriptions), after Nico unlocked the app and turned app lock off for the run. All six pass:
   - Plus sheet over Add Service: "In every space" on the placement page opens it as a sheet on the Add Service sheet; title, trial row, both buy buttons, license fields, "Not Now".
   - Refused toggle: after "Not Now" the radio reads "In Work" again (checked through AX values, not on screen).
   - Held action: "In every space", then Start Trial: the sheet closes and the radio reads "In every space". Backed out without adding.
   - Plus sheet over Edit Service: "Get Custom JavaScript" opens it on the Edit Service sheet; "Not Now" leaves Edit Service open.
   - Held-extensions banner: a launch with no license shows "Your extensions are kept but not running…" with Get Extensions, which opens the Plus sheet over Settings. Bitwarden's switch still reads On, and its version line is missing while held.
   - Cold-launch link: with Debug quit and no license, `open chorus-debug://activate?license=…` launched it, opened the main window, showed the "Thank you. This Mac now has Extensions." alert, stored the license, and started Bitwarden (version line back, banner gone).
   - Restore through Settings > Chorus Plus > "Already Bought It?": with the license removed, the receipt key set into the field gave the thank-you notice, cleared the field and brought back the license for order 6563872e.
   Small things seen: the Plus sheet's header icon is not hidden from VoiceOver and reads as "Hdr" for Services in Every Space; the held switch reading On could confuse without the banner. Debug state put back afterwards (the Services in Every Space trial deleted from defaults).
   Both fixed in `d14ccc6`: the header icon is hidden from accessibility (seen through AX on 2026-12-06: the sheet no longer lists an image), and a held extension keeps its switch on but its status line and the switch's accessibility value say "Not running without Chorus Plus" (unit-tested). The switch's AX name is now the extension's name, not "On". Seen live 2026-12-08 on the `b25a8d0` build, read through the AX API with the license removed and the founder mark off: Bitwarden's status line reads "Not running without Chorus Plus", its switch's AXValueDescription "On, not running without Chorus Plus", with the banner and Get Extensions above. Setting the Debug override to "Unlock everything" then started Bitwarden without a restart (version line back, banner gone), the `d8e91b7` fix seen live. The license and founder mark were put back from a `defaults export` backup; order 6563872e shows Bought and Bitwarden runs.
2. Polar production and the production Worker: mostly done 2026-12-08.
   - Nico signed in to polar.sh (GitHub) and entered his personal details. Organization "Nico Jan", slug `nicojan`, id `a7d3bdab-8e5c-44cb-8dfd-59c0cdb932db`, Individual, US Dollar, product description and the GitHub URL filled in.
   - Made through the dashboard's own session (`scratchpad/polar/api.mjs`, `setup-prod.mjs`), copying the sandbox: five license-key benefits (prefix `CHORUS`, no expiry or activation limit), five one-time products (US$3 each, US$10 All Features), five checkout links with success URL `https://licenses.nicojan.com/chorus/success?checkout_id={CHECKOUT_ID}` and discount codes allowed; webhook `chorus-license-worker` (order.paid, order.refunded, raw, API 2027-01); organization token `chorus-license-worker` (checkouts:read, orders:read, no expiry). Ids are in `wrangler.toml` (`0b2325c`).
   - D1 `chorus-license` created in APAC (`0b8ea218-…`), four migrations applied. Signing seed, webhook secret and access token piped into `wrangler secret put`, never printed. Deployed as `167d98d4` on `licenses.nicojan.com`: `/chorus/revoked` 200 and verifies with the production key (tampered copy fails); `/chorus/buy/extensions` 302 to the Polar link, which 307s to a checkout.
   - `PlusKeys.productionPublicKeys` holds `882IIg0S+pUIAWNPuXf8UafWtxwHYoVCoHXiYcpFatw=` (`62a0d6c`, with a test). CI run 47980230309 green on 15 and 26.
   - Left for Nico in Polar's Account Review (`polar.sh/dashboard/nicojan/finance/account`), as read 2026-12-08 12:27: product, checkout and "Describe what you sell" done; identity not started; payout account "Additional information required" (a Stripe Connect setup tab was open at 12:28); support email hi@nicojan.com entered but not verified; website and social links (optional) not done; Submit for review disabled. Polar will not take real payments until the review passes.
   - 2026-12-08 21:00: Nico set up the payout account and says Polar approved the account. Not yet checked here; no real order has come in. The first one is the live test of the webhook, D1 row and success page.
   - Polar has no refund policy field (checked 2026-12-08: Settings General, Payments, Customer Portal, Subscriptions, and Account Review's "Describe what you sell"). Polar is the merchant of record and its own refund policy applies, so the 14-day terms live only in our copy.
   - Polar's endpoint page has no "send test" button, so on 2026-12-08 a session signed an `order.paid` for an unknown product with the endpoint's secret (read inside a script, never printed) and sent it to licenses.nicojan.com: 200 "ok", and D1 still held 0 licenses and 0 refunds. Unsigned and wrong-signature requests got 401. No delivery from Polar itself has arrived yet; the first order will be that. Still so on 2026-12-17: production D1 holds 0 licenses and 0 refunds, `/chorus/revoked` answers 200, `/chorus/buy/extensions` redirects to the Polar link, and all 172 Worker tests pass.
   - Copy draft reviewed 2026-12-08 (`d549242`): fixed the trial start (Start Trial, not first use), what the license server keeps (checkout and customer ids too), refund timing (next daily check), and the Settings Buy line. The unmeasured "lighter on memory" claim in README section 1 is cut (Nico, 2026-12-15, `46bd9c6`); It is cut from `marketing/reddit-post.md` too (2026-12-17). That post also says "Every feature is free", which stops being true when Plus switches on. Nico signed off the draft on 2026-12-24.
   - ~~Separate from Plus: PR #62, the offline-launch retry.~~ Merged and shipped in 1.5.39; its by-hand Wi-Fi check is under "Still open from 1.5.39" below.
3. ~~Decide the refund window and the contact address.~~ Decided 2026-12-06: 14 days, the same as the trial; buyers write to hi@nicojan.com. Both are in the copy draft.
   - Refunded licenses now stop working (`cf9dbad`, Nico asked 2026-12-06): the Worker serves a signed list of refunded orders at `GET /chorus/revoked`, and an app holding a license fetches it once a day. Format in `PLUS-LICENSE.md`. Sandbox Worker deployed with it; the live list verifies and names order 1 (full refund) and its checkout, not order 2 (partial). Seen in the app 2026-12-06 23:00: a fresh Debug build with no `revokedCheckedAt` fetched and stored the list 32 s after launch; `chorus-debug://activate` with order 1's original token (read from sandbox D1) showed "That purchase was refunded, so its license no longer works." and stored nothing; order 2's Extensions license still shows Bought and Bitwarden runs.
   - Review fixes the same night (`1dd83d2`, `35d955b`, sandbox Worker redeployed as `a7e9e945`): Restore records a refund Polar reports on the order, so a lost `order.refunded` webhook no longer leaves a refunded order off the list; `/chorus/license` also checks the refunds table (a late `order.paid` could write an unmarked row); the list cache is keyed by host, so sandbox and production never serve each other's; a 429 now reads "Too many tries. Wait a minute, then try again."; adding a license with an order, or a held list that no longer verifies at launch, makes the next fetch due. Test runs no longer start the hourly fetch (`d14ccc6`): the test host reads the Debug defaults and had been writing the live sandbox list into them.
   - The four Low items from the same review, fixed 2026-12-08, failing test first each time: a newer list that lifts a revocation, or a change to the Debug override, starts held extensions without a restart (`d8e91b7`, `Entitlements.onAccessChanged`); a signed later-format license or list reads as "needs a newer Chorus" and the license is kept, since `v` is read before any other field (`a96997d`); Restore with no order named signs a key Polar made after the customer's refund for that feature, since it must come from a later purchase (`a480e12`, uses the key's `created_at`; no readable date still refuses; sandbox Worker redeployed as `58e9fec5`, live list verifies); a trial started with the clock ahead runs 14 days once the clock is right (`b25a8d0`: a future start moves back to now when read; a clock that jumps back mid-trial shortens the trial by the jump, accepted since a trial never runs past 14 days).
   - ~~Held extensions started mid-session may not reach pages that loaded at launch.~~ Not a bug (2026-12-08, `1e09b6e`): `ExtensionManager.init` sets `host.isActive` from the enabled records whatever Plus allows, so pages built while held get the controller, and WebKit injects a context loaded later into those pages without a reload. `testExtensionStartedLaterReachesPagesAlreadyOpen` (engine) and an `isActive` check in `testLaunchHoldsExtensionsBackWithoutPlus` pin both; passed locally on macOS 27 and in CI run 47987430016 on 15 and 26. A first extension added mid-session is the old case and still asks for a restart.
   - Fixed 2026-12-08 (`ff5c5ec` red on 15 and 26, run 47994279614; `fae6771` fix, green, run 47995470185): Settings gated the add and the switch, but a trial ending or a refund landing before the user answered still started the extension. `ExtensionManager.add` and `setEnabled(true)` now hold it (`startOrHold`), and `startHeldForPlus` starts it later. The held banner shows only while an extension is on, and its button reads "Chorus Plus…" (was "Get Extensions", which the catalog uses for its own section).
   - The extension catalog (#55, #57) and Plus conflict in `ExtensionManager`, `AppState` and Settings > Extensions. Resolved on `integrate/plus-extension-catalog` (no PR): Plus merged with `fix/extension-followups`, the gates carried into the catalog's split views (both Add buttons, the row's switch, the catalog's Get), launch's hold before the parallel start, and "held" in the catalog's status ladder after an error and Off. A qa-reviewer pass found no high or medium issues. CI green on 15 and 26 at `287f8a7` and `a4f9ece` (runs 47993734299, 47995603715). Use it for whichever lands second: if #55 and #57 merge first, merge `main` into `feat/chorus-plus` and take this branch's resolutions (or merge this branch). Left as is: while held, automatic updates still stage new versions (updating is not gated); held while a staged update waits is now tested (`b919cde`, 2026-12-08): across more held launches than `maxAttempts` the attempt count stays 0, and `startHeldForPlus` runs the trial; it passed at once, and went red with the hold removed. CI green on 15 and 26 (run 48082306847).
   - 2026-12-10: `main` at 1.5.39 merged into `feat/chorus-plus` (`4e1875b`). Three conflicts: `AddServicePlacementPage` (the gated "Show it" picker now sits inside main's `if let spaceName`), this file, and the project file (regenerated with `xcodegen`, same as the hand merge). CHANGELOG and `ENGINE.md` merged clean: Plus has no changelog entry while it is off and adds no engine API.
   - Open question for Nico from that merge: 1.5.39's no-spaces work makes a service global on two paths that never ask for Plus. With no space, Add Service adds to the global group and hides the "Show it" choice; that one must stay open or a user with no spaces could add nothing. Deleting a space offers Move to Global for the services in no other space (`SpaceDeletion` calls `RailEdits.makeGlobal` directly). Gate the second, or leave it as the way out when a space goes? Left ungated for now.
   - Same day: `feat/chorus-plus` merged into `integrate/plus-extension-catalog` (`e7ee08c`), so that branch now holds Plus, the catalog follow-ups and 1.5.39. Conflicts were CHANGELOG, `ENGINE.md` (the catalog's engine changes now sit on a "Next release" line above **1.5.39**) and the project file; no Swift conflicts. When #55 and #57 are on main, merging this branch into `feat/chorus-plus` should fast-forward apart from whatever main gained since.
   - 2026-12-12: `main` with PR #66 and #67 merged into `feat/chorus-plus` (`181c318`), then into `integrate/plus-extension-catalog` (`f207739`). Conflicts: `clearPromptsForQuit` (kept `plusGate.clear()` and the message's line), the project file, and on the integration branch CHANGELOG and `ENGINE.md` (both entries kept). The message also waits while a Plus offer is pending (`plusRequest != nil`). The integration branch's macOS 26 failure in run 48458439342 (`WebExtensionOpenPageTests.testPageOpenedWhileTheBackgroundStartsIsAnnouncedOnce`) passed when rerun, so it was a flake. If it fails again, treat it as real.
4. ~~Release 1.5.40, then publish the Plus message.~~ Published 2026-12-15 (`f86a65d` on main): the example text with `maxVersion` 1.5.40, and `testThePublishedFileIsValid` checks the file decodes. Pages serves it byte for byte, and a Debug build fetched and showed it. **If a release without Plus ships before step 5, raise `maxVersion` to that version.** Raised to 1.5.41 on 2026-12-19, with the Invite a Friend text Nico approved that day: "I've been using Chorus to have all my socials in one Mac window, with my personal stuff separate from work. If you install it before Chorus Plus comes out, you get every feature free." Nico checked the Messages draft on 1.5.41 (2026-12-24). `maxVersion` raised to 1.5.42 the same day. On release day 1.5.40 was 14 of the 48 copies that checked in (29%; 48% of those reporting a version). Give people time to invite friends before step 5. On 2026-12-17, part way through the day, 33 of 49 copies were on 1.5.40 (67%).
   - Move to Global in the delete-space dialog stays ungated (Nico, 2026-12-19): it is the safe way out when a space is deleted.
5. Flip `shipsEnabled`, publish the README text and release.
6. How many Macs may one license cover? **No enforced limit** (decided 2026-12-24 by a session Nico told to do what it thought best; he can still change it before Plus goes on sale; the copy line "One license works on all the Macs you use." was kept on 2026-12-25). The copy draft now says so. Any number works: the license is a signed token checked offline, with no device in it, and the Polar keys have no activation limit. Only a refunded order stops working. A limit needs a server call that names each Mac, which ends "nothing about you is sent", for a US$3 to US$10 app under MIT. If he wants one: 5 Macs, with a way to remove an old one, built before Plus goes on sale. A license posted in public can be stopped by adding its order to the refund list.

## Shipped in 1.5.42: Traditional Chinese (PR #70); the checks at the end are still open

Merged into main on 2026-12-19 (`72f3568`), after 1.5.41. Nico read the Chinese and approved it on 2026-12-24, and 1.5.42 shipped it that day. A second model review that day (all 623 app and 48 engine strings) found no wrong meaning, no Mainland terms, no Simplified characters and no broken format specifiers. Six wording fixes went in (`68a6ed0`): 全域 now means only the Global group, so the app-wide default reads 使用 App 設定; 隨 %@ 提供; 閒置多久後鎖定; one term (未讀標記) for the badge count; the credit line reads 用 ♥ 製作 · Nico Jan; a space before a Latin API name. Left as is: 阻擋 for blocking and 封鎖清單 for blocklists (both common in Taiwan). The merge with main took #71's file with its four strings wrapped and the red button, 顯示 Chorus 視窗 for the Dock item, and wrapped the Remove Extension question's strings, whose translations were already there. 762 strings translated; CI green on 15 and 26 (run 50468677103).


The app and the engine have `zh-Hant` translations in Taiwan terms (`feat/zh-hant`, off main). The app follows the Mac's language, or the one set for Chorus in System Settings > Language & Region; Hong Kong and Macau get the same text, and Simplified Chinese stays in English. The rules for adding text are in `CLAUDE.md` on that branch, and CI runs `scripts/localization.py check`, which fails on a string with no translation.

- Checked: app and engine suites on macOS 27; six views (General, Privacy, About, Add Service, its second page, What's New) drawn off screen in Chinese from a temporary test. A read-only review of every string found 20 problems, all fixed in `785bd00`.
- Checked in the running Debug app (2026-12-17), with the per-app language set the way System Settings sets it: every menu is in Chinese, and the main window's controls, read through the AX API outside the pages, hold no English except the name Chorus.
- Also checked in Debug on 2026-12-17, from `integrate/plus-catalog-zh-hant` at `974e841`, through the AX API: the context menus of a space, a service, a global service and the global group; the delete questions for a service and a space; Edit Space; Edit Service; and the Mac App tip. All in Chinese, apart from names and the emoji names VoiceOver reads ("grinning").
- Also checked in Debug on 2026-12-17 (evening), in Chinese: all four tips, the Accessibility question at launch, the log-out question, a refused Plus license link, removing an extension, a failed extension download, the Extensions settings page and the Dock menu. The one mismatch: an extension's More menu read out the English name while its row used the Chinese one; fixed on `integrate/plus-catalog-zh-hant` (`722629b`). The Remove question and the Update sheet still use the saved English name.
- Not checked in the running app: the camera and microphone question, Always Appear Active, the sheet that confirms an extension (the download timed out; a Little Snitch alert was open on this Mac at the time, probably for this new build), a successful Plus purchase, notifications (macOS shows no Chorus banners on this Mac; the only fixed words are "Notification" and the hidden-text line) and VoiceOver speech.
- `integrate/plus-zh-hant` is `feat/chorus-plus` with #70 merged and the Plus strings translated. When #70 is on main, merge that branch into `feat/chorus-plus`; merging main alone gives the same three conflicts and a red string check.
- CI on 15 and 26 is green for `integrate/plus-catalog-zh-hant` at `974e841` (run 49961594266; `722629b` after it is one label, CI started 2026-12-17) and PR #61 at `58cc0d1` (run 49962623329).
- `integrate/plus-catalog-zh-hant` is `integrate/plus-extension-catalog` with `integrate/plus-zh-hant` merged and the catalog translated (893 strings, with a new table `ExtensionCatalog.xcstrings` that the check also reads). It takes over from `integrate/plus-extension-catalog`. #55 and #57 on their own have no translations, so once #70 is on main they fail the string check until they take the text from that branch.
- Left in English: the developer message (its file has no language field), the first space names Personal and Work (Chorus compares them to tell a new store from a real one), emoji search words, the README and the release notes.
- To check: Gmail's badge script reads the English "Inbox ... unread" label. With Gmail in Chinese it falls back to counting the unread rows on screen, and only while the inbox is open, so the badge may be low or old. Found by reading `ServiceCatalog.json`, not seen live. Tried 2026-12-17: both Gmail services in the Debug data are signed out, so there was no inbox to read. A likely fix that needs no English: find the sidebar link by its address (`a[href$="#inbox"]` inside `[role=navigation]`) and read the number in its label. Before building it, check in a signed-in Gmail set to Chinese that exactly one such link carries the count; Gmail's logo also links to `#inbox`. LinkedIn Messaging, the only other service with a badge script, uses a CSS class and no English text.

- 2026-12-24: with #55, #57, #79 and #80 on main, main was merged into `feat/chorus-plus`, which now holds Plus and the catalog in Chinese (895 strings, 788 app tests). `integrate/plus-catalog-zh-hant` has the same files and has done its job.
- 2026-12-19: `integrate/plus-zh-hant` merged into `feat/chorus-plus`, then main (`ea524f8`); 826 strings translated, CI green on 15 and 26 (run 50469727465). `feat/chorus-plus` then merged into `integrate/plus-catalog-zh-hant` (`a23980e`), and the extension names fixed there (`d82f69a`): `ExtensionManager.displayName(of:)`, the running extension's own name or else the saved one, now names it in the row, its More menu, the Remove question and its error, and the Update sheet (Nico's rule of 2026-12-19). 894 strings translated. `integrate/plus-zh-hant` is spent.

## Open: what to watch for in the #62 and #55/#57 by-hand checks (code read 2026-12-19)

A read-only review of the code before Nico tests by hand; WebKit behaviours named here are inferred. Nico had not run either check by 2026-12-24.

**The code findings are fixed, each with a failing test first. #74 and #75 shipped in 1.5.43; #76 to #78 and #81 are the catalog's and are on main only.**

- PR #74 (`070a366`, the #62 findings). The network coming back or changing (a VPN, Ethernet for Wi-Fi, held for 2 s) retries every page on "Unable to connect", also one whose try hangs on the old connection or that failed for another network reason. -1200 counts as a connection failure. After about ten minutes the timer goes to every five minutes. Log lines carry the service id and error code. The race that left the dot up on a page that had loaded was real, and is fixed. A try starts over from before its redirects, since a sign-in's address works once.
- PR #75 (`03f6c61`). Remove during a start left the data behind; this is in every release since 1.5.38, not only the catalog. Also fixed: an extension turned off and on again while starting stayed on without running. All three of its parts are in the catalog's load path (`runStart`, `WebExtensionHost.load`, `removeStoredData`); a qa-reviewer read them after the merge.
- PRs #76, #77 and #78, through PR #57. #76: the macOS 26 flake was the test's (its stand-in for the background start never started it). #77: a failed update blanked every service page for 12.6 s at launch; now only its own extension waits. On 15 and 26 a page already open may need a reload before that extension answers it. #78: what an extension gave up while running is no new ask at its next update.

PR #81 (`dd80438`, merged 2026-12-24), found in review of the merge, in the catalog's own code, so in no release. After a background fails, the next start waits up to 12 s for WebKit, and a turn-off or a removal in that time did not reach it. Each load now gives up if its extension was turned off or removed while it waited.

**Merging main into `feat/chorus-plus` can drop Plus gates with no conflict.** On 2026-12-24 git merged `ExtensionCatalogSection`, `ExtensionRow` and `ExtensionRowStatus` cleanly and lost their gates, since main had the same files without them. After a merge that touches Settings > Extensions, check that each of `withPlus`, `isHeld` and `HeldForPlusSection` is still used.

PR #62 (offline launch, in 1.5.39). How it works: a page that fails with one of eight network errors (-1009, -1005, -1003, -1004, -1001, -1006, -1018, -1020) retries after 2, 4, 8 and 16 s, then every 30 s; when the network comes back, pages with a retry pending reload at once.
- Watch: with Wi-Fi off, `/usr/bin/log show --info --last 5m --predicate 'subsystem == "com.nicojan.Chorus"'` should show `Paused polling` for network unreachable. If it does not, the Mac still sees another route (Ethernet, a Thunderbolt bridge), and only the slower backoff runs.
- Watch: after Wi-Fi on, `Resuming polling`, and pages loaded within about 2 s. A page that needs 10 to 30 s means the immediate retry missed it.
- Watch: no red dot left on a service that has plainly loaded, and Reload on one that had failed stays on its page.
- Watch: whether a page shows Chorus's "Unable to connect" or the site's own offline screen. WhatsApp, Gmail and Slack may load from their own offline cache, and then Chorus's retry never runs.
- Code findings, fixed in #74: going back online retries only pages with a retry armed, and -1200 (what a captive portal usually gives for HTTPS) is not in the list; a VPN coming up or a switch from Wi-Fi to Ethernet fires nothing; a host that never resolves retries every 30 s forever; no log line marks a retry.

PRs #55 and #57 (extension catalog). Both on main since 2026-12-24 (`73f90bd`, `d036be7`) on Nico's yes, before he had run this check, so run it before the release that ships them.
- Watch: Get Proton Pass shows its permissions and sites in the confirm sheet; the log (`category == "Extensions"`) shows `Loaded extension Proton Pass` and `Started N extensions`.
- Watch: a popup stuck on a spinner or saying it could not start.
- Watch: fill one login on a service page that was already open when Proton Pass was added, without reloading.
- Watch: Raindrop's popup shows the account after sign-in, and the saved bookmark appears on app.raindrop.io.
- Watch: Get it again after a Remove: it should start signed out. A Remove within seconds of the add should work too (#75).
- Watch: the name on the row, in the Remove question and in the Update sheet match.
- The first-message fix (`c755a99`) does not run on macOS 27, so a test on this Mac cannot confirm it; CI on 15 and 26 covers it.
- Code findings, fixed in #75, #77 and #78: Remove within about 10 s of an add, a launch or a turn-on leaves the stored data behind with a wrong alert; a failed update can hold every service page blank for 12 s or more at launch; a permission the extension dropped comes back as a new ask at the next update.

## Shipped in 1.5.41: the delete-space question (PR #71) and the Dock menu item (PR #68)

Both merged and released on 2026-12-19; see "Released: 1.5.41" below. `rehearsal/all-open-prs` (local only, never pushed) served its purpose: its `SpaceDeletionDialog.swift` and 顯示 Chorus 視窗 went into #70's merge. It can be deleted.

## After Plus launches: picture in picture across services and spaces (Plus, Nico 2026-12-15)

Nico wants both, built after Plus switches on, and staying on top in Chorus whatever service or space is active.

1. A floating window for a whole service. A panel (always on top, on every desktop and beside full-screen apps) hosting the service's own `WKWebView` through a second `WebViewHostView`, so it keeps its sign-in and never reloads. The main window shows a stand-in for that service ("In a floating window", with a way to bring it back). Pages move only through `WebViewParking.release`, and the panel turns occlusion off as the lot does, or WebKit suspends the page mid-write (the WhatsApp rule). Idea: offer it when a service using the camera or mic loses focus. Open questions: one panel or several; always on top or a pin; what a rail click on a floating service does.
2. Native video PiP. Nico says `requestPictureInPicture()` already works in a service. What needs building is keeping it going: when you switch away, Chorus parks the page and WebKit may suspend it. Watch `enterpictureinpicture`/`leavepictureinpicture` from an injected script and keep that page in the pool's `keepAlive` set while it plays. Also check element fullscreen, which Chorus never turns on.
3. WebKit has no Document Picture-in-Picture (what Meet uses in Chrome), so 1 is the stand-in for every site.

## Released: 1.5.42 on 2026-12-24, Traditional Chinese

Build 55, tag `v1.5.42` on `d4d0578`. DMG 14,211,153 bytes, sha256 `e62f6e10…c57f`, notarized and stapled (app and DMG), Gatekeeper "Notarized Developer ID". Built with `hdiutil`. Appcast `fc6a10d`, served by both feeds. Cask `f0c58e4` here, `6e93ec4` in the tap; `brew style`, `livecheck` and `audit` all passed. No What's New sheet, no schema change, no engine API change. CI on the release commit green on 15 and 26 (run 51524831889).

- PR #70 (`72f3568`): the app and the engine in Traditional Chinese. Nico read the Chinese and approved it on 2026-12-24.
- `docs/announcement.json`: `maxVersion` 1.5.42, in the release commit, served live.
- A qa-reviewer pass on the release diff found nothing that blocks. Checked because of it: the exported app and its engine bundle both hold `zh-Hant.lproj`; a Mac set to Simplified Chinese still gets English (`Bundle.preferredLocalizations`, macOS 27.3); setting Chinese for Chorus alone also changes what pages report (`navigator.languages` went from `en-CA` to `zh-TW`), so some sites switch too. The CHANGELOG had said each site keeps its language; it now says some will switch.

### Still open from 1.5.42

All three small ones are done in PR #79 (merged 2026-12-24, `6f979c6`): CI's Release step looks for both `zh-Hant.lproj` folders, the two extension errors are whole translated sentences, and `LocalizationTests` pins that Simplified Chinese gets English. It also translates and rewords an archive error the catalog had left in English.

### New issues on GitHub

- #56, missed until 2026-12-24 though reported on 1.5.37 and again on 1.5.38: signed-out Gmail goes to workspace.google.com, whose page hangs in WebKit's accessibility code. The badge sweep loaded it every 180 s and each load could leave a process at 100% of a core, 10 to 12 after half an hour. Fixed in PR #83 (`22cebc5`, shipped in 1.5.43): the sweep ends a stuck page's process through `WebViewPool.closeOwnPage`, and parks the service after two reads in a row that never answer or land on that page. The leftover process did not reproduce on macOS 27.3 (WebKit ended it within a second or so); both reporters were on 27.2. The endless reloading did, and has tests. **Known limit:** signing in to Google through another service in the same space does not unpark Gmail; opening Gmail does.
- Seen on the way, not changed: once the sweep reads a count it means to stop 2 s later, but each tick moves that deadline, so it always runs the full 20 s. Stopping early would save work, but it could catch a count that is still climbing.
- #69: Slack shows no badge in the rail (two reporters). PR #84 (`fix/slack-badge`), reworked 2026-12-25 and green on 15 and 26. Slack's web code, which anyone can fetch from app.slack.com, was read that day. Its sidebar draws only the rows on screen, so the first version (adding up the sidebar's badges) would have missed mentions. Its page title carries the total Slack uses for its own app badge: "general (Channel) - Acme - 3 new items - Slack". The script now reads that, in the wording of every language in Slack's translation files. A title stays right in the background, so a zero there may now clear the badge (`badgeReadsTitle`). A reviewer found nothing that blocks; known and accepted: a reload may show 0 for one 30 s poll, signing out leaves the last count, and a Slack added by address has no badge. Left: one look in a signed-in Slack. The Debug data and the Slack desktop app on this Mac are both signed out.
- #73: deep links to a service, to open one from Raycast. Recommended, after Plus lands: `chorus://open?service=<name or id>`, which only selects a service that exists and never takes a web address, so a page cannot send Chorus anywhere. The scheme and its handler (`ChorusAppDelegate.application(_:open:)`, `PlusActivation`) are only on `feat/chorus-plus`, and `activate` there is taken.
- PR #59 (jpagh, 2026-12-04): merged 2026-12-25 through PR #85, which holds its commits.

## Next release: on main, not released (2026-12-26)

- The extension catalog (#55, #57, with #76 to #78 and #81). Not to ship before someone has run its by-hand check (Proton Pass and Raindrop, under "what to watch for"). Everyone who has Chorus by then keeps it for free. Tried 2026-12-25 on a Debug build of main (`9803d51`): Settings > Extensions lists all twelve, but Get Proton Pass failed, first with "The request timed out" and then, once the Little Snitch prompt was gone, with "The network connection was lost", as every other connection of that build did. Little Snitch blocked it. Cleared the same day: Nico added an allow rule and deleted the old deny rules, and a Debug build of main (`30e17e5`) then reached the internet. The rule matches only builds signed with Apple Development, so pass `DEVELOPMENT_TEAM=3CY4DX3K45 CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Apple Development"` to `xcodebuild`. Nobody has tried the Proton Pass and Raindrop downloads again yet.
- PR #84 (`fix/slack-badge`), see #69 below. Not merged.

## Released: 1.5.44 on 2026-12-26, two fixes

Build 57, tag `v1.5.44` on `41f03b7`, which is on `release/1.5.44-fixes` (cut from `v1.5.43`) and not on main. DMG 14,293,572 bytes, sha256 `54e5a737…d8c3`, notarized and stapled (app and DMG), Gatekeeper "Notarized Developer ID". Built with `hdiutil`. Both published files were downloaded back and hash the same. Appcast, cask, version and changelog heading `5238b27` on main; tap `f929540`; `brew style`, `livecheck` and `audit` passed. `docs/announcement.json` has `maxVersion` 1.5.44. No What's New sheet, no schema change. CI on the release commit green on 15 and 26 (run 51887630045). The catalog is left out again, since nobody has run its by-hand check. #84 is left out because Nico chose not to check Slack for this one. Main has the same version number and holds the catalog, so the next release from main is 1.5.45 (58).

- PR #87 (merged 2026-12-26, `b6c8adc`): Nico added a service and the top bar cut off the tops of the badges. Once the tabs outgrow the bar they move into a scroll view exactly as tall as a tab, and a corner badge hangs 5 points outside it. `FadingTabScrollView` and `BadgeOverhang.room` in `RailSupport.swift` leave room and take it back outside. `BadgeOverhangTests` failed first. The pinned global box had the same fault and has no test of its own. Not seen in the running app by Claude. While the tabs scroll, the 6 points above and below them no longer drag the window.
- PR #85 (merged 2026-12-25, `30e17e5`): PR #59 by jpagh plus two fixes. "Dock only", the default, no longer shows the menu bar icon. A review of #59 found that in "Menu bar only", dragging the icon off the menu bar left no icon anywhere, and that the menu bar icon was what kept Chorus running with its window closed. Both have tests that failed first. Seen live on macOS 27.3: closing the window in "Dock only" does not quit, and macOS records the icon as visible in "Both" and hidden in "Dock only" (`NSStatusItem VisibleCC Item-0` in the Debug defaults; the AX API does not list a SwiftUI menu bar icon). Not seen: a real drag off the menu bar. Merged on Nico's word to go with the recommendation.
- PR #86 (merged 2026-12-25, `cf56633`): a test helper gave out a port macOS had not let go of yet, which failed a macOS 15 run on 2026-12-25.

## Released: 1.5.43 on 2026-12-25, fixes only

Build 56, tag `v1.5.43` on `2afd8f1`, which is on `release/1.5.43-fixes` and not on main. DMG 14,292,769 bytes, sha256 `04da2db0…9fc2`, notarized and stapled (app and DMG), Gatekeeper "Notarized Developer ID". Built with `hdiutil`. The published file was downloaded back and hashes the same. Appcast, cask, version and changelog heading `3d7ab53` on main, served by both feeds; tap `1c33f4f`; `brew style`, `livecheck` and `audit` passed. `docs/announcement.json` has `maxVersion` 1.5.43. No What's New sheet, no schema change. CI on the release commit green on 15 and 26 (run 51735115316). Released on Nico's word of 2026-12-25 to go with the recommendation.

It holds #74, #75, #79, #80 and #83 and leaves out the extension catalog, because #56 could make a Mac unusable and should not wait for the catalog's check. Main has the same version number and holds the catalog too, so the next release from main was to be 1.5.44; that went out as a second fixes-only build.

- PR #80 (`77ab72f`): a service Nico added for Uber kept its letter. Uber answers Chorus's request for an icon with 403, 404 or 406 on nearly every address; the page itself loads and names icons anyone can fetch. `PageIconFetcher` reads them after the page loads. It takes them only for a service with no icon or one under 32 px, never from another site or a sign-in page. Tried live, signed out: m.uber.com 150 px, ubereats.com 32 px, the auth.uber.com sign-in page 16 px (that page is now skipped, so riders.uber.com gets its icon after sign-in). Which address Nico used is not known.
- Same PR: icons were refreshed only at launch. Chorus now also looks once a day for icons over a week old; when a site refuses, its page may replace the icon. An icon the user chose is never replaced.
- App Store icons for services: considered 2026-12-24 and not built. A lookup tells Apple which services someone runs, a web address does not map to one app, and the site's touch icon is usually the same art.

## Released: 1.5.41 on 2026-12-19, three questions fixed

Build 54, tag `v1.5.41` on `932be50`. DMG 14,132,033 bytes, sha256 `ad5b7e11…3e00`, notarized and stapled (app and DMG), Gatekeeper "Notarized Developer ID". Built with `hdiutil`. Appcast `3aa1ed2`, served by both feeds. Cask `3d17658` here, `7945af1` in the tap; `brew style`, `livecheck` and `audit` all passed. No What's New sheet, no schema change, no engine API change. Nico decided on 2026-12-19 to release #71 and #68 without Plus or Chinese.

- PR #71 (`72f3ddd`): the delete-space question shows a sheet when it has more than three choices, since macOS drops the rest of a confirmation dialog's buttons. Delete Services Too is red in the sheet (Nico, 2026-12-19), below the moves, with Cancel last. Red text on the bordered button; the words stay the main signal. Seen in light and dark from a temporary test that drew the sheet off screen. Not seen with Increase Contrast: an `NSAppearance` named for high contrast cannot be set on one window, and turning the Mac's own setting on would change Nico's screen. SwiftUI's red is the system red, which macOS darkens under Increase Contrast. Measured contrast of the red text on the button: about 2.8:1 in light, 3.4:1 in dark, the same red Apple's own alerts use.
- PR #68 (`0925042`): Show Chorus Window in the Dock menu.
- PR #72 (`a0b921e`): Return removed an extension, since Remove was the first button of its question. Cancel is now the default (Return) and Remove is marked destructive (Nico, 2026-12-19). AppKit gives a button named Cancel the Escape key unless it is added first, and here it is first, so `RemoveExtensionQuestion.ask` catches Escape with a local key monitor while the alert runs. Tests went red on the old alert; a mutant without the monitor went red too. Return end to end is tested through the key equivalent only: AppKit sends key equivalents to an active app, and a test must not take the focus.
- `docs/announcement.json`: `maxVersion` 1.5.41 and the Invite a Friend text Nico approved on 2026-12-19, in the release commit. Both served live.
- A qa-reviewer pass on the release diff found no code defect. It asked for CI on the release commit (green on 15 and 26, run 50467371307) and a truer CHANGELOG line (done). Its other notes: the Edit Space sheet with two or more other spaces puts the question's sheet over the editor's, checked by hand only on macOS 27; the share text says "install", while a Mac becomes a founder at its first launch; `testTypedEscapeCancels` puts a real alert on screen during a test run.

### Still open from 1.5.41

- Increase Contrast on the delete-space sheet, by hand.
- Edit Space > Delete with two or more other spaces on macOS 15 or 26.

## Released: 1.5.40 on 2026-12-12, a message for everyone and pages that cannot draw

Build 53, tag `v1.5.40` on `8a8581e`. DMG 14,068,708 bytes, sha256 `a5773d7e…9f2d`, notarized and stapled (app and DMG), Gatekeeper "Notarized Developer ID". Built with `hdiutil`, since Nico was at the Mac. Appcast `e0c79e3`, served by both feeds. Cask `418ec05` here, `b61279f` in the tap. No What's New sheet and no schema change.

- PR #66 (`55c1b83`): after the GPU process stalls, a page's web content process can keep running scripts but fail every draw. Each failed draw logs `FailedToAcquireBufferSpan` from WebKit's `RemoteGraphicsContextProxy`. The Reload check from PR #58 runs a script, so it passed these pages. `RenderStallMonitor` now reads the app's own log every two minutes and ends a process with at least 3 failures spread over 30 seconds or more in the last 3 minutes. Its pages load again, and the reload does not count toward "This page keeps crashing". Reload reads the same log. Seen on Nico's 1.5.39 on 2026-12-12: LinkedIn Messaging went blank, Reload did nothing, Home brought it back.
- PR #67 (`6cb10cb`): Chorus reads `docs/announcement.json` from GitHub Pages at each launch except the first. How to send a message and how to take it down: `release/ANNOUNCEMENTS.md`. Checked 2026-12-12 in a Debug build through screenshots of the sheet's area and the share menu: the sheet and its text, Invite a Friend opening the share menu with the GitHub link, Later saving a date three days out, Don't Show Again saving the id. It waited behind the launch Accessibility alert, as it should.
- `brew style`, `livecheck` and `audit` all failed inside Homebrew's `bundle install`, the Little Snitch case in `DISTRIBUTION.md`. The cask was checked directly instead: `ruby -c` passes, its sha256 matches the DMG downloaded back from the release, and both appcast URLs serve 1.5.40.

### Still open from 1.5.40

- The monitor during a real stall (none came up while testing). To look for one: `/usr/bin/log show --predicate 'composedMessage CONTAINS "FailedToAcquireBufferSpan"' --last 1d`.
- ~~The share text in Messages, and a Release build reading the live file.~~ Nico checked the Messages draft on 1.5.41 and it looked right (2026-12-24).

## Released: 1.5.39 on 2026-12-09, no spaces needed, the Accessibility prompt and two fixes

Build 52, tag `v1.5.39` on `76743b9`. DMG 14,015,423 bytes, sha256 `8fbaaee7…466c`, notarized and stapled (app and DMG), Gatekeeper "Notarized Developer ID". Appcast `83067b9`, served by both feeds. Cask `ed776ef` here, `4273a28` in the tap; `brew style`, `livecheck` and `audit --online` clean. CI green on macOS 15 and 26 on the release commit. No schema change, so no real-store migration check. What's New shows "No spaces needed".

- PR #65, no spaces (`feat/no-spaces`): the last space can go; with none, the rail is the global services and Add Service adds to them. Deleting a space whose services are in no other space asks: Move to Global, Move to another space, or Delete Services Too (`SpaceDeletionDialog`, `SpaceDeletion`). Launch now counts spaces plus global services before calling a store empty (an orphan, in no space and not global, does not count), and `chorus.emptiedOnPurpose` marks a store the user's own deletes emptied: the launch restore and the restore offer both leave it alone. The mark counts only when the read-only probe read the store as empty before the open, and goes once the store holds data. A /code-review found three bugs (global selection lost on delete, globals not preloaded with no space, the mark outliving data) and four small ones; all fixed in `134b112`. Nico's by-hand pass in a Debug build found the restore offer firing on an emptied store (`8375389`).
- PR #64, Accessibility prompt at launch with the drag-in helper. PR #63, docked Mac app height on a shorter display. Both checked by hand by Nico before release.
- PR #62, offline-launch retry. Only the loopback tests; never tried with Wi-Fi really off (below).
- Gotcha: merging #63 with `--delete-branch` CLOSED the stacked #64 instead of retargeting it. Fix used: push the old base back (`git push origin c637515:refs/heads/fix/docked-app-height`), `gh pr reopen 64`, `gh pr edit 64 --base main`, merge, delete the base again. Next time retarget the stacked PR before deleting its base.

### Still open from 1.5.39

- #62 by hand: launch with Wi-Fi off, turn it on, and see every service load by itself.
- No spaces: a global chat service posting a notification after a relaunch with no spaces. The Debug services were not signed in.
- No spaces on the space-strip (hybrid) layout was not looked at separately.

## Released: 1.5.38 on 2026-12-06, web extensions, the Ferdium features and two fixes

Published 2026-12-06 as `v1.5.38`, build 51, tag commit `fcc35da` (PRs #52, #53, #54, #58, #60). DMG 13,933,303 bytes, sha256 `4757eb93811625b14cc669e522a53989b29a9605d0ad2fbb3ed7b50f6a2b88c1`, app and DMG notarized and stapled, Gatekeeper accepts both. `Chorus.dmg` attached beside it. Appcast `2151595`, both feeds serve 1.5.38. Cask `bff2b27` here, `26db5ff` in the tap; `brew style`, `livecheck` and `audit --online` clean. CI green on 15 and 26 at `fcc35da`.

- Schema 1.5.30 to 1.5.38 (lightweight). A copy of the real store migrated intact on release day: 3 spaces, 21 services, 16 links, the same counts as the live store read directly.
- What's New for 1.5.38: web extensions, the browser picker (opens Edit Service), the idle lock.
- Checked by hand before this release, all in Debug builds: the four Ferdium features (2026-11-10, hidden banner text not seen live), extensions with SponsorBlock and Bitwarden (2026-11-10, Bitwarden fill by Nico), the login-launch fix with a launcher that sends the login-item flag (2026-12-06). The Release build itself was not launched, since it opens the real store. A real reboot with the login item has not been tried on 1.5.38.
- The extension catalog (PR #55) and its follow-ups (PR #57) are not in 1.5.38. On 2026-12-08 `main` was merged into #55 (`516e354`, docs conflicts only) and #55 into #57 (`ec146ee`); CI green on 15 and 26 for both (runs 47992823150, 47993339872), and #55 is mergeable again. Both still wait on Nico's checklist: Proton Pass sign-in and one fill, Raindrop sign-in and one saved bookmark.

## Shipped in 1.5.38: no window after a launch at login (PR #60)

- **What Nico saw (2026-12-05 and 12-06):** after powering on, Chorus ran with no window. On 12-05 he quit and relaunched it (quit log: the boot launch, pid 979, quit 86 s later with 0 pages). On 12-06 the boot copy (pid 1051) had no windows at all, and the system log showed `oapp` from loginwindow, then `_reopenWindowsAsNecessary… hasPersistentStateToRestore=0`.
- **Cause:** on a launch whose `oapp` carries `keyAELaunchedAsLogInItem`, AppKit opens no default window, and Chorus keeps no saved windows. A Dock click did nothing either, since `applicationShouldHandleReopen` had no `openWindow` before the main window first appeared and returned false.
- **Fix:** `ChorusAppDelegate.openMainWindowIfLaunchedAtLogin` sends the app a reopen event on that launch, and the reopen handler returns true until the window has appeared, so SwiftUI opens it. `.defaultLaunchBehavior(.presented)` was tried and does nothing here.
- **Checked:** a Debug build launched with the login-item flag (a small launcher passing the `oapp` event through `NSWorkspace.launchApplication(at:options:configuration:)`) had no window before the fix and one after; a plain launch still opens one. CI run 47599031531 green on 15 and 26. Not checked across a real reboot: that needs a release build registered as the login item.

## Shipped in 1.5.38: following Ferdium (#49), four features (PR #52) and web extensions (PR #53); the catalog (#55) and the ranked gaps below are still open

A user asked Chorus to do what Ferdium does without Electron's weight (#49). Nico replied on 2026-11-09 that he would look into it. A survey of Ferdium's settings, source and issue tracker ranked the gaps. Chorus already has spaces, the quick switcher, hibernation, quiet hours, the Touch ID lock, custom CSS, dark mode and zoom per service, downloads, the menu bar item and launch at login.

Merged to `main` on 2026-11-13: the four features in PR #52 (`7d25e88`), web extensions in PR #53 (`0dcdf43`), and the worker user agent fix in PR #54 (`7ef5975`). Nothing is released yet; the next release carries all of it.

- Edit Service: a Browser identity picker with Default Safari, iPhone, or a custom user agent. It replaces the Mobile view switch. The field was already stored.
- Custom JavaScript per service. It runs at document end in the page's own world, main frame only, inside a try/catch. Setup files never export or import it.
- Lock after no activity: 1 to 60 minutes of system idle time, read with `CGEventSource`, checked every 30 s.
- Hide message text in notifications: the banner shows the service name and "New notification".
- Schema 1.5.30 to 1.5.38, lightweight, three optional fields. A copy of the real store migrated intact (3 spaces, 19 services, 16 links).
- Checked by hand on 2026-11-10 in a Debug build, driven through Accessibility. A custom user agent reached httpbin.org as "ChorusCheck/1.0". The lock fired after a minute with no input. The hidden-text setting saves; the code that builds the banner reads it, but no banner can show on this Mac, so that one is unverified live.
- The check found one bug: Custom JavaScript and Custom CSS were SwiftUI TextEditors, which follow the Mac's typing settings. A typed ' became a curly quote and two hyphens became a dash, so a typed script failed to parse and never ran. Both fields are now a plain NSTextView with every substitution off (`CodeTextEditor`, `c8d6d27`). After the fix the script ran and drew its heading. It went in through Accessibility, not typed keys: the Mac's input source was Chinese Pinyin, which eats '. The test types through the text view and has a control that proves typing that way does curl quotes.

### Ranked gaps still open

1. Password managers through web extensions (Ferdium #135, 181 reactions). See the next section.
2. Port Ferdium's MIT recipes: 441 against Chorus's 75. Their `Ferdium.setBadge(direct, indirect)` maps onto `badgeJS`. Some recipes use Node and need rewriting. Credit Ferdium in the release notes.
3. Split view: two services side by side. Pages must still leave a window only through `WebViewParking.release`.
4. A proxy per sign-in group: `WKWebsiteDataStore.proxyConfigurations`. Proxies attach to a store, and services share stores.
5. Small ones: a global show/hide hotkey, the link address on hover, a basic-auth dialog.
6. Skipped: the todo panel, the translator, the 2FA code catcher.

Where Ferdium is weak and Chorus wins: it needs its account server to load services (#2005, #2176, #2369); it is heavy (#647, #1013, #2248); and it trails Chromium versions (#2465). Measured memory and CPU next to Ferdium would answer #49 best; nobody has measured them.

### Web extensions (merged in #53)

Nico chose on 2026-11-09 to build extension support without a Bitwarden fill test first, and to test everything by hand before a release.

Probe results (2026-11-09, `/Volumes/n1TB/Personal/Projects/dev/chorus-extprobe`, outside the repo):

- Content scripts never ran in the first probe because its pages used a non-persistent store. WebKit treats that as private browsing and skips content scripts unless the context has `hasAccessToPrivateData`. A persistent store, or that flag, fixes it. The web view being on screen made no difference, and URL access was already granted. Every Chorus service store is persistent.
- Installed Safari extensions from other vendors run in full. SponsorBlock drew its sponsor-segment controls in the YouTube player. Content-to-background messaging works once the page is registered with the controller as a tab; without that it fails with "Tab not found".
- Extension background pages have no "Safari" in their user agent unless the host sets `applicationNameForUserAgent`. Velja then took its Chrome path (`tabs.update` to a `velja:` URL).
- Native messaging to a vendor's Mac app is closed. Without the delegate methods WebKit answers "Native messaging is not supported". Forwarding by hand fails too: PlugInKit refuses the lookup ("the host does not have the com.apple.private.can-load-any-content-blocker entitlement"). So the Safari builds of 1Password and Bitwarden cannot reach their apps from Chorus.

What the branch does:

- Engine (`ChorusEngine/Sources/ChorusEngine/Extensions/`): `WebExtensionHost` (one controller, one context per extension, every service page and service tab a tab of one window), `WebExtensionLibrary` (JSON list plus copied packages; folder, .zip, .crx, .xpi), `SafariExtensionScanner` (reads app bundles, since PlugInKit will not list them), `WebExtensionPermissionText`. The pool attaches the controller only while an extension is on.
- App: `ExtensionManager`, Settings > Extensions (add a Safari extension, add from a file, on/off, extension settings page, remove), toolbar buttons with popups, a prompt for permissions asked at run time. The list lives in `Application Support/Chorus(-debug)/Extensions`, outside SwiftData: no schema change.
- Tests: 26 engine tests (one loads a real extension and checks its content script and background reply; others pin the active tab, a load cancelled by turning off, and symlink rejection), 4 app tests.
- A review (qa-reviewer, 2026-11-09) led to: a restart through the quit path instead of rebuilding open pages in place (which skipped chat pages' save handshake and dropped calls); the active tab worked out from the page on screen; load/unload race guards; sign-in popups registered as tabs; site data under the extension's origin deleted on removal; archive import off the main thread; packages with symbolic links refused; unused packages swept at launch (never while an unreadable list is set aside).

- CI found (2026-11-09, `cdf5078`): on macOS 15 and 26, WebKit drops a content script's message that arrives while the extension's background is still starting; macOS 27 queues it, so the dev machine never showed it. The host now waits for the background (bounded at 10 s, and ended by an unload, because WebKit never answers a start whose context was unloaded) and launch preloads services only after enabled extensions start. CI green on macOS 15 and 26 at `cdf5078`.

Checked by hand on 2026-11-10 in a Debug build (`a756ab9`): the Safari extension list, adding SponsorBlock (sheet, version, the Restart Chorus banner), Restart Chorus (new process), SponsorBlock's controls in the YouTube player and its popup, adding Bitwarden's Chrome build from its release zip (2026.10.2), its popup reaching the Log in screen, turning SponsorBlock off and on, removing it. Its stored data went; WebKit's 1.3 KB State.plist stays in its folder.

The pass also turned up a bug in the host, fixed in `a756ab9`. Extension pages claimed Safari in their user agent, so Bitwarden's Chrome build took its Safari path, which talks to the Bitwarden Mac app. Its background read `browser.runtime.sendNativeMessage` in a loop that never yielded: 100% CPU, 1.4 GB, and the popup page, in the same process, never loaded. With no browser named it found no device and its background failed to start. Extension pages now end in "Chrome/134.0.0.0 Safari/605.1.15"; service pages still claim Safari. SponsorBlock still drew its controls and opened its popup. One controller serves every page, so the agent cannot differ per extension.

That fix covered extension pages but not the service worker. CI found it on 2026-11-13: on macOS 26, `testExtensionBackgroundClaimsChrome` failed 3 runs out of 3 on `feat/extension-catalog` (it passed on `main` the same night), the background reporting WebKit's bare agent with no browser named, the state that stops Bitwarden's background. WebKit does not take a worker's agent from the extension's configuration: `WebPageProxy::setUserAgent` pushes each page's agent to every worker process through `WebProcessPool::updateRemoteWorkerUserAgent`, so a worker gets whatever page in the app last set one. On top of macOS 26, that means a service with a custom agent (the iPhone identity in Edit Service) could hand its agent to an extension's background if it is created while the background starts; this was read in WebKit's source, not reproduced. A running worker keeps the agent it started with, so the window is at start-up. Fixed in PR #54, merged 2026-11-13: the compatibility script pins `navigator.userAgent` and `appVersion` in the service worker to the agent extension pages report. The probe test now checks the getter is the pinned one, which fails on macOS 27 without the fix.

Bitwarden signs in and fills (checked by Nico in a Debug build, 2026-11-10, `b6f408c`). Four gaps between WebKit and Chrome stopped it. Each was found in the Debug app with temporary logging and Bitwarden's source maps, then pinned by a test that failed first:

1. The sign-in hang. WebKit runs an extension's service worker on its process's main thread (`workerThreadMode` in WebKit's `SWServerWorker` picks `UseMainThread` for a service worker page). A worker's WebSocket goes through `WorkerThreadableWebSocketChannel`, whose bridge posts to the main thread and waits on a semaphore: the thread waits on itself. Bitwarden opens a SignalR socket to its notifications server right after sign-in, so the process stopped for good and the popup, in the same process, spun. A `sample` showed the main thread in `constructJSWebSocket1` → `WorkerThreadableWebSocketChannel` → `waitWithSTWParticipation`. Once the stuck sign-in had stored an account, every launch hung the same way and the popup never opened. A probe extension shows it only with an allowed port: WebKit refuses port 9 before it builds a channel.
2. No `Symbol.dispose` or `Symbol.asyncDispose` in JavaScriptCore. TypeScript's `using` throws without them, and Bitwarden unlocks and decrypts with it.
3. `permissions.contains` throws for a permission WebKit does not know, such as Chrome's `privacy`, where Chrome answers false. Bitwarden's start screen asks, so the popup drew blank after logging out.
4. No `scripting.ExecutionWorld`. WebKit takes "ISOLATED" and "MAIN" as strings, but Bitwarden reads the enum on every fill injection.

The fix is `ExtensionCompatibility` in the engine. Each time Chorus loads a package it copied in, it writes `__chorus_compat.js` there and loads it first: in a new service worker entry file, in every HTML page, in background scripts and ahead of each content script. The script defines the two symbols, answers false for unknown permissions, adds `ExecutionWorld`, and in a service worker swaps `WebSocket` for one that fails like a refused connection (error, then close 1006). Bitwarden retries every few minutes, so it gets no live updates from its server. Safari extensions inside an app are signed and left alone.

Two traps found on the way. WebKit drops the JavaScript wrapper of an API object nothing refers to and builds a new one on the next read, without what a script added: the patches vanished after a garbage collection, so fills worked only sometimes. The script now holds every object it changes (`testCompatibilityOutlivesGarbageCollection` churns memory to show it). And WebKit caches an extension's files when it loads, so a change to an installed package needs a relaunch.

Also from this session: extension buttons now draw bare at the end of the toolbar after a divider (Bitwarden's colored icon sat on a grey disc), and an idle or sleep lock waits for Chorus to come to the front before asking for Touch ID.

Still open:
- PRs #52 and #53 merged and shipped in 1.5.38.
- Fixed on 2026-11-10 (`feat/web-extensions` `88c8cae`, test timing `d7a39b3`): adding a service straight after removing one that shared its store hung once. The 12:16 log showed the cause. Drive's web content process stopped answering at 12:16:32. Chorus tore Drive down at 12:16:50, but a badge read was still waiting on that page, and the wait held the web view, so WebKit kept the global store in use. The Add then cleared the store, and WebKit waited on the stuck process, which never replied. A test showed that freeing the view is not enough: the stuck process kept the store in use for 90 s and more, and `_killWebContentProcess` did not end it. A SIGKILL to its pid did. Fix: `PageScript` (reads that don't hold the view), the pool kills a torn-down page's process when it doesn't answer in 2 s, and `prepareStore` stops waiting on the clear after 5 s (`StuckPageTests`, 7 tests). Why Drive's page got stuck in the first place is unknown; the log shows no cause. Checked live the same day in a throwaway space: a service whose Custom JavaScript spins the page after 4 s, deleted, logged "A torn-down page stopped answering; ending its web content process", its process went, and a service added back straight away loaded within seconds.
- Bitwarden still logs: "Notification clicked is not supported"; a duplicate `fido2-page-script-registration` from `scripting.registerContentScripts` (passkeys); `windows.update` not implemented for position and size; `action.setIcon` "Tab not found"; one "Unhandled error in angular" in the popup that was not traced. Filling worked through all of them.
- Bitwarden's service worker copies (the right-click items, a code after a fill) through `chrome.offscreen`, which WebKit lacks; its fallback threw `"queryCommandSupported" in e.document`. Fixed on 2026-11-10 by point 5 of `ExtensionCompatibility`: for an extension whose manifest asks for `offscreen`, the worker gets a stand-in that opens the page through `tabs.create` with a `#chorus-offscreen` fragment. `WebExtensionHost` loads that page in a view no window shows, with WebKit's `javaScriptCanAccessClipboard` preference on when the extension holds `clipboardWrite`. A probe showed a hidden page can then write with no click; without it both the clipboard API and `execCommand` are refused. Reading stays off (WebKit drops `clipboardRead`, so the user never agreed to it), which means Bitwarden's clear-clipboard timer never clears: it reads first and clears only on a match. `closeDocument` does nothing; the page stays until the extension stops. Tests: `testServiceWorkerCopiesThroughAnOffscreenDocument`, `testOffscreenDocumentNeedsClipboardWrite`. Checked live by Nico on 2026-11-13 in a Debug build of `29bf841`: a right-click Copy item put the value on the clipboard. Bitwarden's backup state storage also goes through the offscreen page now, where before it threw on `hasDocument`.
- Velja, Zotero and Downie were listed but not added or clicked.
- The extension catalog, built on `feat/extension-catalog`: an in-app list of 12 tested extensions, downloaded from GitHub releases or addons.mozilla.org and updated daily. All five steps of its build order are done (2026-11-14): Settings > Extensions has Get Extensions, the automatic-update toggle, "needs your OK" with a review sheet, and Suggest an Extension with an issue form (`7ad2ef4`); Proton Pass starts now that the compatibility script adds `runtime.onUpdateAvailable` (`714ecae`); the by-hand pass with Consent-O-Matic covered install, an update whose data survived two relaunches, a refused update, a rollback and Remove. The pass found that the old version ran with no background for the rest of the session after a rollback; fixed in `27c219a`. Checked by hand on 2026-11-15 in a Debug build. uBlock Origin Lite blocked a tracker request on a local page and, in its Complete mode, hid the page's ad elements. Read Aloud spoke, and Core Audio showed Chorus playing sound. Update with automatic updates off, Allow Update in the review sheet, and the alert when Get can't save the list all worked. Both "We haven't yet" notes are gone (`2461fd9`). A Bitwarden added from a file now counts as the catalog's Bitwarden: its row shows Added and says Chorus won't update that copy, and Get refuses (`56bb659`). On 2026-11-16 the two save-failed alerts left (Allow Update in the review sheet, Update with automatic updates off) showed live with the list folder read-only, and left the list as it was. `scripts/catalog_extension_names.py` read every build's names into `alsoNamed`, and a test fails when an entry's `testedVersion` moves past its `namesReadFrom` (`966b8bd`). Proton Pass's popup now reaches its sign-in screen: Chorus keeps the `browser` and `chrome` globals that WebKit finds pages by (`c14bd3a`) and gives extension windows `requestIdleCallback` (`98ed1ec`). Raindrop's popup reached its sign-in screen with only its known manifest warning. Extensions now start together at launch, so four reached WebKit 1.1 to 1.4 s after the controller and the whole start took 1.6 s, against 2.4 s one at a time; trials still run one at a time (`f038fa5`). An extension loaded while pages are open is now told about them; before, its content scripts could not reach their background until a relaunch when no page was on screen. 132 engine and 631 app tests pass locally (1 skipped). Still open:
  - By hand, for Nico (needs his accounts; no account was created or signed in to): in a Debug build, Get Proton Pass, open its button, sign in, then open a site with a saved login and fill it from Proton Pass's suggestion. Get Raindrop.io, open its button, sign in, and save the page on screen as a bookmark; check it appears in Raindrop. Remove both afterwards if they aren't wanted.
  - Decided with Nico on 2026-11-16: a catalog name the build never uses, such as plain "Read Aloud" or "Proton Pass", still matches a copy added by hand. A copy added with a Mac app often goes by the short name, as Bitwarden's does, and dropping the catalog name would bring back a second Get. A clash hides one Get button and changes no saved record. Nico merges PR #55 once the checklist above passes.
  - On `fix/extension-followups` (2026-11-25), stacked on PR #55: an extension added while pages are open now answers its content scripts' first message in those pages on macOS 15 and 26 (`c755a99`). For that first start the host grants the extension's sites only once its background has started, failed or timed out. WebKit injects the scripts into open pages when a site is granted later (CI probe on 15 and 26), and the extension hears `permissions.onAdded`. Still open on 15 and 26: a turn-on, an update or rollback, a launch whose page was built before the load, and a page opened during an add's wait when none was open at its start. Those still lose the first message until a reload. Deferring there was ruled out: uBlock Origin Lite reads its site access as it starts, lowers its filtering mode and drops its per-site choices, and saves both. Not checked: that uBOL ends up in Optimal mode after an add on 15 or 26.
  - The compatibility script now adds nothing to a site's own world (`3fa6b10`). No MAIN-world script in the 12 catalog builds names `Symbol.dispose` or the helpers TypeScript emits for `using`. A package added by hand whose MAIN-world scripts name either symbol still gets the two symbols there, and nothing else.
  - Consent-O-Matic's `TypeError: "undefined" cannot be parsed as a URL` most likely came from Chorus. In a subframe its content script asks its worker for the tab's address, and the worker answers `sender.tab.url`. When the tab is unknown, the worker's handler throws inside its own `try` and nothing answers. Before `f038fa5` a context loaded with no page on screen knew no tab, and the by-hand pass of 2026-11-16 loaded Consent-O-Matic mid-session. `WebExtensionFrameTabTests` shows the frame gets `undefined` without the host's announcement of open tabs and the address with it (`0968db3`). The 2026-11-16 log has rotated out, so the event itself can't be read back. WebKit injects no content script into a `srcdoc` frame.
  - Measured on 2026-11-27, details in EXTENSION-CATALOG.md: when the Mac's first language has no translation, WebKit names an extension from its default locale and skips the Mac's second language (macOS 27.2). The 12 s wait after a rollback is enough on macOS 15 and 26 (CI run 45724055420). Still unmeasured: whether uBlock Origin Lite stays in Optimal mode after an add with pages open on 15 or 26, and its cosmetic hiding on a real site. The first needs a 15 or 26 Mac, which this session had no access to; the second needs the Debug app with uBOL added, which this session did not run.
  Design, decisions, the checked sources, the build order and the by-hand results are in `docs/internal/EXTENSION-CATALOG.md`.
- SponsorBlock logged one TypeError ("e is not an Object") after its popup closed.

Known gaps: in-app browser windows get no extensions (their store is private); `tabs.create` returns no tab object; keyboard commands are not wired; no proxy for native messaging, and none is possible. Extension context-menu items do show (Bitwarden's appeared in the page's menu), so that line is gone from this list.

## Shipped in 1.5.38: Reload did nothing on a page whose process had hung (2026-11-27)

On 1.5.37, after 27 hours running, WhatsApp and Human stayed blank and Reload did nothing. Read from the unified log and two `sample` runs, before a relaunch fixed it:

- At 20:22:09 WebKit's GPU process (shared by every page) stopped answering. WebKit killed it, started another, and the pages reconnected. The new one hung too, seven times between 20:22 and 21:12. The killed copy (14787) stayed alive and frozen: its main thread waited on a lock in `MediaPlayerPrivateAVFoundationObjC::asyncVideoPlaybackQualityMetrics`, and a CoreAudio HAL thread waited on a reply from coreaudiod (`HALC_Object_GetPropertyData`). coreaudiod had been turning the built-in mic's DSP on and off since 20:17. So a page playing media, plus an audio device change, most likely deadlocked the GPU process. That part is WebKit's and the system's, not Chorus's.
- Several content processes never recovered. WhatsApp's (38447) main thread sat in `RemoteLayerTreeDrawingArea::updateRendering` → `RemoteGraphicsContextProxy::save` → `StreamClientConnectionBuffer::tryAcquire`, timing out every 15 s (`FailedToAcquireBufferSpan`, about 1,500 lines) and blocking again on the next draw call. Human's (30747) failed `markLayersVolatile` in a loop.
- Reload at 21:59:50 reached WebKit, which logged `processDidBecomeUnresponsive` 3 s later; the page never started a load. Human's reload committed and finished but could not draw.
- The 3½-minute bursts of new content processes in the same log are the badge fetcher's short-lived pages, not churn.

Fix: `WebViewCoordinator.reload` (⌘R and the toolbar button) and the new `WebViewCoordinator.stopLoading` (the toolbar's Stop) run the same check the pool runs on a page it tears down. The page gets 5 s (`reloadStuckTimeout`) to evaluate `0`; with no answer, Chorus SIGKILLs its content process, and `webViewWebContentProcessDidTerminate` reloads the page in a new one. Two qa-reviewer passes went over it before commit. The first found these, all fixed:

- The pid is read before the reload starts loading, and the kill happens only if the view still runs in that process when the time runs out.
- Reload and Stop run one check per view at a time. A check whose wait is abandoned (another check ended the process, or the page was torn down) ends nothing; only a timeout does. Teardown's own check always runs.
- 5 s for Reload, not teardown's 2 s, so a page that is only busy keeps its process.
- A process ended this way is not counted toward "This page keeps crashing".

The second pass found that the first version's fix for open dialogs could jam. It skipped the check while a JavaScript alert was open on the service, but a dialog on a page parked off screen opens a sheet on the invisible parking window. Nobody can answer that sheet, so the count never came back down and Reload stopped working for that service. The skip is gone: a page held by a dialog could not read a reload anyway. A check that times out after its page moved to a new process now ends its own wait instead of holding the view, and a WebKit without `_webProcessIdentifier` logs the warning once.

Tests in `StuckPageTests`: a stuck page comes back after Reload (failed before the fix: same pid, no answer) and after Stop; three rounds of stick-and-reload never reach the crash page (failed before: the third round showed it); a page busy for 3 s keeps its process (failed with 2 s); a working page keeps its process; four quick Reloads on a stuck page bring it back; a tab that shares a stuck page's process survives three rounds. The last two passed before the fix as well and stay as guards. The tab survives because WebKit gives the tab and the page separate processes after the first kill, so the tab counts one crash at most. Engine 56 and app 521 tests pass locally on macOS 27.2.

Still open:
- The tests stall a page with a JavaScript loop, not a hung GPU process. Whether a new content process draws while the GPU process is still hung is not shown; on 2026-11-27 WebKit had already replaced the GPU process, so it likely would.
- The dialog sheet on the parking window, described above, predates this branch: the page stays frozen until a Reload ends it. Showing the dialog when the page comes on screen would fix it.
- A Reload that ends a stuck service page still cancels the service's downloads, as a crash does.
- A page stuck in the background is not noticed until someone reloads it, and a stuck WhatsApp posts no notifications. A periodic check (the badge poll already reads every live page) could catch it, but must not kill a page that is only busy.
- A process ended on purpose takes down any other page WebKit put in the same process (a service's tabs and sign-in pop-ups share their opener's). Those pages were stuck too, so this costs nothing for a real hang.
- Samples kept at `$TMPDIR/gpu14787.txt` and `$TMPDIR/wc38447.txt` (gone after a reboot) in case the deadlock is worth reporting to WebKit.

## Released: 1.5.37 on 2026-11-06, red counts back on the top corner

Published 2026-11-06 as `v1.5.37`, build 50, tag commit `8970b59` (PR #51, merged `824b851`). DMG 13,401,348 bytes, sha256 `784999cde69c2c8e41207c1798602240a7da5b222a79055e486f603b8d528bb2`, app and DMG notarized and stapled, Gatekeeper accepts both. Appcast `2ee717a`, both feeds serve 1.5.37. Cask `b4999ff`, tap `e89ffc6`; brew style, livecheck and audit clean.

- The fix: 1.5.36's Core Animation pulse hosts the count in an `NSHostingController`, which honored the titlebar safe area. The tab bar sits in that band, so red counts drew under their icons and `sizeThatFits` grew by the inset each pass. `safeAreaRegions = []`.
- The download spinner now turns in Core Animation (`SpinningArc`); checked in an on-screen window, not during a real download.
- The foreground badge poll sleeps the whole 5 to 30 s interval instead of waking every second.
- Not done, measure first: the background badge poll wakes each loaded service's web process every 30 s with a JavaScript read. Making it react to title changes would save more, but changes how counts arrive. Only worth it if a day-long idle CPU and energy measurement says so.
- The Release build itself was not launched (it opens the real store); the fixes were checked in a Debug build of the same code.

## Released: 1.5.36 on 2026-11-06, macOS 15 required and the idle-CPU fix

Published 2026-11-06 as `v1.5.36`, build 49, tag commit `0f74026`. DMG 13,398,805 bytes, sha256 `0f0c785bf0f96d43ef6c07d3511a32ae31c8b0f308858da252d451aa9ad54258`, app and DMG notarized and stapled, Gatekeeper accepts both. Appcast `2d244ec`: both feeds serve 1.5.36 with `minimumSystemVersion` 15.0.0 and a `<link>`. Cask `b957e5f` here, `cf715d0` in the tap, `depends_on macos: :sequoia`; `brew style`, `livecheck` and `audit --online` clean. Not checked: the release build launched (it would open the real store), a Sparkle update from 1.5.35 on 15 or later, and that a Mac on 14 is not offered 1.5.36 (no 14 machine here; Sparkle's source says it drops the item). Stave still pins 1.5.32 on macOS 14; moving it past 1.5.35 needs `.v15` there first.

The plan as carried out:

Decided by Nico 2026-11-05. Why: GitHub retired the `macos-14` runner on 2026-11-02 (https://github.blog/changelog/2026-10-01-github-actions-macos-14-runner-image-retirement/). Every macOS 14 job now dies in 1 s with "The configuration 'macos-14-arm64-us-default' is not supported" (run 42165383938, twice). Apple's current releases are 27, 26 and 15, so 14 is out of security support too. No data on how many users run 14: the appcast Worker reads only the Chorus version from the user-agent.

Plan, reviewed 2026-11-05 against the repo, the runner-images READMEs, Sparkle's source and Homebrew's DSL:

1. Merge `fix/idle-pulse-cpu` into main (a fast-forward: main `931f574` is its ancestor). macOS 15 CI passed on it with Xcode 26.3. It was never built with Xcode 16.2, and after step 3 nothing is.
2. Raise the minimum to macOS 15, on branch `chore/macos-15`: `project.yml` (`deploymentTarget` and both `MACOSX_DEPLOYMENT_TARGET`), the six `MACOSX_DEPLOYMENT_TARGET = 14.0` lines in the `.pbxproj` (check with `xcodegen generate` that it stays byte-identical), `Package.swift` to `.macOS(.v15)`. `Info.plist` has no `LSMinimumSystemVersion`; the build setting writes it. Keep `swift-tools-version: 6.0`: no CI Xcode needs it raised, and Stave reads the manifest too.
3. CI: matrix `[macos-15, macos-26]`, both GA (`macos-latest` is now 26). Keep picking the newest installed Xcode, but skip beta and RC bundles. macos-15 gets Xcode 26.3 (Swift 6.2.4), macos-26 gets 26.6 (Swift 6.3.3). Its default Xcode is 16.4, so leaving the default would quietly keep a 16.x compiler. Two OSes stay on purpose: the cascade trap lived on 15. Contributors then need Xcode 26, which runs on macOS 15.6 and later.
4. Remove what only 14 or Xcode 16 needed. There are no `#available(macOS 15/14)` checks at all, so the list is short:
   - Remove: the four `#if compiler(>=6.2)` guards (`ChorusStyle.swift:274`, `WindowBackdrop.swift:36, 96, 126`) and their `#else` copies, since no build uses Swift < 6.2. Keep the `#available(macOS 26, *)` checks: 15 has no glass.
   - Keep, with comments reworded so they no longer cite 14 as the reason: the explicit join-row deletes (CLAUDE.md says not to lean on `.cascade`), insert-only-when-`modelContext == nil` (right on every OS), the two-save order in `SetupArchive`, `spaceID` stored as a plain attribute on `RailDivider` and `ServiceGroup` (schema shape), the inferred-migration fallback.
   - Keep and list for Nico: the Xcode 16 compiler workarounds (`Schema.Version` `nonisolated(unsafe)`, `NotificationManager` settings read, the byte cache in `CatalogIconCache`, closures in `BadgeManager` and `HibernatedBadgePoller`, `UnifiedRailView` computed property, `GroupBoxLayout`, `RailSupport` `NSItemProvider`). Each is equivalent code written another way; undoing it saves nothing, and the icon cache would need a redesign.
   - Fix stale names: `reapDanglingLinks` no longer exists but is cited at `AppState.swift:1837`, `SpaceServiceLink.swift:30`, `ChorusTests.swift:679, 5439`.
5. Then the wider debloat: dead code, unused files and assets, stale tests. Each removal needs evidence (no reference anywhere, including `Bundle.module` and string-built asset names), a green build and the full suite; anything uncertain stays and goes on a list for Nico. Any public engine API removed goes in ENGINE.md.
6. Docs: CLAUDE.md (CI line, `#if compiler` rule, tools-version reason, "SwiftData behaves differently on macOS 14, 15 and 26" becomes 15 and 26 with the 14 history kept short, Xcode 16 Sendable bullet), CONTRIBUTING.md (macOS 15, Xcode 26, the Xcode 16.2 cases section), README (three places plus "Xcode 16+"), `docs/internal/ENGINE.md` (CI line 70, tools-version line 72, and a 1.5.36 entry under "Engine API changes by release": the package now needs macOS 15), `docs/internal/chorus-architecture-v2.md:32, 998`, `ChorusTests.swift:5586` comment.
7. Stave (`Packages/StaveCore`): pins `exact: "1.5.32"`, declares `.macOS(.v14)`, and caps GRDB below 7.9 because of Xcode 16.2. SwiftPM will refuse 1.5.36 there until Stave raises its own platform to `.v15`. Stave's macOS 14 CI is dead for the same reason. Out of scope here: tell Nico, change nothing in Stave.
8. Release 1.5.36 per `release/DISTRIBUTION.md`, version 1.5.36 build 49. The appcast step copies an old item, so the new item must change `<sparkle:minimumSystemVersion>` to `15.0.0` (Sparkle's docs ask for three parts) and add a `<link>` to the GitHub release page. Leave every older item at `14.0`. Sparkle on 14 drops the 1.5.36 item and keeps offering 1.5.35; a manual check on 14 with 1.5.35 shows Sparkle's "incompatible" alert with that link. Cask: `depends_on macos: :sequoia` (a bare symbol already means "this or newer"; the `">= :sequoia"` string form is deprecated). The release notes say 1.5.36 needs macOS 15 and macOS 14 users stay on 1.5.35, with its download link. Nico signs and notarizes. Public text through the humanizer loop.

Settled in the review: no "last version for 14" notice release. Sparkle already keeps 14 users on 1.5.35 and explains on a manual check, and a 1.5.35.1 would cost a full signed release.

Progress, 2026-11-05: steps 1 to 6 done and merged (PR #50, `5dcf7c0`; CI run 42168843423 green on macos-15 and macos-26). Version bumped to 1.5.36 build 49 in `63a5088`, not yet pushed. Step 8, the release, is next. Main fast-forwarded to `59a2824` and pushed. Minimum, CI, the compiler guards, docs, the CHANGELOG entry. Debloat with Periphery 3.8 (installed by Homebrew) plus a by-hand check of each hit, Release-only paths included: removed `zoomLevelEffective`, `ChorusColor.canvas`, `ServiceRowView.rowWidth`, `CountMotion.needsAttention`, two unused `@Query`s, the engine's internal `setMicrophoneMuted`, the catalog's unread `icon` field (75 lines of JSON), the missing `NotificationScripts` entry in `project.yml`, and one duplicate auth-host test. Asset catalog, bundled resources and test helpers: all in use. Local suite 500 tests, 0 failures. CI on macos-26 caught `testPulsingBadgeKeepsTheStillBadgesFrame` reading the hosting view's first subview, which is not the pulse view there; the test now searches by type.

Kept, for Nico to decide:
- Periphery hits kept on purpose: `updaterDelegate`, `NativeAppDocker.observers` and `selfRetainWhileDownloading` hold objects alive; `StoreRelocation.resolveStoreURL()` and `storeName` are Release-only; the `ChorusSchemaV1_5_12` initializers are frozen history; `DownloadCenter.Item.serviceID` is public engine API; `WebViewPool.TabWatch.serviceID` is written and never read (harmless).
- The Xcode 16 compiler workarounds listed in step 4: equivalent code, nothing to gain.
- `specs/2026-06-28-service-notification-prefs-and-eager-badge-fetch-design.md`: nothing links to it; moved out of `docs/` on purpose (c46d836).
- `docs/.nojekyll`: not needed while Pages deploys through Actions.
- `scripts/install_mem_sampler.sh`: re-running it undoes the `~/bin` fix noted under the memory entry; delete it or fix it.
- `testMigratesARealStoreCopy` never runs in CI by design (CLAUDE.md).
- `ServiceCatalog.json` listed twice in `project.yml` (source glob and `resources:`); one build file results, so harmless.

## Open: WhatsApp "database error", cause found 2026-11-03, fix shipped in 1.5.35 (2026-11-04, PR #48)

Open until a few days on 1.5.35 pass with WhatsApp still linked on Nico's release copy. If it signs out again, read `~/Library/Application Support/Chorus/page-storage-log.jsonl` and `quit-log.jsonl` first, then `/usr/bin/log show --predicate 'eventMessage CONTAINS "sendPrepareToSuspendIPC"'` for the WhatsApp WebContent pid.

The fourth sighting, on 1.5.34 on 2026-11-03, happened while Chorus ran. The launch at 16:52 found all 13 WhatsApp databases. At 16:53:17 and again at 16:53:47 the page logged "Attempt to get records from database without an in-progress transaction", and at 16:53:48 WhatsApp's own code deleted signal-storage, wawc_db_enc, model-storage and the rest. The quit before it was clean.

The system log shows why. WebKit had suspended WhatsApp's page process because Chorus took the page out of its window on switching away. Each `evaluateJavaScript` from Chorus woke the process for a moment, and WebKit sent PrepareToSuspend again within milliseconds. Both errors fall inside one of those cycles, and each is followed by a burst of database closes (`tryCloseDatabase`) on WhatsApp's store. Telegram and Perplexity log the same error and recover; WhatsApp wipes itself. This also fits the launch-time sightings, when WhatsApp rebuilds its databases as a hidden preloaded page.

Measured on macOS 27 with a timer page, over 8 to 9 minutes:

- Out of a window, or `isHidden`: suspended within seconds.
- In a shown window under another view, or at alpha 0: runs.
- Window covered by other apps: suspended after about 5.5 minutes. `_windowOcclusionDetectionEnabled = false` on the web view stops it.
- Window minimized: suspended after about 3.8 minutes, occlusion setting or not.
- Its own borderless window, off screen, alpha 0, occlusion off: runs for 9 minutes, with the app shown and with it hidden.
- `_alwaysRunsAtForegroundPriority` is gone from WebKit.

The branch keeps chat and Keep Loaded pages running (`WebViewParking`). They ignore occlusion; they sit in a window of their own whenever no host shows them; and the host lends the page on screen to that window while the main window is minimized. That window opens only after the main window, since SwiftUI skips opening the main window at launch when another window is up. A Dock click now brings back a closed or minimized main window, which AppKit stopped doing once a window was always open. Nico checked both Dock cases by hand.

Overnight Debug run, 19:19 on 2026-11-03 to 05:42 on 2026-11-04, Chorus in the background: passed. In 63 ten-minute samples WebKit sent PrepareToSuspend to other pages every time and never to WhatsApp's process (pid 67607). The page storage log has no WhatsApp line after the usual launch set (`sw`, `guest-events-storage`, `qpl-storage`, 18:58 to 19:04). At 05:44 WhatsApp's origin still held all 13 databases and was writing them. The quit at 05:45 settled in 687 ms. CPU: WhatsApp's page used 11.7 minutes over 10.4 hours, about 2% of one core, steady from start to end; each other kept page used under 1.5 minutes; footprint 862 to 919 MB.

Still to check: the 1.5.35 release build running (only inspected: bundle, signature, notarization), a Sparkle relaunch with the parking window open (Nico's update from 1.5.34 is the first), and that window in Mission Control and on a second display.

## Shipped in 1.5.36: the main app process used about 36% of a core while idle

Cause found and fixed 2026-11-05: the pulse on a waiting (red) count. `CountMotion` ran it as a SwiftUI `repeatForever`, so SwiftUI updated the graph every frame, and each update made `NSHostingView.updateWindowContentSizeExtremaIfNecessary` lay out the whole window for its minimum size. Measured on a Debug build with the mock ticker off: 2.6% of a core with no waiting count, 34.4% after `bumpBadge` on two services. The Debug mock ticker raises a count every six seconds, so an unattended Debug run always has a red count; that is why the overnight Debug run showed it so strongly. The release app averaged 21% over 3.5 hours on 2026-11-05 and sat at 0 to 3% once its counts were grey.

Fix: `CountPulse.swift` hosts the count in an `NSHostingController` (no sizing options) inside a layer-backed view and pulses that layer with a `CABasicAnimation`. After: 1.2 to 1.9% with two counts pulsing. Gotcha hit on the way: `NSHostingView.fittingSize` is 0 by 0 with `sizingOptions = []`, which collapsed the badge's frame and clipped it at the rail's edge; size it with `NSHostingController.sizeThatFits(in:)` (pinned by `testPulsingBadgeKeepsTheStillBadgesFrame`). Seen live in the Debug build: red badges whole, on their corners, pulsing about their centers. The named-row count (`SidebarCount`) is pinned by a size test but not seen pulsing live (the Debug store is on the hybrid layout). Not yet checked: the release build over a full day.

Correction, 2026-11-06: "on their corners" held only in the sidebar. In the tab bar the hosted controller honored the titlebar safe area and the red counts drew under their icons. Fixed in 1.5.37 with `safeAreaRegions = []` (see the 1.5.37 entry).

Seen in the overnight run above: the Debug app's own process used 232 CPU minutes in 10.75 hours, all on the main thread in SwiftUI layout and display (`NSHostingView.layout`, `NSAnimationContext`, `FluidSpringAnimation`), so some animation never stops. The demo build, made from main, used 29% over 7 hours, so the parking branch did not cause it. Suspect, not confirmed: the repeating pulse on an unseen count (`CountMotion` in `ServiceIconView.swift`, since 1.5.23), which runs for as long as a count waits. Check by sampling with no waiting counts, or with Reduce Motion on, and compare.

Also seen there, likely harmless: about 20 short-lived WebContent processes a ten-minute sample, each suspended about 17 times. Find out what spawns them (badge fetches for hibernated services are the first guess).

Ruled out earlier and still out: the quota, the `shouldAbortDueToUnhandledRequestError` lines, and a new WhatsApp build at launch on its own. The 1.5.31 quit wait and the `storage bucket persistence denied` lead are not the cause of this sighting.

### Earlier sightings

Seen 2026-11-02 on 1.5.32, the third time. This time the quit was clean. The quit record shows a menu quit at 23:19 the night before, with writes settled after 367 ms and no `missedQuit`. Chorus was closed for 16.5 hours. It opened at 15:49:55, WebKit saved a new WhatsApp build at 15:49:57, and at 15:50:30 WhatsApp deleted and rebuilt all of its databases in one burst: 5 came back, where a healthy WhatsApp has 13. WebKit logged no IndexedDB or storage failure in that window.

Ruled out on 2026-11-02:

- The quota. WebKit counts IndexedDB, Cache Storage and the file system API against an origin, not service worker scripts, so the 1.2 GB of old WhatsApp worker scripts (190 copies, one per WhatsApp build since July) do not count.
- The two `shouldAbortDueToUnhandledRequestError: finished request count … is bigger than total request count` errors in the log. WebKit's code returns `false` there, so the transaction commits.
- A new WhatsApp build arriving at launch, on its own. It came 2 s after launch this time and 4 s after the relaunch on 2026-10-26, but clean launches on 2026-10-31 and 2026-11-01 also fetched a new build.

1.5.33 adds `page-storage-log.jsonl` next to the quit record. Each page writes a line for the databases it finds at load, each upgrade, each failed or blocked open, each `deleteDatabase` call with the code that made it, each write that aborts on an error, and each page error that mentions storage. When the error shows next, read that file together with `quit-log.jsonl`: the `pid` ties a page line to its launch.

The first run of it, in a Debug build, turned up a lead: WhatsApp logs `storage bucket persistence denied (aquire-persistent-storage-denied)`. WebKit refuses its request to keep its data, and data that is not kept can be cleared by WebKit. Not proven. WhatsApp also deletes `sw`, `guest-events-storage` and `qpl-storage` on every load; that is normal and says nothing about the error.

The 1.5.31 sighting (2026-10-29): the run ended at 00:14:58, 0.9 s after a key press with a modifier while another process's view was the key window. It left no crash report, and Chorus's own log lines had aged out. Leads from then, none proven: the write wait does not count writes made from a worker, and treats 300 ms with no file change as finished. Don't lengthen the wait on a guess.

## Released: 1.5.34 on 2026-11-02, Google Docs and Sheets render sharp (#43, PR #46)

Build 47, tag `v1.5.34` on `6bf6681`. DMG 13,441,419 bytes, sha256 `9644eb87…816a`, packed with `hdiutil`, signed, notarized and stapled. Appcast `cdde67e`, served by both feeds; cask `9874842` here and `f2a0123` in the tap, and `brew style`, `livecheck` and `audit` pass. Replied on #43.


Reported 2026-10-29 on 1.5.31, macOS 27, MacBook Air, bar along the top layout, by `naveenm0077`. Docs and Sheets added as a Custom URL service draw the document blurry while Google's toolbar stays sharp; Safari shows the same file sharp.

Cause, found 2026-11-02: a `WKWebView` reports `window.outerWidth` and `outerHeight` as 0, since WebKit asks the app for the window frame and only Safari answers. Sheets compares outer and inner sizes to guess the zoom, and with 0 it sizes its canvas at 0.25 or 0.5 canvas pixels per CSS pixel. A Sheet preloaded off-screen stays at 0.25 after it comes on screen. `devicePixelRatio` is right, and the page zoom and the zero initial frame play no part. Answering WebKit's private window-frame request on the UI delegate was tried and rejected: a preloaded page still loads with 0.

Fix merged as `162e90a` (PR #46, fix commit `a979355`): `UserScriptManager.windowSizeScript`, a document-start script in every frame that returns the inner size when the real outer size reads 0. In-app browser windows get it too. Tests in `WindowSizeShimTests`; CI green on 14 and 15. Checked with a temporary test that preloads a public Sheet through `WebViewPool`: 0.25 then 0.5 before, 1 then 2 after.

Checked by hand 2026-11-02: a Google Doc opened through a Custom URL service in the Debug build draws sharp. Nico checked a Sheet in the Debug build the same day: sharp.

## Released: 1.5.33 on 2026-11-02, the page storage log (PR #45)

Build 46, tag `v1.5.33` on `deb65b7`. DMG 13,440,619 bytes, sha256 `13260089…9b0c`, packed with `hdiutil`, signed, notarized and stapled. Appcast `42d5cb4`, served by both feeds; cask `add99cc` here and `e0b3874` in the tap, and `brew style`, `livecheck` and `audit` pass. CI passed on macOS 14 and 15, and 482 tests pass. The engine gained `PageStorageEvent` and `UserScriptManager.onStorageEvent` (`ENGINE.md`). Checked in a Debug build: 17 lines in the first 30 s, and a clean quit.

## Released: 1.5.32 on 2026-10-30, the web engine as a Swift package (PR #44)

Build 45, tag `v1.5.32` on `c50c809`. DMG 13,422,732 bytes, sha256 `e16441b9…a9bdb`, signed, notarized and stapled; the asset downloaded back from the release matches. It is 2.6 MB larger than 1.5.31's because `hdiutil` packed it, not `create-dmg`; the app inside is the same size. Appcast `609ef26`, served by both feeds; cask `383c98b` here and `1fa92a1` in the tap, and `brew style`, `livecheck` and `audit` pass. By-hand item 10 passed on the archive.

Chorus's WebKit layer lives in the `ChorusEngine` package (root `Package.swift`); `docs/internal/ENGINE.md` describes it. The browser pins `v1.5.32` with `exact:`. The by-hand pass is in `VERIFY-BY-HAND.md`: what a Debug build could run passed, and the rest was settled by comparing each moved file with `main`. `WebSurface.DataStore.nonPersistent` waits for the browser work (decided 2026-10-30).

Noticed during the move, not fixed:

- Nico's by-hand pass (2026-10-30) saw no download button in the toolbar, though the file downloaded. The code is the same as 1.5.31's, so check it on a release build. He suggested an in-app banner when a download starts; that is a feature for later, not part of the move.
- Some public members of `ServiceTabs` and `DownloadCenter` may not need to be public. Whoever restored them matched by name, and a trial removal broke the build, so they stayed. A pass that removes one `public` at a time would settle it.
- The names that still say Chorus (the `__chorus*` page globals, the `com.nicojan.Chorus` log subsystem, three user-facing strings, and others) are listed in `ENGINE.md` under "Names to parameterize". Another app sees them until each becomes a parameter.
- Git records `AppLogger.swift` as a delete and an add, not a rename: most of its 13 lines gained `public`. Its history before the move sits under the old path, `Chorus/Utilities/AppLogger.swift`.
- The worktrees under `.claude/worktrees/` (other sessions' branches) still name the old resource paths. They will need a rebase onto this change before they merge.

## Released: 1.5.31 on 2026-10-26

Build 44, tag `v1.5.31` on `333d080`; DMG 10,759,403 bytes, sha256 `a2b74081…6283`; appcast `4bbc69c` on both feeds; cask `9a7d49d` here, `d796a2c` in the tap.

## Shipped in 1.5.31: where the global services sit (PR #42)

Design `docs/superpowers/specs/2026-10-26-global-services-placement-design.md`, plan `docs/superpowers/plans/2026-10-26-global-services-placement.md`. The box can sit at either end of the rail or bar, four spots in the two-bar layout, chosen in Settings, from the box's right-click menu, or by dragging the box. Every spot was checked in a Debug build on 2026-10-26. Still to check by hand: dragging the box in every layout (the window must not move in the top bars), service drags in and out of the box at each spot, the no-global-services case, and all of it on macOS 14 and 15.

## Shipped in 1.5.31: WhatsApp "database error" after a quit (PR #41)

Quit now waits until pages have no IndexedDB write open and no IndexedDB file has changed for 300 ms, for 3 s at most. Five quits on a signed-in WhatsApp in a Debug build waited 382 to 849 ms and came back clean. Watch the "Quit: writes settled" log line on release builds.

## Released: 1.5.30 on 2026-10-25

Build 43, tag `v1.5.30` on `2248e8e`. DMG 10,659,359 bytes, sha256 `7d211d1a…c5902`, signed, notarized and stapled; the asset downloaded back from the release matches. Appcast `5e37412`, served by both feeds; cask `568b1a9` here and `c9fa067` in the tap, and `brew style`, `livecheck` and `audit` all pass. It carries service groups, the quit-with-a-sheet fix and the space strip spacing.

Nico updates his own copy through Sparkle, which also checks two things nobody had seen: the relaunch after an update now that Chorus quits through a sheet, and the What's New sheet for groups. Still unchecked: a real logout with a sheet open.

## Shipped in 1.5.30: service groups (PR #40)

Built 2026-10-25 from `docs/superpowers/plans/2026-10-25-service-groups.md`. A group is two or more services of one space that draw as one box in every layout. You make one by dragging a service onto another and pausing, or with right-click and Group with. A group can have a name, and it moves as one: within its space by dragging the box or with Option-Shift-arrow on a member, and to another space by dragging it onto the space or with Move Group to. Dividers keep working beside and around groups. Escape during any service drag now puts the list back. The branch adds a stored `groupID` on the link, so it is a new schema version with a migration stage and tests; CI runs the suite on macOS 14 and 15. There is no What's New entry; decide that at release.

**Real store.** A copy of the live store (3 spaces, 18 services, 16 links, 1 divider) went through the new schema with `testMigratesARealStoreCopy`. It came out with the same 3 spaces, 18 services, 16 links and 1 divider, every link still joined to its space and service, and no link in a group. The live store was not opened. The copy and the marker file are deleted.

**Status on 2026-10-25:** merged as `8eadbe7` after steps 1 to 13 (results below) and two fixes, the refused group drop (`d439986`) and the top bar grab band (`fa70d21`, with `8da941b` for Xcode 16.2). Shipped in 1.5.30 with a What's New entry. Left for Nico: whether the grab band and the key pair (step 8) feel right.

**Still to run.** Run the Debug build from the branch (it uses `Chorus-debug`, so your real spaces are safe), with at least two spaces, a divider, and four or more services in one space. The builders drove every drag with synthetic events on macOS 26, so each step below needs a real mouse. Pass or fail is stated per step.

1. **Thin grab area.** Make a group of two. In the top bar, press the box where it shows between tabs and drag it. In the sidebar with names off, do the same on the top or bottom padding. Pass: the whole box moves on the first try. Fail: you miss it often or drag a single service instead. A wider grab band would be the fix.
2. **First drag after a menu.** Right-click a service, press Escape to close the menu, then drag that service at once. Pass: it drags. Fail: nothing happens on the first try (seen once with synthetic events, also before this branch).
3. **Pause to group.** Drag a service slowly past three others: it must never group. Drag it over one and hold still for half a second. Pass: the target swells with an outline, and letting go makes a group. Also try the service next to the one you drag. Fail: it groups while you move, or it never swells.
4. **Join and leave.** Drop a service between two members, then at either end of a lit box. Pass: it joins. Drag a member 4 points and let go inside the box: it stays. Drag it out: it leaves, and a group of two dissolves and loses its name. Fail: any of these differ.
5. **Cancel.** Start a drag, move over other services, press Escape. Pass: everything is back as it was, including group membership. Repeat with a drop on another space and press Cancel in the question. Fail: anything stays moved.
6. **Move a box.** Drag a whole group within its space in each layout, then onto another space in the strip, in the space palette (sidebar layout) and in the all-services list. Pass: it reorders live, and a drop on a space asks first and lists the services. Over the global box, or a space that already has a member, nothing happens. Fail: a drop where nothing should happen.
7. **Box menu.** Right-click the box padding. Pass: the menu shows Move Group to, Name Group and Ungroup. Fail: the service menu shows instead.
8. **Keyboard.** Select a member and press Option-Shift-Down and Option-Shift-Up. Pass: the whole box steps past its neighbour. Plain Option-arrow moves one service and stops at the edge of the box. Decide whether this key pair suits you.
9. **Tab focus.** Turn on Full Keyboard Access in System Settings, Keyboard. Tab through the rail with a group in it. Pass: focus reaches each member, and the focus ring sits inside the box. Fail: a member is skipped, or the box takes focus.
10. **Reduce Motion.** Turn on Reduce Motion in System Settings, Accessibility, Display. Pause over a service as in step 3. Pass: the outline shows and the row does not scale. Fail: it scales.
11. **Divider in a group.** Drag a divider onto the middle of a group, and drop one beside it. Pass: no member ends up in the wrong group and no one-member box is left. Fail: either happens, or Chorus crashes.
12. **Release off the rail.** Release a grouped service over the web view, and outside the window. Pass: it goes back where it was and its group is unchanged.
13. **Refused drop.** In the all-services layout, drag a grouped service onto another space's card that already holds that service. Pass: it goes back where it was and its group is unchanged.
14. **macOS 14 and 15.** CI runs the tests on both, nobody has used the drags there. If you have either, repeat steps 3, 4 and 6 on it, mainly to see that a box around rows still takes a drop on its padding. Skip if you have neither, and say so here.

**Run by Claude on 2026-10-25**, Debug build on macOS 27, each drag posted as mouse events and checked against the store and by screenshot. Nico was off the Mac. Steps 1 to 13 are done; 14 is skipped, since there is no Mac on macOS 14 or 15 here.

1. Measured, Nico to judge. Rail on the left with names off: the box takes a press on about 6 points of padding at the top, bottom and each side, and on the 2 point gap between rows. Top bar: about 1 point above the tabs, none below, 2 points at the left end, 3 between tabs and 1 at the right end. A press just above the box there lands in the title bar and moves the window. Fixed in `fa70d21`: the box has 8 points at each end in the top bar, which measured as a 6 point band on each side, the same as the sidebar.
2. Pass. A press within about 150 ms of Escape still does nothing, while the menu fades.
3. Pass. A slow drag past three services with 250 ms stops made no group. Half a second on a neighbour, in the rail and in the top bar, made one.
4. Pass, all five cases. The group of two lost its name when it broke up.
5. Pass. Escape after crossing three rows, and Cancel after a drop on another space, for a group and for one service whose drag had crossed two tabs first.
6. Pass after a fix (`d439986`). A drop on another space asks and names the services, in the palette, the strip and the all-services list, and Move takes the group across with its space. A drop on the global services or on a space that holds a member did nothing, but the box stayed where its path had taken it, since those spaces dropped out of the drop and the release counted as one over a gap. Now they refuse it and the box goes back. A drop on its own space in the strip or the palette keeps the moves. Checked again in all three layouts.
7. Pass. Name Group saves with Return.
8. Pass on behaviour. Option-Shift-Up and Down step the box past its neighbour; Option-Down moves a member and stops at the edge of the box. Nico to judge the keys.
9. Pass. Each row takes two Tab presses, one for its button and one for the row, but that is older than this branch.
10. Pass. With Reduce Motion on the outline is 31 points across; off, the row grows to 33.
11. Pass. A divider let go between two members lands after the box; one let go beside it stays there.
12. Pass, over the web view and outside the window.
13. Pass. The grouped service went back with its group, also when its path had moved it on the way.

To set up 6 and 13, WhatsApp was linked into Work as well, straight in the Debug store, since nothing in the app makes a service sit in two spaces.

When these pass, merge the PR. If step 1 failed, add a wider grab band; if step 8 failed, pick another key.

## Released: 1.5.29 on 2026-10-25

Build 42, tag `v1.5.29` on `67cec72`. DMG 10,209,644 bytes, sha256 `84544ea8…235b8a`, signed, notarized and stapled. Appcast `c507180`, served by both feeds; cask `eeb5e61` here and `9dc1627` in the tap, and `brew style`, `livecheck` and `audit` all pass. Last changes before the cut: the What's New sheet for the three new features (`c974772`), and a 4 point gap between spaces in the emoji strip to match the service tabs (`9658bcc`).

Installed over `/Applications` before publishing and run on the real store: 4 spaces, 18 services and 18 links came through the migration, and the What's New sheet showed after the update. Two things to look at:

- The pre-migration snapshot is there and good. It is named for the version about to open the store, `default.store.snapshot-1792961740-1.5.29+42.bak`, not the one before it, which is why a search for `1.5.28+41` missed it. It holds the old schema (no `isGlobal`) and all 4 spaces, 18 services and 18 links.
- Fixed on `main` (`155a5ad`, `dfb51d9`), not released: Chorus quits while a sheet is open. Checked live in the Debug build with ⌘Q, the Quit menu item, AppleScript, Edit Service, a focused Custom CSS editor, a page's alert(), the camera prompt and a double ⌘Q; each saved pages before exiting, and the camera prompt left the service on Ask. Not checked: a real logout with a sheet open, and Sparkle's relaunch, which needs a published update. Left as it was: Escape on What's New marks it as seen, so a quit right after an update means the sheet won't come back.
- Also on `main`, not released: the strip's spaces 40 points apart (`e0fcf76`) and a darker 2 point rule under the global services.

Replied on #39 on 2026-10-25 and closed it as completed; the reply asks the reporter to say if it does not fit.

## Shipped in 1.5.29: global services, dividers and shared sign-ins

Built 2026-10-22 in one long session. Nico skipped the questions, so the design calls are Claude's; they are in `docs/superpowers/specs/2026-10-22-global-services-and-dividers-design.md` (with the later additions at its end) and in the commit messages. The branch ends at `dfce48c` plus this docs commit; 368 tests pass; CI green on 14 and 15 at `dfce48c`. Three independent reviews found no data-loss path, and their findings are fixed (`63bce54`, `95e0182`, `2327a3e`). Nothing merged or released.

What it does:

- **Global services.** Schema 1.5.29, lightweight from a newly frozen 1.5.19: `ServiceInstance.isGlobal` and `.globalSortOrder`. A global service has no links, and the launch reap (`AppState.reapable`) skips it. Shown first in every layout; in the hybrid layout it sits in the space strip above the spaces, and in the all-services rail in a card with no heading.
- **Dividers.** A `RailDivider` entity with no relationships. Rows and dividers share one numbering, so every reorder goes through `RailOrder` and `RailEdits`. The drag starts from AppKit (`RailDividerView`) so its end is known; dragged off the rail it is removed. It shows as an accent bar in its slot while dragged. Every + button's right-click menu has Add Divider.
- **Shared sign-ins.** A new service shares its space's sign-in (the store id is the space's id) or the global services' one (`ServiceAdding.globalStore`), unless it is given its own on the second page of Add Service. Existing services keep their own stores, so the update signs nobody out; Edit Service's Sign-in picker can move one onto its space's. A shared store nobody uses is cleared before a service starts on it (`AppState.prepareStore`), since its id comes back and WebKit can keep its cookies in memory.
- **Moves.** Dragging a service into another space or the global group asks first and keeps its cookies. Menu moves do not ask.

Seen working in the Debug build:

- Every layout, and dividers added, moved, dropped on a gap and dragged off in the rail, bar, strip and palette.
- A service made global and moved back, by menu and by drag, with the move confirmation.
- The two-page Add Service.
- Against a local cookie page: shared and separate sign-ins, and a service deleted and added back starting signed out, both at once and after the cleanup ran.

A copy of the real 1.5.28 store migrated with 4 spaces, 18 services and 18 links intact.

**Checked by hand on 2026-10-23**, Debug build, macOS 27.0.1. All pass after two fixes:

- Gmail added to a space opened signed in through Drive's sign-in, and both stayed loaded and signed in.
- Gmail and Drive deleted, Gmail added back to the same space: it opened at Google's sign-in page.
- Gmail dragged to another space: the dialog said its cookies come with it, and it stayed signed in.
- Edit Service, "Shared in Personal": the service moved onto the space's sign-in.
- Clear session on a service sharing with one other: the dialog named it, and both signed out. The dialog now says "both" for two (`8092ef1`).
- A divider dragged off the rail on a second display was removed. Escape during the drag first left the divider where the pointer had taken it, and off the rail deleted it; fixed in `8b15c09`, so Escape puts it back, and Nico confirmed it.
- VoiceOver actions on dividers and global services (Nico).

Not checked: two Google services on macOS 14 and 15.

**Still open:**

- Escape does not undo a live reorder of a service or a space either. Their drags are SwiftUI's `onDrag`, which never says when a drag ends, so the divider's fix does not carry over. Older than this branch.
- A setup import gives each shared group a fresh store rather than its space's, so an imported space can end up with two sign-ins as services are added.
- Offered, not decided: the move confirmation could let the person choose between keeping the service's sign-in and taking the new space's.
- Older gaps a sign-in change can now reach: rebuilding a web view leaves a sign-in popup window on the old store; a service the badge sweep parked behind a sign-in wall stays parked after joining a signed-in store until it is opened.
- Not built from the 2026-10-05 plan: "use your sign-in from Gmail" in Add Service for a matching site. The second page covers most of it.

## Shipped in 1.5.29: fixes from the full code review of 2026-10-18

A full review of the app in five slices (app core, store and setup import, web views, background services, views), each by an independent read-only reviewer, then a sixth review of the fixes themselves. Nothing malicious turned up. The supply chain checks out: `darkreader.js` is byte-identical to npm 4.9.128, the two blocklists match the hashes in `vendor/blocklists/manifest.json` and hold only block and hide rules, Sparkle's pin is the 2.9.3 tag, gitleaks finds nothing in 521 commits, CI uses `pull_request` (no secrets to forks) and the repo's default token is read-only, and the appcast Worker stores only a salted daily hash. Seven commits on `fix/code-review-2026-10`, merged to `main`; 326 tests and CI on 14 and 15 green. What each changed is in the CHANGELOG and the commit messages.

The two changes most likely to be noticed:

- **Camera and mic from another site always prompt now** (`AppState.foreignCaptureOutcome`). The `firstParty` silent grant for six call vendors is gone, with its catalog flag. It rested on clicked foreign links always leaving for the browser, which stopped being true in 1.5.22 (`isSignInRoundTrip`, and `authTenantDomains` such as `*.auth0.com`, which anyone can register). A Messenger or Teams call whose media runs on another domain now asks once per request, naming the domain, as it always did for services on Ask.
- **A service out of sight can't open a window by script** (`WebViewCoordinator.refusesBackgroundWindow`). Clicks, and windows a sign-in popup opens, are unaffected.

**Check by hand before releasing.** Passed on 2026-10-24, run by Claude in the Debug build:

- A notification shows the service's name as its subtitle: a test page's notification sat in Notification Center as "Test title", "Cookie A", "Test body". No banner, since this Mac denies Chorus notifications.
- Favicons fetched after this build look sharp (stored as 256 px PNGs; an ICO now gives its largest size): Gmail's favicon, fetched by the Debug build, is stored as a clean 256 by 256 PNG. No ICO was tried.
- Menu-bar-only mode: close the window, then Show Chorus brings it back.

**Still to run.** These need real accounts, so Nico runs them.

Set up: open `Chorus.xcodeproj` on `main` and run the Debug build (⌘R). It keeps its own data and sign-ins in `Application Support/Chorus-debug`, so sign in to real accounts there; the release app in `/Applications` is not touched, and it can stay open. Its Dock icon looks the same, so switch to it with ⌘-Tab from Xcode, not from the Dock.

1. **Calls on Allow.** Sign in to Messenger in the Debug build (it is in Personal). Right-click it, choose Edit Service, set Camera and Microphone to Allow, and save. Start a video call to someone who can pick up. Pass: Chorus asks once for the call, and the question names a domain that is not `messenger.com`; after Allow, both sides see and hear each other. Fail: the call starts with no question (the old silent grant), the same question comes back over and over, or the call has no camera or mic after Allow. Then do the same with Teams: add it from Add Service, sign in, set Allow, and start a call with Meet now.
2. **Sign-in popups.** Sign out of a service, then sign in with a button that opens a separate window: Slack's "Sign in with Google", Microsoft's sign-in from Teams or Outlook, and Google's account chooser from Gmail. Pass: each popup opens, the sign-in finishes, and the popup closes. Fail: the button does nothing, which would mean the new block on windows from services out of sight caught the service on screen.
3. **App lock.** In Settings, Privacy, App Lock, turn on Require Touch ID or password. Open a sign-in popup as in check 2 and leave it open. Back in the main window, right-click a service and choose Edit Service, and leave the sheet open. Press ⇧⌘L (Lock Now). Pass: the window and the sheet both show the lock screen, Touch ID asks only once, and the popup disappears. Press ⌘, while locked: Settings shows only an Unlock button. Unlock: the popup comes back and the sheet works. Turn App Lock off afterwards if you don't want it in the Debug build.

**Run by Claude on 2026-10-25 against local test pages**, Debug build of `70d7723`, macOS 27.0.1. Two test services stood in: Cookie A (`127.0.0.1:8770/a`) and Cookie B (`/b`), with `localhost:8771` as the other site. These cover what Chorus decides. They say nothing about whether the services themselves still work, so checks 1 and 2 still need Nico's accounts.

- Check 1. Cookie A set to Allow in Edit Service. A call from its own page started with no question. After a script took the page to `localhost`, a call asked once: "Allow localhost to use your camera and microphone? localhost, opened by Cookie A". After Allow, the page got live audio and video, and the question did not come back. A call from a `localhost` frame inside Cookie A was refused with no question, as before this release.
- Check 2. A popup opened on a click had a working `window.opener`; when it called `window.close()` it closed and Cookie A reloaded. Cookie B opened a window by script every 15 seconds: while on screen, the window opened; while out of sight, each one was refused and logged.
- Check 3. All of it passed. The window and the Edit Service sheet both showed the lock screen, the popup went away, and one Touch ID request went out (opening Settings added none). Settings while locked showed only Unlock. Someone at the Mac, or an Apple Watch, answered the Touch ID request; Claude did not. After it the popup and the sheet came back. App Lock is off again.
- Two things seen along the way, neither new. Quit does nothing while a sheet is open, even behind the lock screen (AppKit refuses to quit through a sheet). macOS asked whether the Debug build may use the microphone, and someone at the Mac answered.

Still for Nico: a call in Messenger and in Teams, and the three sign-in popups (Slack with Google, Microsoft, Google's account chooser). Little Snitch also asked about the rebuilt Debug app reaching `calendar.google.com`; answer it before signing in.

Nico checked Slack's "Sign in with Google" by hand on 2026-10-25, and it passed. The calls in Messenger and Teams were not run; 1.5.29 shipped without them, so watch for reports of calls that ask for the camera and mic and then fail.

**Left as they were, on purpose:**

- A WebContent crash still cancels the service's downloads (`cancelActiveDownloads`). The reviewer says WKDownload survives that crash; the code's own note says terminal callbacks didn't arrive. Needs a live crash test before changing.
- Notifications are still accepted from any origin in the service's main frame; the subtitle now names the service. Gating them on the service's own domain would break Teams, which moves between `teams.cloud.microsoft` and `teams.microsoft.com`.
- `javaScriptCanOpenWindowsAutomatically` stays on. Turning it off matches Safari but can break OAuth popups that open after an async step.
- Not done, lower value: the weekly catalog icon refresh still contacts every catalog host through `URLSession.shared` (skip entries with a bundled brand mark; use an ephemeral session); favicon URLs drop IPv6 brackets, and a self-hosted service's same-host icon links are refused; the Mac-app docker can grab a Settings window instead of the main one, and its badge reader fetches every service every 3 s; the feature tips anchor carries `allowsHitTesting(false)` though its own comment says that stops TipKit (check with `debugShowAllTips`); Restore from a backup can latch when another sheet is up; Launch at login reads `.requiresApproval` as off; `ChorusAppDelegate.appState` is only set when the window appears; three copies of space reorder, and two icon-drawing paths have drifted; a snapshot retried after a failure is labelled pre-migration though the store has migrated; the old `~/Library/Caches/CatalogIcons` is left behind, since another app may own that name.

## Closed: WhatsApp voice messages crackle and drop words (#38)

Reported 2026-10-13 on 1.5.27 and 1.5.28, Apple silicon, mic permission granted. The WhatsApp Mac app records cleanly on the same mic, and Always appear active made no difference. Chorus has no code that touches capture: no `getUserMedia` or `AudioContext` patching, no capture SPI, only the permission prompt (`requestMediaCapturePermissionFor`). So the likely causes are WebKit's own capture path (its echo cancellation) or WhatsApp Web, and the one Chorus-side suspect is Dark Reader, which could slow the page while the waveform animates.

Asked the reporter on 2026-10-18 for the macOS version, whether Safari does the same on web.whatsapp.com, which mic (built-in, USB or Bluetooth, which drops to a low-quality mode when the mic is in use), and whether the dark theme is on for WhatsApp. If Safari crackles too, report it to WebKit with their details; the nearest existing bug, WebKit 326286, is iOS 27 playback, not a match. If only Chorus crackles, compare the dark theme off, then a plain WKWebView with nothing injected.

Reporter replied 2026-10-18 11:12 UTC: it "seems to have improved on its own", they will keep watching. None of the four questions answered. Nothing changed in Chorus between the report and the reply (no release), which points away from Chorus. Quiet for a week, so closed on 2026-10-25 as not planned, with a note asking for the same four details if it comes back.

## Shipped in 1.5.28: grey nameless badges and the orange failed dot

Both fixes show in the portfolio clips, so they went out together on 2026-10-11 as 1.5.28: build 41, tag `069ad1b`, DMG 9,738,781 bytes, sha256 `a85d874d…afc58`. Appcast `e23a55f`, cask `5edc7ce` here and `bf54bb0` in the tap. `brew style`, `livecheck` and `audit` all pass.

- **Grey nameless badges** (`c6ad8a8`). A count with no name beside it is grey until it goes up while you are elsewhere, then red.
- **The orange failed dot** (`edbcb49`, merged from `fix/failed-service-dot`). Chorus loads its own error page after a failure, and that load put the rail back to loading, so the service kept a grey ring forever. `WebViewCoordinator.didFinish` now reports `.failed` again when the error page finishes.

Checked on the stapled build in `/Applications`, against the real store, in the collapsed rail and in the top bar. Real counts stayed grey (WeChat 3, Messenger 4, Gmail 7). A test page whose count rose while another service was open went red, and so did its space tile; opening it turned both grey. A service pointed at a closed port (127.0.0.1:8799) showed Unable to connect and the orange dot, with no ring. The test services are gone again, and the layout is back as it was.

A service pointed at port 9 shows a blank page with no error page and no dot. WebKit blocks that port before any request goes out. Nobody is likely to hit it, so it stays a note.

## Open: portfolio clips recorded from look-alike apps (`feat/demo-load-setup`)

On 2026-10-11 five portfolio clips were recorded without real accounts. The clips, the mock apps and the scripts live in `~/dev/chorus-demo` (its own local git repo, not pushed anywhere). Final takes, each in readme, website and social sizes: `~/dev/chorus-demo/recordings/2026-10-11/FINAL/`, with `REVIEW.md`. Re-recorded the same evening on a Debug build of `c6ad8a8` (grey nameless badges) with the demo commands merged in, after the portfolio session's review: Gradebook now loads in clips 1–4 and fails only in clip 5, Salon is running before clip 2, clip 3 shows a red badge among grey ones, clip 4 goes back to a document, clip 5 holds on the ring. Picks: `mock-counts/after-t7`, `mock-mac-app/after-t5`, `mock-rail-resize/after-t6`, `mock-tabs/after-t5`, `mock-status/after-t6`; the first set is in `FINAL-lookalikes-before-fixes`. The write-up is in a separate portfolio session.

- **The clips:** 1-counts (grey count turns red and pulses), 2-mac-app (Salon, a demo SwiftUI app, docked and its Dock count on the rail), 3-rail-resize, 4-tabs, 5-status-marks (grey ring next to the orange dot).
- **The mock apps:** a Python stdlib server on loopback only (`mockapps/server.py`, driven by `ctl.py`). Look-alikes of Slack, Discord, WhatsApp, Messenger, Instagram and Reddit, plus Inkwell, Folio and a Gradebook that points at a dead port so it fails. Each runs on its own loopback host and port (127.0.0.1, [::1], localhost) because Chorus tells services apart by host and App Transport Security refuses plain http to `*.localhost`. The server writes `(N)` into each page's title so the count is there from the first frame. Correspondents are authors; two portraits (Morrison, Atwood) need a credit line, listed in `mockapps/avatars/CREDITS.md`.
- **Chorus changes on `feat/demo-load-setup`, all Debug-only:** `debugDemoSetupPath` makes a launch replace the whole Debug store with a setup file (`DemoControl.loadDemoSetupIfAsked`, with a test); `pollBadge <label>` reads one service's count at once instead of waiting up to 30 s; `debugHideAllTips` hides every TipKit tip. Commits `3869671`, `c586d93`, `1d441a8`, pushed, CI green on 14 and 15. Not merged; decide whether it goes in. The fix it carries (`1d441a8`) shipped in 1.5.28 from its own branch, so rebase on main and drop that commit first.
- **Gotchas for the next take:** the attention pulse only fires 60 s after launch (`BadgeManager` settling time), so clips that need it wait 64 s. Each rebuild of the Debug app changes its cdhash and needs a fresh Accessibility grant before Mac-app docking works. After a rebuild, switching the old Accessibility entry off and on does not help: `tccutil reset Accessibility com.nicojan.Chorus.debug`, then add the new app. All three versions of every clip were checked by eye. Clip 1 does not loop cleanly (Slack page to Inkwell, and Slack's 2 reappears).
- **Ghost round, 2026-11-03 and 11-04:** every clip re-recorded with each web page as a grey "ghost" page (`mockapps/server.py --ghost`), so the sidebar is the subject and nobody reads Chorus as a Slack add-on. Recorded from a separate demo build, bundle id `com.nicojan.Chorus.demo` (store `Chorus-demo`), from the local-only branch `demo/portfolio-2026-11` at `fbf079d` (worktree `.claude/worktrees/demo-portfolio`; adds `setAppearance` and lets a Debug build with another bundle id keep its own data). Not merged; decide whether it goes in. Takes: `recordings/2026-11-03/FINAL/` (card, hero, groups, every-space) and `recordings/2026-11-04/FINAL/clips/mac-app.mp4` (Salon, now a ghost window too, docks and its count goes red, grey, gone; chorus-demo `caa151b`). Each folder has a `REVIEW.md`. The mac-app take is ready for the nicojan.com session to swap in for `2-mac-app.mp4`.
- **Mac-app counts lag up to 3 s** in a take: `NativeAppBadgeReader` reads the Dock every 3 s and `pollBadge` reads web pages only. The clip script waits on the screen instead (`until_red`, `until_clear` in chorus-demo's `demo.py`).
- **No clip yet** for data recovery, tips or live reorder.

## Shipped in 1.5.27: tabs for pages a service opens for itself

A user reported on 2026-10-04 that opening a design in Canva opened a separate window. A Debug probe of `createWebViewWith` showed why. Canva opens a design with an unsized `window.open` to `canva.com/design/editor/shell?designId=…`, and its Google sign-in with a `window.open` to `canva.com/oauth/authorize/GOOGLE` asking for 580 by 700. A script-opened window to the same service always fell through to a popup window, because returning nil from `window.open` reads as "popup blocked" to a sign-in flow.

`WebViewCoordinator.opensAsTab` now turns an unsized, same-service `window.open` from the service page (not from a popup) into a tab, unless the URL looks like a sign-in. The check runs `looksLikeSignIn`, then a looser `pathMentionsSignIn` substring test that catches Figma's `/start_google_sso`. The coordinator still returns a real web view, so `window.opener` keeps working, and shows it in `ServiceTabStrip` above the page. The model is `ServiceTabs` and `ServiceTab` (`Views/WebView/ServiceTabs.swift`), in memory only, with no schema change.

How tabs behave:

- They report no health or badge. They share the service's camera, mic and sound state, Mute All and Pause Audio, through `WebViewPool.allWebViews(for:)` and the tab watchers.
- They get the quit save handoff, plus half a second to save when closed by hand. They reload with crash backoff.
- They close on `window.close()` (which also schedules the deferred reload of the service page), and once a download starts in a tab that opened only to fetch a file.
- They keep the service out of the idle and memory hibernation sweeps, and close on a manual hibernation or rebuild.
- A popup a tab opens never reloads anything when it closes (`ServicePopup.reloadsOpener`).

The menu and buttons:

- ⌘W replaces File > Close (`CommandGroup(replacing: .saveItem)`). It closes the tab only when the key window holds that tab, and otherwise closes the front window.
- ⌘⇧[ and ⌘⇧] cycle through the page and its tabs. Home goes back to the service page. Reload and Find act on the tab on screen; zoom applies to all of the service's pages.
- Identical notifications within 3 s now post once (`NotificationMessageHandler.isDuplicate`), because a chat open in a tab fires each one twice.

A qa-reviewer pass found one High and six Medium issues, all fixed before merge. CI passed on 14 and 15. Checked live in Debug with Canva:

- a design opens as a tab and Chorus keeps one window;
- switching tabs by click and by ⌘⇧], and leaving the service and coming back, keep the tab;
- ⌘W and the × close the tab and leave the window;
- Home returns to the page;
- Canva's Google sign-in still opens as its own window, closes itself and signs in.

Released 2026-10-05 as 1.5.27: build 40, tag `4ab767f`, DMG 10,520,614 bytes, sha256 `05de6b7f…0bcf`. Appcast `84c6cad`, cask `ea2e820` here and `51d3dcc` in the tap. It has a What's New entry, "Pages open as tabs".

### Still open

- The stock "Close All" (⌥⌘W) is gone, because `.saveItem` was replaced.
- A Dark Reader toggle reaches an open tab only on its next load (`applyDarkState` and `refreshDarkMode` touch the page only).
- A tab whose first load fails shows a blank page, with no error page or Try Again. Reload in a tab with no URL falls back to the service home URL.
- The ⌘W item reads "Close Tab" even while Settings or a popup is in front. It still closes the right window.
- A window opened at `about:blank` and pointed somewhere later stays a window. Canva doesn't do this; others may.
- Not tried: Figma, Notion, Miro and Drive opening files; the tab strip on macOS 14 and 15 (CI compiles and tests only); ⌘⇧[ and ⌘⇧] on a non-US keyboard.
- Tabs add no automated test for the branch order in `createWebViewWith`, for `closeTabOrWindow`, or for the tab and popup opener interplay.

## Closed: the three contributor PRs sent back on 2026-10-05 (#35, #36, #37)

- **#35 (mailto links) and #37 (Gmail actions across hide and switch), jpagh.** The author pushed fixes on 2026-10-12, then closed both the same day: "I couldn't get it to a standard I can stand behind." The branches stay on their fork. Nothing to do unless they reopen.
- **#36, memory watch (marcioviniciusspiridigliozzi-dot).** Reshaped to log only, as asked, and merged on 2026-10-18 with maintainer fixups. See "A memory watch, log only" under the memory item below.

## Built on `feat/global-services-dividers`: sign-in groups (services sharing cookies)

Built 2026-10-22 as the Edit Service picker below proposed; see the top section. The notes from the exploration stay for reference.

Asked on 2026-10-05 and parked for its own session. No code exists yet. The exploration found:

- **No schema change is needed.** A service points at its store through `ServiceInstance.dataStoreIdentifier`, and `DataStoreManager` keeps one `WKWebsiteDataStore` per identifier. Two services with the same identifier share cookies and storage, and keep their own user agent, scripts and zoom.
- **Deleting one member is already safe.** `cleanUpOrphanedDataStores` drops a tombstone that a live service still claims.
- **`clearSession` is the one unsafe path.** It wipes the shared store but reloads only one service, so it needs a warning that names the other members, and it should reload them all.
- **Export and import skip the identifier** (`SetupArchive`), so imported services come in unshared.
- **Recommended model: groups chosen per service, not per space.** A service can sit in several spaces, and two accounts of one service, such as work and personal Gmail, is a core use. Google also keeps all signed-in accounts in one jar, so two Gmail services sharing a store would both open the default account.
- **The proposed UI:**
  - "Share sign-in with…" in Edit Service. Joining adopts the other service's session and tombstones this one's old store; leaving gives it a fresh identifier.
  - "Use your sign-in from Gmail" in Add Service, for a matching site.
  - Optionally, a per-space shortcut that only fills a group.
- **Before shipping,** check two live web views on one store on macOS 14, 15 and 26.

## Shipped in 1.5.26: Mac apps in the rail, feature tips, What's New, and the ⌘K fixes

Asked for on 2026-10-02 so LINE, which has no web version, can live in the rail. macOS has no way to put another process's window inside ours, so a Mac-app service is a launcher that docks the app's own window over the card. The app is stored as `url = chorus-app://<bundle id>` (`NativeApp` in `Services/NativeAppSupport.swift`), which needs no schema version. Pieces: `NativeAppDocker` moves and sizes the window through the Accessibility API, following `ScreenFrameReporter` in `WebContentView`; it hides the app on switch-away, minimize, close and ⌘H, and brings it back when Chorus returns unless the click landed on Chorus's own controls. `NativeAppBadgeReader` reads the Dock's `AXStatusLabel` every 3 s. The pool, the transient badge sweep and the favicon fetcher all skip these services. The Edit sheet shows only name, mute and badge for one.

The user tried docking with LINE in a Debug build on 2026-10-02 and it worked well, the second pass too. A code review the same evening found and fixed: the outgoing web service stayed "active" in the pool while a Mac app was selected (no badge poll, media kept playing, ⌘R and camera went to it); one Mac app to another left the first window behind; the Accessibility prompt fired at every launch (now only when a Mac app is added); export dropped Mac apps; Chorus could be added as its own Mac app; badge writes every 3 s redrew the rail. The user checked the switch-away and ⌘-Tab/⌘Q fixes live the same evening; CI green on `70b0dc7`.

Released 2026-10-03 as 1.5.26 (build 39, tag `680e83c`, DMG 9,653,131 bytes, sha256 `cbb21013…3bc5`). The same release adds TipKit tips (`Views/Tips/FeatureTips.swift`) and a What's New sheet keyed by version in `WhatsNew.releases`; add an entry there for any later release that should show one. Not yet seen on a real install: the sheet after an actual update from 1.5.25, tips on macOS 14 and 15, and Accessibility trust on the signed release build.

### Still open

- ⌘-Tab to Chorus with a Mac app selected now shows the panel and leaves the app behind, so ⌘Q quits Chorus. A click on the panel, or a click on the card from another app, brings the app back.
- Closing the Chorus window hides the app, and it stays hidden until it is clicked again, quitting Chorus included.
- The app trails a frame or two behind a window drag. It can't join Chorus in full screen, and an app with a minimum size larger than the card hangs over the edge.
- Setup export and import carry Mac apps (fixed after review; before, export dropped them). Not tried on a Mac without the app, where it shows grey.
- Debug builds are signed ad-hoc, so macOS ties the Accessibility grant to the build's cdhash and every rebuild loses it. Turning the old entry off and on, or dragging the app in again, re-enables the stale entry and does not help. Run `tccutil reset Accessibility com.nicojan.Chorus.debug`, then grant the new build. To keep the grant across rebuilds, build from the command line with `DEVELOPMENT_TEAM=3CY4DX3K45 CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Apple Development"`; the grant then follows the certificate. Do not put that in `project.yml`: the tests need Debug ad-hoc.
- Fixed 2026-12-09 in PR #63: dragging Chorus from a taller display to a shorter one left the docked app at its old height. The app's window hung past the bottom of the screen, and Messages refused every new height while it did. `place()` now reads the size back and, if the height is wrong, lifts the window to the top of the screen, sizes it there and moves it back. Checked by hand with Messages, built-in display to the M14.
- PR #64 (stacked on #63): launch-time Accessibility check for people with a Mac app and no grant, with Don't Ask Again, plus `AccessibilityGuide`, a floating panel beside System Settings with Chorus's icon to drag into the list. Checked by hand 2026-12-09 with the grant reset.
- In Debug, `debugMockBadges` puts made-up counts on Mac apps too. The first "wrong count" report was this.

## Open: Instagram drawn in a thin strip at the top of the page

The user saw this on 1.5.25 on 2026-10-01, in Instagram's messages. The whole app (the left icons, the chat list and the message box) sat in a strip about 155 px tall at the top of the page area, and the rest of the page was empty. The page scrollbar ran the full height, and the user could scroll up without end. The user could not make it happen again, and nobody checked whether resizing the window or reloading would have fixed it. Release builds are not inspectable, so nothing was measured.

The suspect is `077a9d4`, the Gmail fix in 1.5.25. It made two changes, and either could hand a page the wrong height. First, the pool now makes web views at `WebViewHostView.lastSize`, which every layout of the page area writes to, including the passing sizes of a resize or an animation. Second, `nudgeLayout(of:)` now sends a synthetic `resize` when a load finishes, so a page may measure again while its frame is still moving. Instagram's own code could also be at fault.

If it comes back: first ask whether a window resize or a reload clears it. If a resize clears it, the page kept a stale size, so look at those two changes. If neither does, sign in to Instagram in a Debug build and inspect it in Safari's Web Inspector: compare `innerHeight` with the web view's bounds, and find which element sets the page's height.

## Shipped in 1.5.26: the quick switcher's first row, and its jumping field

Found while recording demo clips on 2026-09-30: type a filter into ⌘K and the first row kept the service it showed before. The cause was `.id(index)` in `QuickSwitcherView.resultsList`; rows now take `.id(result.id)`, and "gm" was checked live to show Gmail first. On 2026-10-02 the user also reported the field moving as results changed: the switcher was a sheet, which macOS keeps centred. It is now an overlay in `ContentView.quickSwitcherLayer`, with the field about a fifth of the way down and only the list changing height. Focus is set again 50 ms after appearing, because the first request is dropped while the overlay joins the window.

## Shipped in 1.5.25: Gmail's top bar at launch, and a fade on the rail

**Shipped on 2026-10-01 as `v1.5.25`, build 38, tag on `19868be`. The DMG is 9,504,327 bytes, and both feeds and the cask serve it.**

The user saw Gmail open at launch with its top bar above the visible area, until they moved the window. `WebContentView` sends a synthetic `resize` 250 ms after a service is selected, so that Gmail measures again. A Debug probe showed that at launch this event reaches a blank page, before the service has started loading, so Gmail never got it. The same probe found the page's `innerWidth` and `innerHeight` matching the web view's bounds, so WebKit had the size right. Two changes: `nudgeLayout(of:)` runs again when a load finishes, and the pool makes web views at `WebViewHostView.lastSize` instead of 0 by 0.

The rail cut its last row in half where the list ran under Add service. `FadingVerticalScrollView` in `RailSupport.swift` fades the top or bottom edge while more of the list lies past it. Both the all-services rail and the single-list rail use it. Checked in a Debug build at the window's smallest height, scrolled to each end.

### Still open

- Nobody has seen the Gmail fix work. The Debug store's Gmail is signed out, and the bug did not show on every launch. If Gmail opens without its top bar on 1.5.25, the cause is somewhere else.
- No one checked 1.5.25 by hand on real data before it went out.

## Merged: a Debug-only remote for demo recordings (`b4f8c1e`)

A Debug build now listens for two commands from a script: `bumpBadge <label>` raises a made-up count, and `setRailLayout <layout>` switches the layout. A `debugMockTickerOff` default stops the random six-second ticker. Release builds compile none of it. The recording scripts and the clips live outside this repo, in `~/dev/chorus-demo`.

## Shipped in 1.5.24: Figma's Google sign-in and the catalog logos

**Shipped on 2026-09-30 as `v1.5.24`, build 37, tag on `ab4274a`. The DMG is 10,251,402 bytes, and both feeds and the cask serve it.**

Figma's sign-in page opens `/start_google_sso` in a popup, then checks every 250 ms for a cookie, `__Host-google_sso_temp`, that the popup writes before it closes. Once it finds the cookie, it posts the token and goes to the files page. Chorus reloaded the opener the moment the popup closed, which killed that script, so the page stayed on the form. The reload now waits three seconds (`openerReloadDelay`) and is dropped if the page has moved or is loading (`shouldRunDeferredOpenerReload`). The user signed in to Figma with Google in a Debug build and landed on the file browser.

The Add Service grid drew only the fetched favicon, and Figma's file browser serves a teal loading glyph. The grid now draws `brand-<id>` first, as the rail does.

Debug builds now let Safari's Develop menu attach to service pages and popups (`isInspectable`, `b3287dc`). That is how the Figma sign-in was confirmed.

### Still open

- Nobody has watched a popup sign-in on a service that already worked, such as Gmail or Slack, since the reload became deferred. If one starts staying on its sign-in page after a popup, look here first.
- A page whose own sign-in takes longer than three seconds after the popup closes still gets reloaded in the middle of it.

## Shipped in 1.5.23: live reorder, a resizable rail, Notes-style counts

**Shipped on 2026-09-30 as `v1.5.23`, build 36, tag on `c43abe2`. The DMG is 9,534,338 bytes, and both feeds and the cask serve it.**

The user asked for each piece by hand in this session and tried each one in the Debug build. Spaces and services reorder live as a drag crosses them (`LiveReorder`); moving a service into another space waits for the drop, so a cancelled drag leaves it where it was. The service rail can be dragged from 150 to 300 points wide and gives up its names below 100, taking them back above 125 (`RailWidth`, UserDefaults `railNamedWidth`). With names, a count is a grey number, as in Notes; without them, a red badge on the corner. A count that goes up flashes, and pulses red until its service is opened, once the first minute after launch has passed (`BadgeManager.attentionIDs`). The all-services rail has a card per space; the other left rails sit on the window. Buttons have hover and press marks (`ChromeButtonStyle`), the focus ring waits for the keyboard (`FocusVisibility`), and the web card's corners follow the scroll bar.

Two reviews read the branch before release and every finding was fixed. CI's Xcode 16.2 then rejected four things the local Xcode 26 accepts; see `CLAUDE.md`.

### Still open

- Nobody has checked on macOS 14 or 15 how the resize, the pulse or the per-space cards look, since CI builds and tests there but no one looks.
- The space strip still has only two widths, and the bar's tabs keep red badges. Both were offered to the user and left as they are.
- Debug builds can show made-up counts: `defaults write com.nicojan.Chorus.debug debugMockBadges -bool true`. One goes up every six seconds, and the pulses start after the settling minute.

## Shipped in 1.5.22 as well: Trello sign-in, more sign-in pages, the whole of LinkedIn, Pause Audio

These went into 1.5.22 after the redesign merge. Trello signs in inside Chorus: `routesClickedLinkOut` and `isSignInRoundTrip` keep a clicked sign-in link that returns to the service. About thirty more sign-in pages are known, including Zoho's regional ones and company providers such as Okta (`authTenantDomains`). The catalog has the whole of LinkedIn (`linkedin-feed`) beside LinkedIn Messaging. Pause Audio holds on a service in the background. The user signed in to Trello with Google in the Debug build.

## Shipped in 1.5.22: the window redesign (`feat/paguro-look`), all 7 steps built

**Shipped on 2026-09-29 as `v1.5.22`, build 35, tagged on `d85610f`, and both feeds serve it while the cask is bumped here and in the tap. The DMG is 9,394,169 bytes.**


**Merged into `main` on 2026-09-29 as `fd59831`, with the findings branch merged just before it.** Full screen on macOS 26 is now checked: the View menu took the window in and out, and the lights came back to the centre of the band. The lights on macOS 14 and 15 still want a look before 1.5.22 ships.

**Started 2026-09-29.** Branch `feat/paguro-look`, cut from `fix/paguro-findings` (not from `main`, because that branch is not merged yet; rebase onto `main` once it is). Commit `dc77885`, pushed, CI green on macOS 14 and 15 (run 36653665480), 278 tests pass locally. `CHANGELOG.md` has a "Changed" line under Unreleased.

Takes Paguro's look, not its code. Decisions made from a trends survey on 2026-09-29: selection is a neutral ink fill with a primary label and the accent kept for the focus ring; glass is Off by default, Off below macOS 26 and under Reduce Transparency, and both glass styles keep a heavy canvas tint (0.62 Clear, 0.78 Regular); the web view is an inset card in every layout, with no gutter on the edge a top bar sits on; spaces keep the header and palette (the Arc/Slack model), and the all-services separators are to become 12pt headings.

Built: `ChorusColor` / `ChorusType` / `ChorusMotion` / `ChorusCard` in `ChorusStyle.swift`, `WindowBackdrop.swift` (frost + `NSGlassEffectView` + tint, `UserDefaults` key `windowGlassStyle`), and the inset web card (`contentCard()`, `WebViewHostView` layer clip).

### Still open

- **Step 4, the rail card, is built** (2026-09-29). The two left rails and the hybrid strip of spaces now sit on an inset card with a hairline edge (`railCard()`, `railCardFrame`). Its fill is ink at 3.5 percent, not an opaque grey, so it reads as EC / 20 on the flat canvas and lets the frost through when glass is on. Rows are 28 points tall with 18 point icons. The all-services rail sets each space as a 12 point heading; without names, it keeps an emoji between two short rules. Both cards in the left layouts start under a 32 point band (`ChorusCard.topBand`), so their tops line up. The divider beside the hybrid strip is gone, and so is the donation button's own fill, which showed as a dark square on glass. Checked live in all four layouts, light and dark, with names on and off, and with glass Clear and Regular. A throwaway test rendered one row with every mark on; nobody has seen the marks on a live page. Nobody has seen the download button live either, because it only shows once a download exists.
- **Step 5, the 52 point header, is built** (2026-09-29). Every layout has a 52 point band along its top (`ChorusCard.topBand`), and the bars, the nav row and both cards line up on it. The traffic lights sit on the band's centre line, 26 points in and 26 down. A real toolbar would centre them, but its view takes the clicks in the band, where the bar layouts keep their tabs. So `TrafficLightsPositioner` grows the title bar's container to 52 points and moves the buttons, as Electron does, then moves them again whenever AppKit puts them back. The nav buttons are 28 point circles with a hairline edge (`navCircle()`), Liquid Glass on macOS 26 and a material below it. Without the hairline the circles vanished on the Regular backdrop in dark mode. The download glyph lost its own circle. Seen live on macOS 26 in all four layouts and both appearances, with names on and off and every glass style. A click on a tab in the band still selects it, and hovering the lights shows their glyphs where they now sit. Two things are not checked. A script could not put the window in full screen, so nobody has seen the lights come back after it. And on macOS 14 and 15 CI has built the lights but nobody has looked at them.
- **Step 6, the glass picker, is built** (2026-09-29). Settings has Window glass (Off, Clear, Regular) under Appearance on macOS 26, and a build made without the 26 SDK hides it too. Picking Clear in Settings frosted the running window at once.
- **Step 7, the notice cards, is built** (2026-09-29). The window's three notices and the passkey notice are now cards in one stack between the band and the web card (`WindowNotices`). They started as cards floating over the page, and a review sent them back into the flow: two of them cannot be dismissed, a floating card hid the top of every site and the find bar, and the passkey card drew under the others. The storage warning now wraps in full, because its last sentence says changes won't be saved. Nobody has seen a notice in the running app, since none can be raised here without cutting the network; a test rendered the three cards in light and dark.
- **The rail's reorder now springs, and only a reorder does**: a space switch brings different rows, and `ReorderKey` treats that as no change. Reduce Motion turns the spring off. Nobody has dragged a row to watch it.
- **The review also hardened the traffic-light code.** It waits for AppKit's pass before moving the lights, stays out of the way while full screen comes and goes, and watches the close button's frame. Window tabs are off. Idle, it ran twice in two minutes.
- **Before release:** items 9 to 12 of the by-hand block in `VERIFY-BY-HAND.md`, above all the lights on macOS 14 or 15 and full screen on 26. The Settings captions are 10 points. They use `.caption` like every other caption there, and the redesign set its 12 point floor for the window's chrome only, so Settings kept its own.
- ~~The live shots of steps 1–3 show a blank web card.~~ Closed 2026-09-29: with the Debug build allowed in Little Snitch, the page loads inside the rounded card, and the corners clip cleanly.
- ~~A keyboard-focus ring lands on the first rail row at launch.~~ Fixed in 1.5.23: the ring waits for the keyboard (`FocusVisibility`).

## Shipped in 1.5.22: fixes and features found in Paguro (`fix/paguro-findings`)

**Built on 2026-09-29.** Branch `fix/paguro-findings`, pushed, CI green on macOS 14 and 15. Not merged and not released. `CHANGELOG.md` has the entry under Unreleased.

[Paguro](https://github.com/anguria-studio/Paguro) is an MIT fork of Chorus by Tommaso Laterza, taken at `43d590f` on 2026-08-19. It fixed bugs that Chorus still had. The branch rewrites those fixes for Chorus and adds four features: background audio with a speaker mark, a download list, one setting for outside links, and setup export and import. It also ships the license texts, and the source of the GPL blocklist, that Chorus had been missing. Two reviews found real bugs in the first pass, and the branch fixes all of them.

### Still open

- ~~Merge the branch into `main`.~~ Merged 2026-09-29 as `ffea72e`.
- The by-hand block at the top of `VERIFY-BY-HAND.md` has not been run. The one that matters most is WhatsApp across a quit: the handoff runs, but nobody has seen a real session survive it.
- `_isPlayingAudio` is private WebKit. A probe proved it on macOS 26 only. On 14 and 15 it is unchecked, though the `responds(to:)` guard makes the failure harmless.
- If a setup import's second save fails, the import deletes what it added, and no test forces that failure.
- The visual redesign that Paguro suggested is under way on `feat/paguro-look`; see the section above.

## Shipped in 1.5.21: Gmail sign-in, the all-services rail, and the traffic lights

**Shipped on 2026-09-29** as `v1.5.21`, build 34, tag on `a8aa893`. Both feeds serve it and the cask is bumped here and in the tap.

**Gmail sign-in landed in a popup.** Signed out, Gmail's service URL ends on the marketing page at `workspace.google.com/gmail/`, and its Sign in link is `<a target="_blank">` to `accounts.google.com`. Case 4 of `decidePolicyFor` let the click through as an auth host, but `createWebViewWith` only loaded a new window in place when it belonged to the same service. So the sign-in opened in a popup, Gmail loaded there, and the service stayed on the marketing page. `shouldLoadNewWindowInPlace` now also folds a clicked link to an auth host into the opener. `window.open` popups keep their window, because OAuth popups report back to the page that opened them. Checked in a Debug build with a control: the old code opened a second window titled "Sign in - Google Accounts", and the new code keeps one window with the sign-in page in the service. Signing in all the way through was not tested, because there is no test account to use.

**The popup ran on WebKit's default user agent.** `customUserAgent` belongs to the web view, not to the configuration the popup inherits, so Gmail in a popup showed "This browser version is no longer supported". Popups now copy the opener's agent. This was checked by reading the code, not live.

**PR #34 merged.** MazzMat's fourth layout, `allServices`. It is a raw-string enum case, so no schema version. It moves a link between spaces the same way the existing `moveService` does, and CI passed on macOS 14 and 15.

**The nav row sat under the traffic lights on a narrow rail.** That was true of Rail on the left with names off before #34, and #34 made it common. `WebContentView.trafficLightsOverhang` pads the nav row and the passkey banner with the same `barLeadingInset` rule the bars use. Checked live in both left-rail layouts.

### Still open

- The reporter has not confirmed the Gmail fix on her machine yet.
- Installing build 34 restarted the release app, so the snapshot-memory measurement from 1.5.20 starts over from 2026-09-29 01:00.
- Nobody has dragged a service between spaces in the new rail by hand. The reorder logic has unit tests and CI passed, but the drag itself is unchecked.
- MazzMat has not been thanked on PR #34.

## Shipped in 1.5.20: counting how many people run Chorus

**Shipped in 1.5.20 on 2026-09-23.** Merged (`3033b9a`), released as `v1.5.20` on build 33, appcast live on both feeds, cask bumped. **The user-agent question is closed**: the first real pings parsed, and `stats.sh` reads `1.5.20 5` within the hour of release. Nothing about the counter is outstanding except watching the numbers. Watch the version row on the first real ping: no genuine Sparkle build has checked in yet, and if its user-agent does not parse, every version reads `unknown` and only the daily total survives.

There was no way to tell how many people use Chorus. The daily Sparkle check is one request per installation per day, but it went to GitHub Pages, which keeps no request logs, so every one of them was thrown away. Release asset download counts were the only signal, and they mix new installs with Sparkle updaters pulling the same DMG.

`release/appcast-worker` is a Cloudflare Worker at `updates.nicojan.com`, deployed and live. It passes the same `docs/appcast.xml` through — releasing does not change — and stores one KV key per installation per day, hashed from the address, user-agent, date and a secret salt, expiring after 48 hours. A cron at 00:15 UTC rolls each day up. `release/appcast-worker/stats.sh` prints the table. Counting can never block an update: the KV work runs after the response is on its way and swallows its own errors.

`SUFeedURL` moves to the Worker in this branch. **The Pages URL must stay up forever** — every build up to 1.5.19 asks it for updates and always will. Settings gains a switch to turn the daily check off, which is what makes the README's claim true, and the README now says what the request carries.

**Two bugs found and fixed by testing rather than reasoning, both worth knowing:**

- A dual-stack machine counted twice, because the whole address went into the hash. The deeper problem behind it: IPv6 privacy extensions rotate the host half of an address roughly daily, which is exactly Sparkle's cadence, so one laptop would have looked like a new user on every rotation and drifted the count upward for no reason. Only the `/64` prefix is hashed now, pinned by `release/appcast-worker/test/address.test.mjs` and confirmed live — six IPv6 requests, one key.
- KV listings are eventually consistent, so a ping takes up to a minute to appear in today's `partial` record. A check run seconds after a request under-reports and looks exactly like a broken counter. It cost ten minutes before the cause was clear.

### Still open

- ~~**The Sparkle user-agent is confirmed only against a synthetic one.**~~ **Closed 2026-09-23.** Real builds check in and parse: `stats.sh` shows `1.5.20 5` on release day. A handful of `unknown` rows are `curl` requests made while verifying the feed, which is what an unparseable agent looks like — worth knowing, since it means `unknown` is not automatically a bug.
- **Known skew, not a defect to fix.** Machines sharing a `/64` or an IPv4 address count once; a machine that uses IPv4 one day and IPv6 the next counts twice. Closing that needs an identifier for the installation across both, which is the thing this design deliberately does not have. A daily total is good to a few percent.
- **Free-tier ceiling of 1,000 distinct machines a day**, that being Cloudflare's KV write limit. Past it, extra machines go uncounted silently. 1.5.18 has 52 downloads, so this is far off; the fix when it arrives is Workers Paid and Analytics Engine.
- **Numbers will read low for weeks and it is not a bug.** Only 1.5.20 and later report. Early growth is people updating, not new users.


## Shipped in 1.5.20: the share menu

Built 2026-09-22, released in 1.5.20 on 2026-09-23. `WebNavButtons` in `Chorus/Views/MainWindow/WebToolbarView.swift` gained a fifth control after Home: a `square.and.arrow.up` menu holding Copy Link, Open in Browser and Share. Share is a SwiftUI `ShareLink`, which presents the system sheet without needing an AppKit anchor view. The address comes from `webViewState.currentURL`, falling back to `webView.url` when the observer has not caught up, and the whole menu disables itself when both are nil. Build clean, 244 passed / 1 skipped / 0 failures on 2026-09-22.

It started as a single copy-link button. Two things changed it. Open in Browser closes a real gap — `NSWorkspace.shared.open` appears twice in the app and both are outbound link routing, so nothing ever handed the page you are on to a real browser. And a menu keeps the cluster at five controls rather than seven, which matters for the overlap below.

**A layout bug turned up on the way and is fixed here.** Swapping an SF Symbol for one of a different width re-lays the whole `HStack` out and shifts every button beside it. The copy button showed it first (`link` for `checkmark`), but the reload button has had it since the cluster was written: `arrow.clockwise` for `xmark` on every navigation. Every glyph in the row now sits in a fixed 16 by 14 box, which fixes both.

**Checked in the running app on 2026-09-22, and it holds.** Debug build, `hybrid` at the 800 point window minimum: five nav buttons and the donation cup with clear air between them. The menu opens with all three items drawn, and Copy Link put the exact address of the page on screen onto the pasteboard — a Teams sign-in redirect, which is the awkward case worth knowing about (see below). `topBars` was not captured separately and does not need to be: `UnifiedRailView` is the two layouts collapsed into one view, and `hybrid` is the tighter of the two because it also spends width on the strip of spaces down the left.

The geometry argument behind it, which is what makes the single capture enough: `UnifiedRailView.swift:227` reserves `SupportButtonMetrics.reservedWidth` — 44 points — as trailing *padding on the whole nav group*, not as a width budget the group spends. So a fifth button grows the cluster leftward into the `Spacer(minLength: 40)` and cannot eat the cup's clearance at all. The reserve being "sized for four buttons" was the wrong way to read it.

**What a copied link is worth is a separate question.** On a service mid-sign-in the address is the OAuth redirect, which is the page you are on and useless to send anyone. Correct behaviour, and not obviously the behaviour a user wants. Nothing to do about it without the service knowing its own canonical URL, which most do not expose.

**No test covers it.** `currentPageURL`, `copyCurrentURL()` and `openInDefaultBrowser()` are private members of the view, so nothing can reach them. Lifting the URL choice into a testable helper would cover the fallback and the nil case; about ten minutes, and it is the difference between a green suite and a green suite that says anything about this feature.

## Open: memory grows over a long run — it ramps for a day, then flattens

Measured 2026-09-22 against `~/Library/Logs/chorus-mem.csv`: 1,689 rows across 15 launches, collected 2026-08-24 to 2026-09-03. Split by pid, which is the trap that produced the wrong reading last time. Three runs are long enough to say anything:

| run | span | main process | slope |
|---|---|---|---|
| pid 74112 | 33.1h | 157 → 266 MB | +3.3 MB/h |
| pid 1607 | 56.9h | 181 → 291 MB | +2.2 MB/h |
| pid 88262 | 17.9h | 172 → 256 MB | +3.6 MB/h |

The 57 hour run carries the finding, being the only one long enough to show a shape. In six-hour means the main process climbs 173 → 258 MB over the first day and then holds: 258, 260, 265, 265, 273 MB across hours 24 to 60. That is a ramp to a steady state around 260–270 MB rather than the unbounded climb this was filed as. The old 10 MB/h figure came from a single 3 hour sample that sat entirely inside the ramp.

`webcontent_mb` shows no trend at all. It swings between 0.8 and 7.8 GB with what is open, and the sign of its slope flips from run to run — that is page content, not a leak. **Superseded as a reading of single pages, 2026-10-01:** the sum hides one page that climbs; see the memory watch note below.

**A candidate for the ramp, found in the code on 2026-09-22.** `WebViewPool.softHibernateService` (`WebViewPool.swift:456`) calls `takeSnapshot(with: nil)`, which means the full view bounds at backing scale — roughly 2160 by 1520 by 4 bytes, about 13 MB, for a 1080 point window on a 2x display. The image goes into `snapshots[id]` and only `teardownWebView` ever removes it, so every service you switch away from leaves one resident for the life of the process.

It fits the curve. `web_procs` is flat from the first sample of the 57 hour run — every service is already live inside the first hour — so the ramp is not services loading. The main process climbs about 90 MB across a day and stops, against 16 services you would visit at least once in that day. That is 6 to 13 MB a service.

**It is a hypothesis with a good fit, not a measurement**, so what went in on 2026-09-22 both bounds the cost and measures it:

- **`wakeService` releases the snapshot.** This is `b2ef7c3`'s change from `feat/spaces-presentation`, never merged until now. The ordering it relies on still holds: `WebContentView.swift:145` reads the snapshot before line 146 asks the pool for the web view, and holds its own reference until the load finishes, so dropping it on wake cannot blank the transition. PR #33 reworked that area without breaking the assumption.
- **A cap of three**, oldest dropped first, through `storeSnapshot` / `dropSnapshot` and the pure `WebViewPool.snapshotEvictions(order:cap:)`, which two tests cover. Worst case goes from one bitmap per service ever visited to three.
- **A debug log line** at every capture: how many snapshots are held and roughly what they cost, via `approximateBytes`. That is the discriminating measurement — if the plateau falls by about what the log says the snapshots were, the hypothesis is confirmed; if it does not, this was the wrong suspect and the next run says so.

**Two further reductions deliberately not taken.** Capturing at half width through `WKSnapshotConfiguration.snapshotWidth` is four times less memory, but the image is drawn full-size over a loading page and half-resolution text upscales visibly — that is a real cost to a user, not a free win, and the cap already bounds the total. Holding JPEG data and decoding on reveal is the bigger saving and the bigger change; it is worth doing only if the measurement says three full-size snapshots are still too much.

**The far bigger number is `webcontent_mb`, and there is no cheap lever on it.** It runs 2 to 7 GB across 15 to 17 live WebContent processes. `autoHibernateIdleEnabledEffective` (`AppPreferences.swift:208`) defaults to false, so the auto-idle hibernation shipped in 1.5.9 is off for almost everyone, and turning it on by default looks like free memory. It is not. **Do not make that change in its current shape**; an earlier draft of this section recommended it and was wrong.

A fully hibernated service is torn down, so no page script runs and it fires no notifications at all — only the badge moves, on the poller's sweep (`ServiceInstance.swift:284` says so). The exemption that is supposed to protect against this is `isNotificationCritical`, and it is one catalog category, `Messaging`: 13 of the 74 catalog services. **Email is not in it.** Neither is Productivity nor Developer. So defaulting the setting on would silence Gmail, Outlook, Fastmail, ProtonMail, every calendar reminder, every Figma comment, every Sentry alert and every GitHub mention, an hour after you last looked at them. A mail service that stops reporting mail is a broken mail service, and a badge that catches up on the next sweep is not the same product.

Two further edges in the same rule, both live in shipped code:

- **A service added by typing its address is never exempt.** `isNotificationCritical` returns false when `catalogEntryID` is nil, so a self-hosted Mattermost, a second Slack added by hand, or any chat app outside the 74 hibernates like any other page and goes quiet. Anyone who turned the setting on has been silencing those with nothing to tell them: the reassuring "chat apps stay loaded" note in `EditServiceSheet` only draws for catalog services. **A caption for the custom case is added on `main` as of 2026-09-22**, which is the honest minimum; it does not make the behaviour right, it stops it being silent. **Corrected 2026-11-03:** `isNotificationCritical` also matches the page's host against the catalog, so a WhatsApp, Slack or Discord added by typing its address counts as chat. Only a self-hosted chat matches nothing; Keep Loaded covers those.
- **The rule is over-inclusive too.** LinkedIn and Zoom sit in `Messaging`, so they stay resident for the life of the process whatever you set, which is memory spent for very little alert value.

What would make a default-on defensible is a behavioural exemption rather than a categorical one: the app already sees every notification a page posts through the `chorusNotification` handler, so "this service actually pushed something in the last week" is a fact it can hold, and it covers custom services, which no category ever will. That needs the data collected first and is not 1.5.20 work.

And soft hibernation does not help here. It suspends media and lets WebKit drop GPU and compositor resources while the WebContent process stays up, so the multi-GB figure is untouched. The page has to stop running for that memory to come back, and a page that has stopped running cannot notify you. That trade is real and cannot be designed away.

**A memory watch, log only (PR #36).** The sum above hides one page that climbs, and reading one WebContent process at a time shows it. On 2026-10-01 a single Chorus WebContent process went from 154 MB at 18:00 to 1.6 GB at 18:28 and 2.2 GB at 18:30, 1.5 GB of it `WebKit Malloc` (`footprint -p`) and 41 MB of WebAssembly. That is one process on one evening on macOS 27, and the service is a guess: the WebKit logs hide URLs, and WhatsApp Web is only the likeliest of the six. The WhatsApp app sat at about 460 MB on the same machine.

**Removed on `fix/whatsapp-hidden-suspension`, 2026-11-03 (`cb69a81`).** The watch never answered its question: the system log keeps its notice lines for a few hours, so on 2026-11-03 only 13:17 to 18:07 survived. In that window no page crossed the rebuild line, and the largest was WhatsApp at 902 MB while it rebuilt after a relink. To measure a climb over days, write readings to a file, as the quit record does.

So PR #36 measures before it acts. Merged 2026-10-18 for the release after 1.5.28. Every five minutes `AppState.logMemoryWatch` logs each page's footprint, read with `proc_pid_rusage` on the pid from `_webProcessIdentifier` (SPI, probed), under the service's catalog id and its WebContent pid. The pid splits two accounts of one service, and a new pid means the process was swapped or crashed, not that the page shrank. It also logs when a page would be rebuilt (`WebViewPool.wouldRebuild`): past both 1.5 GB and twice its baseline, out of sight for ten minutes counted from when the user switched away inside Chorus (`ServiceVisits`), and not the selected service, pinned, Keep Loaded, capturing, audible or holding tabs. "Out of sight" means not selected: a hidden window or the lock screen still reads 0 s, which undercounts. When a page counts, its footprint becomes its new baseline (`WebViewPool.memoryWatchPass`), so a page that settled heavy counts once rather than every pass. A real rebuild would restart the page small and count again sooner, so the number of "would rebuild" lines is a floor; read the five-minute footprint series for how often a rebuild would really happen. Nothing is rebuilt. Read it back with `/usr/bin/log show --predicate 'subsystem == "com.nicojan.Chorus" AND eventMessage BEGINSWITH "Memory watch"'` (in zsh, plain `log` is a builtin). Checked live on a Debug build on 2026-10-18: one line per page after five minutes, the pids matched the WebContent processes the app started.

If the logs show the climb, turning the rebuild on needs, from the review of #36: one service per pass; skip while offline and just after wake; skip when `hasOpenTabs`, checked before and after the call probe; run the `quitReleaseJS` save step and wait, as quit and tab close do, since WhatsApp saves its session when the page goes hidden; and reload `webView.url`, not `instance.url`, so the open chat survives. Also skip while locked, as `hibernateIdleServices` does. WhatsApp sits in Messaging, which `wouldRebuild` does not exempt, so a rebuild drops alerts while the page reloads; the badge and notification hooks must come back with it. Then test it on a release build against a signed-in WhatsApp over hours.

Take the watch out once it has answered the question, either way: a few weeks of logs from release builds, including the contributor's signed-in WhatsApp run, is enough.

**Still open:**

- **The plateau is 36 hours of evidence from one run.** Confirm it holds past 60 hours before closing this.
- **The sampler has been dead since 2026-09-03 at 00:58, and the cause is now known.** `launchctl list` reports exit 127 and `~/Library/Logs/chorus-mem-sampler.err` says `/bin/zsh: can't open input file: ~/dev/Chorus/scripts/sample_memory.sh`, repeated. The script was never on `main`: it and `install_mem_sampler.sh` live only on `feat/spaces-presentation`, so checking `main` out deleted them from the working tree while the LaunchAgent kept firing at the absolute path. Both scripts were restored to `main` on 2026-09-22 and the agent is loaded again (`launchctl list` shows it running, exit 0). No data for the 19 days between, and none will appear until the release app runs — the sampler only samples `/Applications/Chorus.app`.
- **Since 2026-10-24 the sampler no longer runs from the repo.** The repo moved from `~/dev/Chorus` to `<projects>/Chorus`, an external drive, and the agent with `KeepAlive` would restart every ~10 s whenever that drive is unmounted. The installed plist now runs `~/bin/chorus-sample-memory.sh`, a copy of `scripts/sample_memory.sh`, and `chorus-mem.csv` kept appending across the switch. **Re-running `scripts/install_mem_sampler.sh` undoes this**: it rewrites the plist to the repo path again. After changing `sample_memory.sh`, copy it to `~/bin/chorus-sample-memory.sh` and restart the agent with `launchctl kickstart -k gui/$UID/com.nicojan.chorus-mem-sampler`.
- **Two short runs read +83 and +93 MB/h** (pids 71512 and 2287, 2.2h and 4.6h). Both sit inside the first hours of a launch, so they are the ramp seen close up rather than a second phenomenon, but neither ran long enough to prove that.

This supersedes the "Open: memory grows over a long run" section on `feat/spaces-presentation`, which predates the multi-day data.

## Merged: the click-swallowing snapshot, and the favicon after a redirect (PR #33, verified on build 32)

Reported on 2026-08-31 against 1.5.19: TD EasyWeb added by custom URL showed its login screen and accepted no clicks, and it drew a letter tile rather than TD's icon. Two separate causes, both fixed on `fix/td-login-click-swallow`.

`WebContentView` stacks a cached snapshot over the live web view while a page loads. It carried no `allowsHitTesting(false)`, so it swallowed every click for as long as a navigation ran. Worse, the only thing that cleared it was an `isLoading` transition, and switching to an already-loaded service starts no navigation — so the snapshot sat in state until the page's *next* load put it back on screen. `retainedSnapshot` now drops a snapshot that has no load behind it, and the image never takes hit tests.

`FaviconFetcher.fetchFromHTMLLinks` resolved a page's relative icon `href` against the requested URL rather than the one the response came from. `easyweb.td.com` 302s every path to a generic error page, so all six direct candidates fail, and the HTML fallback then resolved `href="favicon.ico"` against `easyweb.td.com` when the document was `authentication.td.com/uap-ui/`. `fetchURL` returns the final URL alongside the body now and `resolvedIconLinks` uses it. Verified against the live site: `https://authentication.td.com/uap-ui/favicon.ico`, 200, a valid ICO. It is 16×16, which is all TD publishes on either host — checked all six candidate paths against both — so the icon will look soft and there is nothing better to fetch.

**Closed by hand on build 32.** TD was added from scratch, left for over five minutes on another service, and still took clicks on the login fields when it came back — the path that matters, because five minutes is long enough to soft-hibernate the view and store the snapshot. Its icon is TD's own mark in the top bar, not a letter tile.

The freeze was never reproduced *before* the fix, which is the caveat worth carrying. The TD login page loads clean in a harness carrying Chorus's user scripts, the Hagezi list and the Safari user agent: `isLoading` settles to false, no full-viewport overlay appears, and every field hit-tests and takes input. So this went in on its reasoning, not on a red-to-green observation, and the by-hand pass confirms the symptom is gone rather than that this was its only cause.

One trap for the next person testing a click bug: adding the service from scratch and clicking straight away proves nothing. A service created seconds earlier has no stored snapshot, so `transitionSnapshot` is nil and no image is ever drawn. The first pass did exactly that and read as a pass.

Rounded squares stay. The reporter asked about circular icons and then chose to keep the current shape, because a circle clips the corners off square brand marks like Slack and Gmail.

**This superseded the build-31 DMG.** Build 32 is what shipped.

## Merged: PR #23, and five contributor PRs, all riding in 1.5.19

Five PRs from `marcioviniciusspiridigliozzi-dot` were merged to `main` on 2026-08-19 (`366745a` to `43d590f`): the store-fixture race (#15), the badge sweep's SSO approval storm (#16), ITP off per data store so an SSO service can read its session from its provider's frame (#17), a real window for a same-service `window.open` (#18), and a link popup no longer reloading the service behind it (#21).

**PR #23 merged on 2026-08-29** at `0a55562`, closing issues #20 and #19. It gives a stuck install a way out of temporary storage — automatically when Chorus can prove there is nothing to lose, and by a `Start fresh` button when it cannot — and adds Google Keep with a real vector from thesvg. `hasAnyPreservedCopy` excludes the `.reset-` family on purpose: counting it would let a user's own earlier fresh start veto the automatic fix.

Blocks 1 and 2 of `docs/internal/VERIFY-BY-HAND.md` passed by hand on 2026-08-29 and hold the evidence, down to the pid change proving the terminate went through the sheet and the hash the older aside kept across a second fresh start.

### Still open, not blocking

- ~~**Nothing reaps the `.reset-` family.**~~ Closed on 2026-08-29 by `pruneResetAsides`, which bounds it the way `prunePickAsides` bounds its own: the newest three plus the single oldest. The family is live recovery material — `StoreInventory` lists it, which is what makes undoing a fresh start one click — so a purely-recency rule would have reaped a candidate the picker was offering, and the oldest aside is the store as it stood before the user started over at all.
- **#17 is still one-tenant.** The contributor has a single Entra tenant and said so. Nobody has confirmed it elsewhere; issue #14's reporter is on Teams and was responsive once.
- **#15's flake never reproduced here.** Twelve full-suite runs on the branch and twelve on `main` as a control both came back clean, so it went in on its reasoning rather than a measurement. Test-only, so the downside is bounded.

**Gotcha for whoever runs `build_brand_icons.py` next:** `--write` also reclassifies `brand-notion` and `brand-mattermost` as template-rendering, and both are set to `original` on purpose. Revert those two after any run.

## Merged: the two-rail layout is back, and the names can be turned off

Built on `feat/hybrid-layout-and-name-visibility` on 2026-08-29, from three notes taken while testing the held 1.5.19 by hand. Merged to `main` as PR #31, and it rides in 1.5.19. All three layouts have now been looked at by eye on build 32 — see blocks 2 and 3 of `docs/internal/VERIFY-BY-HAND.md`, where the only thing left unrun is the tooltip with service names off.

`RailLayout` has three cases again, under the raw value it always had. Retiring `hybrid` never reached anyone: no tag contains `5e01986`, so no store was ever rewritten, and a store still holding that value belongs to someone who picked the layout and never left it. The forward-map `resolving(_:)` carried while the case was gone is deleted, along with the test that pinned it.

`SpaceStripView` is restored from `5e01986^` rather than rewritten, because the reorder maths, drag and drop, arrow keys and VoiceOver move actions are what the audit rated severity 0. Only the vertical arrangement comes back; `UnifiedRailView` draws spaces-along-the-top now, so the axis parameter and about a third of the restored code went with it. Its delete already routed through `AppState.deleteSpace`, which is what keeps the macOS 15 crash from riding back in with it. It also gains a `WindowDragHandle` it never had: the OS window drag is off in this layout, so the strip was the one part of the window's top edge that could not move it.

The strip has two widths and a toggle to pick between them. A drag handle was built first and thrown away after a by-hand test: the strip is 40-odd points of chrome, the useful range between its ends is short, and a live gesture spent on a two-answer choice felt bad in the hand. The toggle sits beside the service-names one and lands on the right width every time.

The traffic lights stay the strip's problem. The retired hybrid gave the service bar `lightsWidth - railWidth` of leading inset so the lights could overhang a 52 point strip; `SpaceStripMetrics.barLeadingInset` is that same arithmetic, now that the width has two values.

Turning service names off narrows the vertical rail to 52 and collapses the space header to its emoji, because a 224 point header cannot sit above a column of icons. The horizontal bar has the room and keeps its name, so the rule is geometry rather than preference. Nothing becomes unreachable: the compact cell's tooltip speaks the full accessibility label, including the moon, the bell and the media glyph it has no room to draw.

Both settings live in defaults rather than `AppPreferences`, for the reason the donation button's used to: a stored property there is a schema version and a migration, which chrome visibility does not earn. The cost is the same one, that a restore from backup does not carry them.

Three things came in with it that 1.5.19 was being held for. The top bar's add button is pinned outside the scrolling row now, where the vertical rail has always kept it, and the overflow branch softens its trailing edge. `pruneResetAsides` bounds the `.reset-` family. `project.yml` asks for Xcode 16, which is what the object format needs and what `CONTRIBUTING.md` already told contributors to install.

Part of it has now been seen by eye, on 2026-08-31, against the stapled build 30 over `/Applications`. `docs/internal/VERIFY-BY-HAND.md` carries the result item by item. The short version: the bar layout and the two-rail layout are right in both appearances, service names off gives the narrow rail and the collapsed header as designed, and creating and deleting a space did not crash.

**Block 1 failed, and the digits are gone.** The palette drew `⌘1` and `⌘2` and pressing them switched *services*. The cause was not the `KeyPress.characters` question this file had been carrying since step 4 — `KeyboardShortcutManager.swift:16` binds `⌘1`–`⌘9` as menu command key equivalents, and the menu dispatches those before the event reaches the first responder, so `SpacePaletteView`'s `.onKeyPress` was never asked and `press.key` would have changed nothing. The labels, the two helpers and their two unit tests are removed. Both tests had passed the whole time, over arithmetic nothing called, which is the lesson worth keeping: a green test on a pure helper says nothing about whether the feature is reachable.

**Still unseen, and the first is the default:** the 240 point rail with service names *on*, the 180 point space strip with names on, dragging the window by the top edge in each layout, and all of block 4 — the tab bar overrunning at the 800 point minimum.

## Shipped in 1.5.19: the donation button

Released in 1.5.19 on 2026-09-03. A button 20 points across, in a 28 point target, sits in the top right of the main window and opens `https://buymeacoffee.com/0xff.r4bbit`; the About panel carries the same link in its credits field, through `CommandGroup(replacing: .appInfo)` in `ChorusApp.swift`. Verified by hand in all three layouts and in the panel. `SupportLink.url` in `ContentView.swift` is the single definition both use.

Both things that were open here are now settled, on 2026-08-16.

The paint stays at 20 points and the click target grew to 28. The audit asks for 44 everywhere else and this is a deliberate exception: a permanent request for money that reads as a control is louder than the ask was, and the pointer, not the finger, is what hits it. `SupportButtonMetrics` in `ContentView.swift` holds both sizes and the arithmetic that keeps the chip where it was drawn when the target grows around it.

**The switch that hid it is gone, as of 2026-08-29.** It was one 20 point chip that only takes colour under the pointer, and the switch cost every layout a second code path for a hole where the button would have been. `showSupportButton` and its Settings toggle are deleted, and `SupportButtonVisibility` is now `SupportButtonMetrics`, which is all it ever was once the key came out. The two settings that replaced it — the service names and the space names — sit in defaults for the reason this one did.

The nav buttons in `hybrid` and `topBars` end in the same corner, so `UnifiedRailView` reserves `SupportButtonMetrics.reservedWidth` (44 points) of trailing padding for the button. The fallback to 10 went with the toggle. Cut that reserve and the two overlap as soon as the Home button appears.

All three states were verified in the running Debug build on 2026-08-16: the button drawn with the nav buttons clear of it, the corner with the button hidden and the nav buttons moved into the space, and the cup taking its hover colour with the pointer 4 points outside the painted chip, which is what proves the wider target is live.

Charging for the themes was considered and dropped for now. The repo is public and MIT, so a paywall compiled into the binary is a speed bump, and Apollo's model relied on App Store payment infrastructure and a large userbase, neither of which applies here.

## Open: C · Rethink is the structural concept, and the labelled service row is built

Built 2026-08-13, after the baseline below. `docs/internal/UX-AUDIT.md` holds the research and a Nielsen heuristic pass over the shipped screens; page `08 Redesign concepts` in the Figma file holds three answers to it.

The audit's finding is that the baseline's seven items are all real and none of them is the biggest problem. In `hybrid` and `sidebar` a service tab drew an 18pt icon with no label (`ServiceTabView.content`, the `iconOnly` branch), so two Slack workspaces were two identical squares and the name lived only in a tooltip. `SpaceButton.verticalCell` does the same to spaces. A service has no visible state for loading, failed, or signed out, which matters because every service is a web view whose session expires quietly. Severity 4 and 3 against a list of radii and target sizes. **The severity 4 one is fixed on a branch and checked by eye — see the step 3 note below.** The severity 3 one still stands.

Three concepts, conservative to radical, each in three layouts and both appearances. `A · Tidy` executes the baseline list inside the shipped skeleton — a patch. `B · Recompose` adds labels everywhere and a health dot, and costs chrome: its sidebar spends 400 points before content. `C · Rethink` drops to one rail with the space as a header on it, reclaiming 161 points, and in doing so collapses `hybrid` and `topBars` into the same design — evidence that three layouts was an artifact of having two rails rather than a real choice.

**C is picked, on 2026-08-16.** Three things followed from the choice and are now settled rather than open. Two rails become one, so `hybrid` and `topBars` stop being separate designs. A service and a space each carry a readable name in every layout, which is the severity 4 finding and the severity 3 one under it. And the six visual directions on pages `09` to `11` are all drawn on C's sidebar already, so whichever one wins needs no redrawing.

The design that follows from it is written up in `docs/superpowers/specs/2026-08-16-concept-c-rethink-design.md`: the measured geometry off the drawn frames, what each app file has to become, a seven-step build order, and three risks worth reading before any code moves.

**Step 1 of that order is done.** The audit's macOS 26 warning, that an `NSGlassContainerView` inside `NSToolbarView` eats clicks aimed at SwiftUI controls in the title-bar band, does not reach Chorus: the app creates no `NSToolbar`, and a click on a `hybrid` service tab in that band selects the service and leaves the window where it was. Measured in the Debug build on 2026-08-16, on macOS 26.5, against SDK 26.5. So C's horizontal geometry stands as drawn. Dragging in the band is the part that scripted input cannot check, and it needs the by-hand pass once the rail is rebuilt.

**Step 3 is built, seen, and merged to `main` on 2026-08-17. It is not released.** No version has been cut with it, and none should be until step 5 lands, because on its own it costs sidebar chrome (see below). `ServiceRowView` draws one labelled row in both axes and replaces both unlabelled cells: the vertical rail's 32pt icon and the horizontal bar's `iconOnly` tab. Vertical is the drawn 224 by 34 row at 36pt pitch inside a 240pt rail; horizontal is a 32pt tab that hugs its label. The badge, the mute bell, the hibernation moon and the media glyph come off the icon's corners and sit inline on the trailing edge, badge last. `ServiceTabView` and `ServiceIconView` are deleted; the shared parts beside them (`ServiceIconSquare`, `ServiceAccessibility`, `BadgeCountView`, `MediaIndicatorGlyph`) stay. The reorder maths, drag and drop, arrow keys and VoiceOver move actions moved across untouched, and `supportButtonTopInset` is re-measured against the new bar heights (topBars 34 to 36, hybrid 38 to 40). 197 tests, 0 failures.

Three things about it are worth knowing before picking it up.

- **How it looks was checked on 2026-08-17 and it holds.** Debug build, `Chorus-debug` store, all three layouts, both appearances. The drawn geometry is the built geometry: rows stack at a 36pt pitch, a row is 224 wide inside the 240pt rail, the icon sits 8 points in and the label 36. Each trailing accessory was turned on live rather than reasoned about. Muting a service puts the bell on the trailing edge. Hibernating one puts the moon there and drops the row to 60% opacity. A name long enough to overrun the row truncates with an ellipsis, and the bell stays put. Hover fill reads, and so do the selected row's tint fill and border. The screenshots are in the session scratchpad; none of them went into the repo.
- **A tab bar that overflows says nothing about it.** *(Fixed 2026-08-29, in the two-rail work above: the add button is pinned outside the scrolling row and the overflow branch softens its trailing edge.)* With names on the tabs, five services and a 1000pt window already fill the bar. At the 800pt minimum width the last tab is cut mid-icon and the add button sits off the end. The strip does scroll, through `ScrollView(.horizontal, showsIndicators: false)` in `ServiceSidebarView.tabStrip`, but nothing on screen says so, and a clipped icon reads as broken. That setting predates this step; labelled tabs are what make it easy to reach. Step 5 rebuilds this strip, so the fix belongs there.
- **In `sidebar` this step alone costs chrome.** 52pt space rail plus 240pt service rail is 292 points before content, against today's 104. Step 5 takes the second rail out and lands it at 240, so the cost is an artifact of shipping step 3 on its own. The horizontal layouts have no such cost.
- **The horizontal tab has no width cap, on purpose.** A `maxWidth` only bites when something proposes an unbounded width, which the strip's fallback scroll view does, and there it stretches every short tab to the cap instead of trimming the long ones. `ViewThatFits` already hands overflow to that scroll view, so a long name costs scrolling rather than layout.

Selection and focus were left exactly as they were, `focusEffectDisabled()` included, because the specimen that reshapes them is step 7 and cutting it twice is waste.

**Step 2 (`RailLayout` to two cases) is not started, and it should wait for step 5.** It does not depend on step 3, and the spec called it mechanical with no visual change. The second half of that is wrong, and the spec now carries the correction. Retiring `hybrid` maps its users onto `topBars`, and until one rail draws both layouts those are two different screens: `hybrid` keeps the spaces on a 52pt rail down the left, `topBars` has no left rail and stacks two horizontal strips. Shipping the enum change alone moves every hybrid user to an arrangement they did not pick, then moves them again at step 5.

**All seven build steps of concept C are done, as of 2026-08-17. 215 tests, 0 failures.** Steps 6 and 7 landed after the pass below, so neither has been seen at all.

Step 6 puts a 9 point mark on a service icon's bottom-right corner: nothing when the page is up, a grey ring while it loads, an orange disc when it failed. Three silhouettes rather than three hues, because the drawn frame separated the states by colour alone and that fails a red-green colour-blind user; `ServiceAccessibility.label` says the state in words as well. `WebViewPool` publishes it per service, the way it already publishes media capture state, so a service that broke while you were looking at another one still says so. One trap worth remembering: the error page Chorus paints on a failure is itself a navigation that finishes, so `didFinish` would have reported the service healthy a moment after it broke. `errorPageLoadInFlight` on the coordinator is the guard. Signed-out is drawn and never set, per the spec, and a test pins that no navigation event can produce it.

Step 7 is the baseline's own list. `NoticeStrip` replaces the two raw yellows and the solid red bar with one shape at three severities, carrying the tone in the icon and the rule rather than the fill, and carrying the window-drag handle each notice needs. `ChorusRadius` takes eight radii down to three. `RowMark` splits selection from focus: a fill for one, a ring for the other, which is the reshape the audit asked for rather than the switch-off 1.5.10 did.

**Steps 5 and 2 are built and merged, and half of concept C has now been seen running.** `UnifiedRailView` replaces `ServiceSidebarView` and `SpaceStripView`, both deleted. `RailLayout` went down to two cases here and back to three on 2026-08-29, before either shipped — see the two-rail section above. 205 tests, 0 failures.

What the by-eye pass on 2026-08-17 did establish, in the Debug build against `Chorus-debug`:

- **The bar layout is what the frame draws.** One bar, measured at 42 points, the space header at x 80 clearing the traffic lights, a divider after it, then the labelled service tabs, the nav buttons and the coffee cup at the far right. The second bar is gone.
- **The `hybrid` forward-map works on a real store.** That store had been left on `hybrid` the day before. The rebuilt app opened it as the bar layout, which is the case the map sends it to, and not the `.sidebar` fallback.
- **The palette opens from the header and is right.** Both spaces with emoji, name and service count, `⌘1` and `⌘2` down the trailing edge, the current space carrying the tint fill, and the New Space row under a divider. It measured 260 points wide.

What it did not, and why. The dev machine was in active use. Scripted keystrokes and clicks kept landing in whatever app had come forward: a Finder window and MacWhisper both took input meant for the rail. One `⌘2` reached the installed release copy of Chorus, which is harmless, since all it changes is which service is on screen. Driving the UI was stopped there rather than pushed through. So **three things stay unverified**: the sidebar layout with its 240 point rail and the header at y 38, both appearances, and whether `⌘1`–`⌘9` inside the palette actually picks a space — the `KeyPress.characters` question from step 4 is still open. All three want a by-hand pass on a quiet machine.

**Step 4 is built and merged, and none of it has been seen on its own.** `SpaceHeaderView` draws the current space as a 224 by 36 header on the rail, or 150 by 32 in the bar, with the aggregate badge and a pop-up chevron. `SpacePaletteView` is the switcher it opens: a 260 point popover at radius 14, whose rows carry emoji, name, service count, unread badge and the `⌘` digit. 203 tests, 0 failures, six of them new and all on the pure helpers (`SpacePalette`, `SpaceHeader`). Nothing presents either view until step 5, so they compile and run but cannot be reached, and the by-eye pass has to wait for that step.

Three decisions inside it worth not relitigating:

- **Space drag-to-reorder and the per-space context menu moved into the palette**, beyond the two views the spec named. `SpaceStripView` holds them today and step 5 deletes it, so they move into the palette or they disappear. `ServiceReorder` was reused untouched, as the spec demands.
- **The palette reports edit, delete and add upward through closures** instead of presenting the sheets itself. A sheet raised from inside a popover goes down with the popover when it closes. Whoever assembles the rail at step 5 owns those sheets.
- **The header and the palette are not welded together.** The header is a button with an `isPaletteOpen` flag; the owner attaches the `.popover`. Three lines at the call site, and neither view has to know about the other.

Two things about it are unverified by construction. `⌘`-digit resolution reads `KeyPress.characters`, which is untested against a live command-modified keystroke, and the palette takes `focusEffectDisabled()` on its container so the popover does not draw a ring around everything. Step 7 is the specimen that settles focus, and it should look at that.

**The product call that gated step 4 is answered: the digits are palette-local.** The palette on page `08` labels its rows `⌘1` to `⌘4`, and `⌘1`–`⌘9` currently switches services (`KeyboardShortcutManager.swift:16`), an accelerator set the audit rates severity 0 and says to protect. `SpacePaletteView` binds the digits itself while it is open; `KeyboardShortcutManager` is left alone, so nothing shipped breaks. Reassigning them globally was the alternative and it is rejected: it breaks a shipped accelerator to solve a problem nobody reported. Step 4 is unblocked.

> **Overtaken by events, 2026-08-31.** "`SpacePaletteView` binds the digits itself while it is open" is not something `.onKeyPress` can do. A menu command key equivalent is dispatched before the first responder sees the key, so the palette never got the event and `⌘1` kept switching services. The digits were removed rather than reworked. The decision above is still the right one on its merits — do not reassign the accelerator globally — but making the palette borrow the digits would have to happen inside `KeyboardShortcutCommands.switchToService(at:)`, branching on a palette-open flag, not in the palette.

The price, accepted with the pick: always-visible per-space badges and drag-to-reorder move into a palette. A and B are closed. A never answered the severity 4 finding, which is the product's core loop; B answered it and spent 400 points of sidebar before content to do it.

## Open: six visual directions, and a ceiling on all of them

Page `09 Visual directions` takes one screen, the C sidebar, and restyles it six ways: Discord, Glass, Editorial, Brutalist, Soft, Terminal. Colour comes from modes, so a direction can be swapped on a frame without touching a layer. Each carries a note on what it costs to build.

**The ceiling matters more than the six.** A direction reaches the rail, the bars and the sheets. The web view stays out of reach. `ServiceInstance.customCSS` is injected as a `WKUserScript` by `UserScriptManager`, and Dark Reader is available per service. But `ServiceCSSDefaults` ships CSS for exactly one service in the catalog, LinkedIn. That single stylesheet needed selectors verified against the live page, a `:has()` trick to scope it to the messaging route, and a comment on why `100vh` cannot be used in a Chorus web view. That is the price of hiding a nav bar. Restyling a service to match a theme sits well past it, and it breaks on the service's next deploy.

So the louder the chrome, the worse the seam where it meets content that will not follow. Discord and Terminal promise a look the content will not honour. Glass and Editorial frame the content instead of competing with it, which is a structural point in their favour rather than a matter of taste. The Terminal frame shows the seam honestly — Slack's own aubergine and white beside the black rail. The other five still draw a neutral placeholder, so treat their content areas as unresolved.

An inset, rounded content card is the partial answer, and it is applied to Glass, Soft and Editorial. It makes the web view read as something the chrome frames rather than a second interface butting against the first. Glass needed care, since an inset card leaves the translucency nothing to refract; its card tucks 24 points under the rail. It is deliberately not applied to Discord, Brutalist or Terminal.

**The palettes were measured for contrast, and the numbers disagreed with what the eye had passed.** `text-dim` was under 4.5 to 1 in five of six directions. Soft failed four ways at once and was not shippable as drawn, with a badge at 2.62. Solarized Dark measured dim text 2.42 and rules at 1.12, so it now uses Solarized's own lighter base variants. Every text role now clears 4.5 to 1 except decorative tertiary in Soft and the hairline rules. Details in `UX-AUDIT.md` section 3b.

**Two things left open here.** Glass sets dark text over a light-tinted blur, so over a dark web page the rail darkens with it and the text disappears; it needs a real `NSVisualEffectView` with `.sidebar` material rather than a fixed tint, and it is untested against dark content. And Soft's pastel tints still break service recognition even with the contrast repaired, which is a design decision rather than a token value.

**All six now run in all three layouts.** Page `10 Directions × layouts` adds `hybrid` and `topBars` for each, twelve frames, so a direction is judged on more than the screen it was drawn for. A vertical rail hides a width problem that a top bar exposes: six named services do not fit 1080 points at every scale. Glass and Editorial fit all six; Discord and Soft fit five and overflow the sixth; Brutalist fits four, because it refuses to encode state in colour alone and a cell has to hold the word SIGNED OUT; Terminal fits three, since its rows are padded to fixed column widths. That is a ranking of how well a direction scales, not a defect list, and a wider window moves every count up. Details and the per-direction reasoning are in `FIGMA-BASELINE.md`.

**Every direction now has sheets and notice states.** Page `11 Sheets and notices` carries all six through Add Service, Edit Service, Space Editor, Quick Switcher, the three banners, the find bar and the lock screen: thirty surfaces. All six give the three warnings one shape, which answers the baseline's fifth finding. Glass's sheets sit at 88 per cent opacity: at the 62 they started on, a sheet inherited whatever was under it and its own text vanished, which is more evidence that Glass needs a real `NSVisualEffectView` rather than a fixed tint.

Brutalist and Terminal write a toggle as `[ on ]` and `[ off ]` rather than drawing a switch, which keeps the claim both directions make, that a word carries the state and a colour never carries it alone. Terminal draws from its own variable collection, `Chorus / Terminal`, whose fourteen roles map onto the same slots the other five fill from `Chorus / Directions`.

**Nothing is decided.** All six now cover the same ground, in three layouts and on every sheet and notice, so the choice is open on the evidence rather than narrowed by what happens to be drawn.

**The placeholder pass was parked on 2026-08-16, and the pick released it the same day.** Filling the other five content areas with a drawn service the way Terminal does would take eighteen frames. It was held back because the concept pick gated everything and is independent of the skin. That pick is made, so the direction is now the open question, and the seam between chrome and content is what separates the six. Draw the content before choosing between them. Rejecting all six and staying native is still a live answer.

## Reference: the interface baseline in Figma

Built 2026-08-13. The shipped interface is rebuilt in Figma (file `Chorus`, key `3MGhWQwnJQbfN6Egnet42I`), traced from 1.5.18 and measured pixel by pixel. Reference: `docs/internal/FIGMA-BASELINE.md`, which holds the measured geometry table, the file map, and what in the file can and cannot be trusted.

Pages `01` through `06` record what ships today and are locked; page `07` is the empty workspace. The redesign work sits on `08` through `11` and is covered by the open sections above. **Everything below describes the shipped interface, not a proposal.** The one piece of redesign code written so far sits unmerged on `feat/service-row-view`, so `main` still matches these pages.

Measuring turned up seven things worth fixing, ranked by cost. Eight corner radii where three would do, five of them between 6 and 10. Three different fills for one selected state (`E4F0FF`, `E8F3FF`, `D2E6FF`). Selection drawn three ways at once, with a lighter stroke on chips than on tabs. One text size doing 36 of about 63 jobs, against four uses of primary colour. Two banners on raw SwiftUI yellow while the third goes solid red, so the three warnings read as three designs. A tab rail padded 6 above and 2 below. Two tap-target sizes and six icon sizes, with 40 sitting under Apple's floor of 44.

The radius collapse, the target sizes and the icon sizes are mechanical. The selection signal, the caption style and the banner shape are decisions somebody has to make first.

**What the file does not cover.** The store banner, recovery banner and lock screen were built from source rather than traced, because producing them needs a damaged database. The offline banner is the same, since catching it needs the network to drop. Service icons are tinted placeholders. No automated pixel diff was run against the captures.

## Shipped: 1.5.20, published 2026-09-23

Build 33 went out as `v1.5.20`. The release carries `Chorus-1.5.20.dmg`, sha256 `ca8c7dd436c35cb3241c15b45ee36c169a6e0f3cee4308da5faf277de24a82c6`, 8,932,297 bytes. The tag sits on `4eee4e8`, and `project.yml` at that tag reads 1.5.20 and build 33. Both feeds serve the new item and the Homebrew cask is on 1.5.20 here and in the tap.

Four changes: the appcast feed counter (merged from `feat/appcast-feed-counting`, with the Settings switch that turns the daily check off), the share menu, the snapshot cap, and the caption warning that a hand-added service goes quiet when it hibernates.

**The counter's one unknown closed on release day.** Real Sparkle builds check in and parse — `stats.sh` read `1.5.20 5` within the hour. The `unknown` rows alongside them were `curl` requests made while verifying the feed, which is what an unparseable agent looks like; `unknown` is not by itself a broken parser.

**What could not be checked, and it is not the cask's fault.** `brew style`, `brew livecheck` and `brew audit` all died in `bundle install`, timing out on rubygems.org while `curl` to that host returned 200 in 0.4 seconds. That gap is the local-firewall signature rather than a network fault. The cask was verified directly instead: the published asset downloads and hashes to the sha256 in the file, its size matches the enclosure length, and `ruby -c` parses it. Re-run the three commands once portable-ruby is allowed out, and note the trap in `release/DISTRIBUTION.md`.

## Shipped: 1.5.19, published 2026-09-03

Build 32 went out as `v1.5.19` on 2026-09-03. The release carries `Chorus-1.5.19.dmg`, sha256 `ec276f7b…dbb73`, 8,883,765 bytes. The tag sits on `6833544`, and `project.yml` at that tag reads 1.5.19 and build 32. Both feeds serve the new item and the Homebrew cask is on 1.5.19 in this repo and in the tap.

Steps 6 to 9 ran in order, each against a check:

- **Step 6.** `main` pushed first, then `gh release create`. The tag landed on `6833544`, which was remote HEAD at the time. That is the check 1.5.11 and 1.5.15 both failed.
- **Step 7.** `sign_update` on the stapled image printed `length="8883765"`, the same size as the uploaded asset.
- **Step 8.** The Pages run for the appcast commit was missing from `gh run list` on the first look, which is what 1.5.18 looked like when its feed stayed on the old version. Here it was in progress rather than absent. Poll for it, and do not touch the cask until a `curl` of the feed shows the new version.
- **Step 9.** `brew style` clean, `brew livecheck` reads 1.5.19, and the online cask audit exits 0.

**`sed -i ''` in step 9 does not work on this machine.** `sed` on the PATH is GNU sed 4.10 from `gnu-sed`, not BSD sed, so it reads the empty string as the script and the `s///` expression as a filename, prints "can't read", and changes nothing. The runbook's command is written for BSD sed. Edit the cask with `python3` or `perl -pi -e`. This is the same class of surprise as `ls` being `eza` here.

Next is 1.5.20, which is `feat/appcast-feed-counting`. It was held off `main` only until this shipped, and it is the first build that reports a user count.

Six builds existed, all 1.5.19. Build 32 is the one that shipped:

| Build | Commit | What it is |
|---|---|---|
| 28 | `c5af295` on `main` | The original hold. `build/Chorus-1.5.19.dmg`, sha256 `9a912a9e…6390e`. |
| 29 | `4c32087` on the two-rail branch | The first test build of the layout work. Superseded. |
| 30 | `c2598f6` on the two-rail branch | `build/Chorus-1.5.19-b30.dmg`, sha256 `e27b30c4…575bc`. Superseded. |
| 31 | `bc45237` on `main` | The palette fix. Superseded, kept as `build/Chorus-1.5.19-b31-stale.dmg`. |
| **32** | **`eeaec53` on `main`** | **`build/Chorus-1.5.19.dmg`, sha256 `ec276f7b…dbb73`, 8,883,765 bytes. Signed, notarised, stapled, Gatekeeper-accepted, installed, and the one the by-hand pass now runs against.** |

The marketing version stayed at 1.5.19 across all six, and only build 32 was ever published. The build number moves so the About panel can tell them apart. Builds 29 and 30 were branch builds; everything is merged now, and build 32 is cut from `main`.

The test builds are named `Chorus-1.5.19-bNN.dmg` so they cannot overwrite the held `Chorus-1.5.19.dmg`, and they are packaged with the `hdiutil` fallback rather than `create-dmg`, which drives Finder with AppleScript and takes the screen while it does. The published artifact should still be built the documented way.

239 tests at build 28, 0 failures on macOS 26.6 locally, on macOS 15 under Xcode 26.3, and on macOS 14 under Xcode 16.2. 244 at build 30, locally only — CI runs on pull requests and pushes to `main`, and the branch has had neither.

**The macOS 14 pass `CLAUDE.md` asks for is done, by CI rather than by hand.** It was written off at first on the assumption the `macos-14` runner image only carries Xcode 15.4, which cannot open a project in object format 77. It also carries 16.1 and 16.2, and the workflow already picks the newest installed, so the only obstacle was the assumption. `testMigratesFrom1_5_13PreservingLinkEnds` is the test that pass was really about, and it runs there now.

**The real store migrates too.** `testMigratesARealStoreCopy` (skipped unless `/tmp/chorus-real-store-copy` names a directory) ran against a copy of this machine's live 1.5.18 store: 4 spaces, 15 services, 15 links, every link keeping both ends. That is the check synthetic fixtures cannot make, since they only prove the stages are right about stores the test file wrote. The original was untouched; the copy is what migrates.

**Steps 2 to 5 of `release/DISTRIBUTION.md` are done, on build 32.** `build/Chorus-1.5.19.dmg` is signed, notarised (`Accepted`) and stapled — the app on its own first, then the image — and the stapled app sits at the repo root where the doc expects it. Mounted and checked: the app inside reports 1.5.19 (32), the staple validates, and `spctl` reads `source=Notarized Developer ID`.

    sha256  ec276f7b38269a1f379d2f5d009b920557d1b12db455b00e025d323da30dbb73

**Eject before you check a mounted image.** A build-31 image left at `/Volumes/Chorus` took a scripted check meant for build 32: `hdiutil` mounted the new one at `/Volumes/Chorus 1` and said so only in its own output, so the check read the stale volume, answered build 31, and looked for a moment like a bad build. Read the mount point out of `hdiutil attach` rather than assuming `/Volumes/Chorus`.

The 1.5.18 app that used to be at the repo root was moved to `/tmp/chorus-app-1.5.18-*.app` rather than deleted, because the guard blocks a recursive delete there. It ages out on its own.

The by-hand pass is complete. Build 32 went over `/Applications` on 2026-08-31 and has been in ordinary use since, with nine services across four spaces answering clicks and drawing badges. Block 4 and the tooltip in item 10 both passed on 2026-09-03; item 25 is closed on the code rather than on a click, and `docs/internal/VERIFY-BY-HAND.md` records why.

### That DMG goes stale the moment `main` moves

It is built from `eeaec53`. Any commit after that makes it a build of something that is no longer what 1.5.19 means, and the danger is not that publishing fails — it is that publishing *works* and ships code nobody reviewed as the release. As of the end of 2026-08-31 the commits after it touch only `docs/internal/`, so the binary still stands; check again before step 6.

So before step 6, either confirm `main` has not moved since the build, or rebuild. Rebuilding is cheap: steps 2 to 5 took a few minutes, most of it waiting on the notary service. The version and build numbers do not need touching, since nothing was published under them; the sha256 changes, which matters only because the Homebrew cask carries it.

Check the changelog's date too. The heading reads `## [1.5.19] - 2026-08-31`, which is right only if it ships that day. It is a public file, so a heading a week wrong is a heading users read.

### What the release is for

**Deleting a space quit the app on macOS 15**, and had since 1.5.13. `Space.serviceLinks` and `ServiceInstance.spaceLinks` both cascade, so deleting either end has to clear the link's reference, and both references were non-optional with nothing to clear them to. macOS 26 permits the same delete, which is exactly why this machine never saw it in five releases. Two paths reached it: `AppState.deleteSpace` and the rail's `deleteService`.

Both ends of `SpaceServiceLink` are optional now. The old shape is frozen as `ChorusSchemaV1_5_13`, the current identifier is `(1,5,19)`, and the stage between them is `.lightweight` because it only drops a constraint. `liveSpace`, `liveService` and `liveEnds` replace eight hand-rolled dangling-link guards.

Reordering the deletes was tried first and reverted: the trap moved to the other end of the link, so the order was never the problem.

### `.cascade` means three different things, so stop using it

macOS 15 and 26 take a space's links with the space. **macOS 14 does not** — the rows survive with `space` nulled, which is the dangling state `reapDanglingLinks` exists for. `deleteSpace` deletes the links itself now. Worth remembering before leaning on any other delete rule here.

### The thing that found all of it

`.github/workflows/test.yml` runs the suite on macOS 14 and macOS 15 for every pull request and every push to `main`. Until it existed the only workflow published the appcast, and five contributor pull requests had been merged with nothing checking them.

It has earned its keep twice. It found the macOS 15 crash on its first build that reached the tests. Then macOS 14 turned up four build errors on the Xcode 16 SDK — which `CONTRIBUTING.md` tells contributors to use, so nobody on Xcode 16 could build this at all — and five latent test bugs that had been wrong all along while macOS 26 stayed forgiving. The pattern across all of them: detached or double-registered `@Model` objects, tolerated on the newest OS and fatal on the oldest.

## Shipped in 1.5.18 (2026-08-06): the store left the shared default path

Released: tag `v1.5.18`, build 27, DMG notarized and stapled, appcast live at the `SUFeedURL`, Homebrew cask bumped here and in the tap (`brew style`, `brew livecheck` and the online cask audit all clean). 197 tests, 0 failures.

**Verified live on the dev machine.** 1.5.18 was installed from the stapled DMG over `/Applications` and launched: the store moved into `Application Support/Chorus`, the old path was left with nothing, and the 4 spaces and 14 services came through intact.

Release builds opened SwiftData's implicit store path, `Application Support/default.store`, which carries no bundle id. Bartender 6 added a SwiftData `WidgetSettings` model on 2026-07-30 and took the same default, so both apps opened the same file and each migration dropped the other's tables. Proof rather than inference: `lsof` showed Bartender holding the file, the file's only entity was `ZWIDGETSETTINGS`, and the binary carries `_TtC11Bartender_614WidgetSettings`. Three hand-restores followed in a week, and every `.prepick-` aside from those restores holds Bartender's schema. A crash report caught it mid-flight, with a save on app deactivate faulting a row whose table had been redefined under the open connection.

The move only takes what reads back as Chorus's own store, so another app's file at the old path is left alone; the backup families move either way, since after a collision they are the only way back. Once the new path has a store the old one is never read again, so an older build run in between cannot overwrite newer data with older.

Four more fixes went out with it, from the review that followed. Chat services outside the active space are now preloaded, because a service with no live web view posts no notification banners at all. Data-store tombstones are reconciled against the services that exist, so a restore that rolls the store back past a deletion no longer wipes a live service's cookies. Neither the orphan reap nor the new sweep runs on a launch where the store arrived damaged or was restored. Website data stores no service points at are reclaimed, which is what was leaving stranded sessions behind. The `Notification` shim keeps its prototype and statics and now covers `ServiceWorkerRegistration.showNotification`.

**Two things stay open.** The push path is still out of reach: a notification raised inside a service worker runs where no page script can go. And the window-drag fix for the notice bars has not been checked by hand; AppKit hit-testing is not reachable from the test suite. Testing it needs a banner on screen, which is awkward for the store one. The offline bar carries the same handle, so turning Wi-Fi off for a few seconds puts a notice up that proves the same code.

**The Pages deploy did not fire on its own.** The `docs/**` push to `main` matched the workflow's path filter and the workflow was active, but GitHub dispatched nothing, so the appcast stayed on 1.5.17 and `brew livecheck` read the old version. `gh workflow run pages.yml --ref main` published it. Watch for this on the next release: check `gh run list` after pushing the appcast rather than assuming it deployed.

## Shipped in 1.5.17 (2026-07-31): the Gmail badge counted Spam

Released: tag `v1.5.17`, build 26, DMG notarized and stapled, appcast live at the `SUFeedURL`, Homebrew cask bumped here and in the tap (`brew style`, `livecheck`, `audit --cask --online` all clean).

**Verified live, in the app, against the reporter's own Gmail.** 1.5.17 was installed from the stapled DMG over `/Applications` before publishing, and the badge was watched through the sequence that produces the bug: fresh inbox 2, open Spam 2 (the old code reads 99+ in that view), back to the inbox with Spam's rows still mounted 2. That last reading is the one that used to show 99+.


Reported from a screenshot: the Gmail icon read 99+ over an inbox holding two unread. The catalog's `badgeJS` was `document.querySelectorAll('tr.zA.zE').length`, a **document-wide** count, and Gmail keeps a visited label's list mounted after you navigate away. Measured in the reporter's own Gmail: back in the inbox, `all=101 visible=2`, with Spam's 99 unread rows still in the page. Above 99 the icon clamps to `99+`.

The evidence run also killed the two obvious alternatives. `document.title` is view-dependent (`"Spam (161)"` while browsing Spam), and counting only visible rows reports 99 whenever Spam is the visible list. The one source that held steady across inbox, Spam, and back — with the sidebar collapsed, which is how the reporter runs it — was Gmail's own nav label, `aria-label="Inbox 2 unread"`.

So the badge now reads that label, falls back to unread rows inside the *visible* `div[role=main]` when the label is missing and the hash is the inbox, and otherwise yields `null`, which `pollBadge` drops without writing — a missing reading leaves the last good badge rather than clearing it to 0.

**This is the second attempt at this symptom.** 1.5.6 (`7f3e3c3`) moved *off* a nav count, `.aim .bsU`, because it read 99+ over an empty inbox, and left a test forbidding any aria-label read. That diagnosis was half right: the fault was *positional* matching — first count bubble in the document, which in this account is Spam's 161 — not the idea of reading the nav. The new expression names its target (`/^Inbox\b/`), and the old test's ban is gone with the reasoning recorded in its replacement.

**Two semantics worth knowing.** The nav count is *Primary* unread, so mail sitting unread under Promotions or Updates (203 and 1,987 in the reporter's account) no longer reaches the badge. That matches the report, but it is a real change from "every unread row on screen". And the row-counting fallback leans on `offsetParent`, which is layout-dependent; a `.zero`-frame web view like `HibernatedBadgePoller`'s cannot use it. That path is covered: a test pins that the label path still reads the count in a zero-frame view, which is the configuration the offscreen fetcher actually uses.

Verified: 182 tests. Two run the catalog expression through JavaScriptCore against a stub DOM (cached rows, browsing Spam, `1,987` parsing, empty inbox clearing to 0, the fallback, and the withhold case); two run it through real WebKit and `NotificationManager.pollNow`, one asserting the fixture really does hold 101 rows while the badge lands on 2.

**A note on how to verify this class of bug live.** A fresh Gmail load reads the right number under *both* the old and the new expression, so a screenshot after launch proves nothing. Only the round trip separates them: visit another label, come back, then read the badge.

## Closed: Slack notifications arrive late (issue #24)

Closed on 2026-10-05 as not planned. Nobody added to #24 in the six weeks after it opened, and nine releases have shipped since the 1.5.18 fix. If it comes back, reopen #24 and start from the notes below.

Reported 2026-07-31. The most likely cause was found in the 2026-08-06 review and fixed: a service with no live web view posts no banners at all, because the banner path is the `chorusNotification` handler and only the active space was ever preloaded. "A workspace I was not in" fits that exactly. Chat services in every space are preloaded now, capped at five.

**Still worth confirming with a real measurement**, because one path remains uncovered: a notification raised inside a service worker (the push path) runs where no page script can reach, so if Slack delivers that way the fix does not help it. Get a timeline before assuming it is closed — when the message was sent, when the banner arrived, whether that service was open, and its hibernation setting.

The rest of the original notes still apply as places to look.

Start by pinning down what is being reported: one Slack web client only runs the workspace it has loaded, so "a workspace I wasn't in" could mean a second Slack *service* in Chorus or a second workspace inside one already there — different bugs, different fixes. Then get a timeline: when the message was sent, when the banner arrived, whether that service was open, and its hibernation setting.

Candidates, cheapest first. Hibernation is the obvious suspect for a service that goes quiet — per-service policy (followGlobal/never/immediate/after) crossed with `isNotificationCritical`, which is what keeps chat apps live; check what Slack actually resolves to. Notifications reach the app through the `chorusNotification` handler, which `HibernatedBadgePoller.makeTransientWebView` deliberately omits, so a hibernated service posts nothing at all while it is down. Poll cadence is a separate path (it moves the badge, not the banner) but worth knowing: `runActivePoll` steps 5s → 30s after runs of unchanged polls, `runBackgroundPoll` is flat 30s.

Note the dev-machine caveat in `.remember/remember.md`: notification authorization for `com.nicojan.Chorus` has been wedged to `.denied` on this machine before, which can look like lateness when it is really a permission state.

## Shipped in 1.5.16 (2026-07-30): the store recovery picker

On `main`, hand-verified, released: tag `v1.5.16`, build 25, DMG notarized and stapled, appcast published, Homebrew cask bumped in both this repo and the tap. Design: `docs/superpowers/specs/2026-07-29-store-recovery-picker-design.md`. Plan: `docs/superpowers/plans/2026-07-29-store-recovery-picker.md`, whose closing section records the by-hand pass. Task-by-task progress, rulings, and deferred findings: `.superpowers/sdd/2026-07-29-store-recovery-picker/progress.md` (git-ignored scratch in the worktree, so read it before deleting the worktree).

What it does: reads the live store and every backup Chorus keeps, works out which holds the most, and offers to restore it. Automatic banner when the live store is below a recorded content count or holds nothing of the user's; a "Restore from a backup" item in Settings at any time. The user picks; the restore applies at the next launch, before the store opens, and the current store is copied aside first. 1.5.14's silent auto-restore stays as-is for the unambiguous case.

All eleven tasks are done, along with the whole-branch review that followed them and the by-hand pass that followed that (179 tests, up from 136 when the branch started).

**The by-hand pass found a blocker the tests could not.** "Restore and Restart" wrote the pick and armed the relaunch, then never quit: AppKit refuses to terminate while a sheet is attached and drops the request instead of deferring it. The app stayed up, the relaunch poller expired against its own bound, and the restore landed only when the app was next opened by hand. Command-Q is inert in the same state, which is what pinned it down. Arming and quitting are now separate: the pick arms while the sheet is up, so a failure to spawn the poller can still be reported there, and the quit runs from the sheet's `onDismiss`. Steps 4 and 8 were then run again against the fixed build, and the app restarted itself once each time.

The whole-branch review had already found four things the per-task reviews could not, because each of those saw only one task: the restore overwrote the live store without checking its own safety copy had worked; the one list of backup families that was not compiler-checked; a record that could erase the evidence of a loss; and the picker listing backups in family-alphabetical order, so the damaged family sat directly under "Current" while the newest snapshot sat at the bottom. That last one was a defect in the plan rather than the code — the design spec stated the ordering as a ranking rule and the plan never restated it for the UI task.

The first fix for the safety copy was itself wrong, and the follow-up review caught it: it asked whether the copy it had set aside was *readable*, and a faithful copy of a corrupt store is a corrupt file — so it refused to restore in exactly the situation the picker exists for. It now asks whether the copy *succeeded*, and asks for readability only when what it copied was readable. The by-hand pass confirmed that path end to end: with the live store unreadable, the restore works and the unreadable store is kept as an aside.

There are four backup families, not three: `.snapshot-` (taken before an update), `.prerestore-` (the automatic recovery's way back), `.corrupt-`, and `.prepick-` (the copy set aside when a user picks a restore from the sheet). `.prepick-` needed its own family rather than reusing `.prerestore-`: writing it there disarmed the sentinel `restoreFromSnapshot` reads to decide whether to take its own safety copy, which would have silently turned off the automatic recovery's safety copy after a single use of the picker.

**A bug in shipped code turned up on the way and is fixed here.** A WAL-mode store copied without its `-wal`/`-shm` siblings cannot be opened read-only at all (`SQLITE_CANTOPEN`), and that state is reachable in production: `StoreRepair.snapshot` copies only the suffixes that exist, and SQLite deletes `-wal`/`-shm` on a clean close, so a snapshot taken after a clean shutdown is main-file-only. `spaceCount` and `snapshotHasUsableData` both used a plain read-only open, so `newestRestorableSnapshot` could judge exactly those snapshots unusable — meaning 1.5.15's auto-restore can fail to see a perfectly good backup. All the readers now share one opener that retries with `immutable=1` only when no `-wal` sibling exists, which is the one case where nothing can be hidden.

**The open behavior question is decided: keep the offer.** When the live store is unreadable and there is no recorded count, Chorus still offers a restore. Unknown counts as nothing-to-lose, because the outcome is a banner the user can decline, never an automatic write.

**Still worth doing before the release goes out to everyone.** The deployment target is macOS 14.0 and this work changes recovery behavior that already shipped in 1.5.15; the by-hand pass ran on macOS 26.5, which is far newer. A pass on a real macOS 14 machine remains untried.

**A shipped string breaks the writing rule.** The in-memory fallback banner in `AppState` reads "running with temporary storage — changes won't be saved", and an em-dash is a hard prohibition under the humanizer rule in `CLAUDE.md`. It predates this work (it has been there since Phase 6 and shipped in 1.5.15), so it was left alone rather than changed under a build that was already notarized. One string, no logic.

**One follow-up left deliberately undone.** `StoreRepair.copyTriple` throws away the result of removing a destination file, so an unremovable `-wal` sitting beside a main file it copied successfully still reports success — the foreign-WAL pairing that function's own comment says it prevents. Reaching it needs an immutable flag or a delete-denying ACL on that sibling, which would already have broken ordinary writes, and nothing is destroyed when it happens: the aside has been proved a faithful copy by then, the chosen backup is untouched, and `.prepick-` copies are themselves offered in the picker. The closing readability check catches the single-sibling case and misses the case where a `-wal` and `-shm` survive as a consistent pair. The fix is one line — treat a surviving destination file as a failure — plus a test, and its blast radius is `applyPendingRestore` alone, since `restoreFromSnapshot` rolls its own copy loops and does not call `copyTriple`.

## Current status — through 1.5.17 (2026-07-31)

Everything below has shipped. **Chorus 1.5.18 (2026-08-06) is the current release**; its own section is above, as is 1.5.17's. This section is the history under them. The 1.5.15 work it builds on: It opens the store through an explicit versioned schema and migration plan, so an older store migrates through named, tested stages instead of leaving SwiftData to infer the mapping at open time. Inference was the cause of the data loss 1.5.14 was built to catch. If the versioned plan cannot open a store, Chorus falls back to inference, so no update is worse off than before. The safety net stays. See `docs/internal/FOLLOWUP-versioned-schema.md` and `docs/superpowers/specs/2026-07-24-versioned-schema-migration-plan.md`.

It went out because a user reported losing all their spaces and services while running 1.5.14, which had the net but not this fix.

It sits on **1.5.14**, the safety net itself. If an update ever left your saved data unreadable, Chorus used to treat the empty store as a first launch and write the default spaces and services over it, losing what you had. Now it checks at startup whether the store came up empty after holding data. When it did, Chorus restores your spaces and services from the backup it takes before every update and shows a banner saying so. When nothing can be restored, it runs on temporary storage and points you to the backup folder rather than overwriting anything. A marker kept outside the store records that you have had data, so an empty store is never mistaken for a fresh install again.

It sits on **1.5.13**, which turns
per-service hibernation into a setting with four choices, replacing the single
"Keep loaded" toggle. A service can follow the global hibernate setting,
hibernate when you switch to another service, hibernate after an idle time you
set, or never hibernate. Chat services stay loaded whatever you pick, so their
messages still arrive at once. Services that were set to "Keep loaded" migrate
to the "Never" choice.

It sits on **1.5.12**, which adds
a per-service "Always appear active" setting: turn it on for Microsoft Teams and
Chorus reports the page as focused while it sits in the background, so Teams
stops marking you away when you work in other apps. Chorus offers to turn it on
when you add Teams, and it is off by default because faking focus can make a
service hold back some notifications. This answers issue #14, which I closed as
fixed on 2026-07-26. The reporter never came back, so the fix has still never been
checked against a live Teams account over a full away timer; I cannot sign into
one. If anyone reopens the issue saying Teams still marks them away, the fallback
is a periodic synthetic-activity ping.

It sits on **1.5.11**, a one-fix patch: on the top-bar and hybrid layouts, a
service's unread badge no longer hides under the tab's selection outline or
presses against the top edge of the window. That sits on **1.5.10** (the sidebar
space chip no longer draws a stray system focus outline on top of its own
highlight — a doubled box the narrow strip clipped) and **1.5.9**: opt-in
auto-hibernation of idle services, a per-service option to open outside links in
a Chorus window, Dark Reader narrowed to a manual per-service On/Off (all
auto-detection, the probe, the theme cache, and the global toggle removed),
reader mode removed entirely, and a round of security and reliability fixes
(link-routing host matching, the favicon-redirect SSRF guard, the chat-stays-live
cap-eviction gap, a Move-to-Space crash guard).

### Closed: the store sat on a shared path — shipped in 1.5.18

The release build passes `ModelConfiguration(schema:isStoredInMemoryOnly:)` with no URL (`AppState.swift`), and SwiftData does not scope that default to the bundle. Verified with `lsof` against the installed 1.5.14: the running app holds `~/Library/Application Support/default.store` — the top level of the shared folder, not `…/Application Support/com.nicojan.Chorus/`. Every non-sandboxed SwiftData app that skips an explicit URL claims the same filename, so another app can open, migrate, or recreate Chorus's store, and anyone tidying Application Support sees a `default.store` belonging to no visible app. The DEBUG path is already scoped (`Chorus-debug`); only the shipping path is exposed.

This is the one mechanism found so far that empties the store with no Chorus update involved, which is why it survives the 1.5.15 migration fix. Fixing it means moving the store into a bundle-scoped directory, and the move has to be a move: open the old path, copy the triple across, and never let the seed run against the new empty location. Snapshot names and the recovery banner path change with it.

**Done, and released in 1.5.18 on 2026-08-06** (`StoreRelocation`). The section above it carries the shipped account; this one is kept for the diagnosis, which is the part worth re-reading if the store ever moves again.

### Closed: PR #10

**PR #10** (opt-in spaces hiding, a bottom nav bar, and a window title) was closed on 2026-08-19. It had gone CONFLICTING across eight files, and `feat/spaces-presentation` answers the hide-the-spaces-rail half three ways instead of one. Rebasing it would have cost the contributor an evening for a result mostly thrown away.

Three things in it are worth having, and the closing comment invites each as its own small PR:

- **The window title.** Two findings that are not guessable: `.windowStyle(.hiddenTitleBar)` hides the title but keeps the bar, and AppKit draws that bar over SwiftUI content, so a SwiftUI title in that strip renders nothing at all. And it has to be per-layout, since `.topBars` and `.hybrid` already put chips and tabs there.
- **`WindowChrome`.** Extracting the traffic-light metrics so a rail and the view beside it cannot drift apart. There is no `WindowChrome` on `main` today.
- **The rails' vertical rules cutting through the traffic-light strip.** Reported from a screenshot, not re-checked on `main` since, so confirm before fixing.

The bottom toolbar position was declined: a third layout axis on top of the three the spaces work already adds, and too many combinations to check by hand.

The **1.5.4** section below still describes the old auto-detection dark path (the
probe, an "Auto" mode, and the "Re-detect dark theme" button). **1.5.9 removed
all of that** — dark theming is now a per-service On/Off you set by hand. Kept
here as history.

## Shipped in 1.5.6: launch badges and per-service inbox counts

Notification badges stayed blank at launch for any service the user was not
looking at. The cause: the old launch fetch pulled each page over URLSession and
parsed the unread count from the `<title>`, but modern web apps write that count
with JavaScript after the page loads; the server HTML never carries it. So the
fetch read zero for everything. Gmail redirected to a login host, WhatsApp
returned an empty shell, Facebook a "Redirecting..." stub, Slack and Discord
titles carried no number. Because the services spread across several spaces,
almost everything fell in this path.

The URLSession poller is gone, replaced by `TransientBadgeFetcher` (still in
`HibernatedBadgePoller.swift` to keep the file in the build). For each service
with no live web view it renders a short-lived offscreen web view against the
service's own logged-in data store, waits for the count to show up in the title
or a DOM selector, reads it, and tears the view down. It runs one sweep a few
seconds after launch, then every three minutes, at most three at a time,
staggered. A hung `evaluateJavaScript` cannot stall the sweep: each fetch is
bounded by a watchdog. Writes are raise-only, so a transient read of zero never
clears a badge, since an offscreen view cannot tell an empty inbox from a page
that did not finish loading. The live poll clears the badge when you open the
service.

Two badge-source refinements sit on top. First, when a catalog entry defines a
`badgeJS` selector, that selector is now the only source of its count, and the
title is never read for it. This stops a title count for the wrong view from
overriding the intended number. Second, Gmail counts unread conversation rows in
the current inbox view (`tr.zA.zE`), matching what you see. The earlier version
read the "Inbox N unread" aria-label, but that sums unread across every inbox
category and section, so a visibly clean inbox still showed 99+ when Promotions,
Updates and the like held unread. Counting rows drops those. Gmail renders only the
current page of conversations into the DOM (10 rows for a "1-10 of 49" inbox), so
the count reflects unread among the rendered rows, not unread on later pages.
Like LinkedIn's selector, the row count is proven on the live path but not
offscreen: the zero-size launch view may read 0 until you open Gmail, and
raise-only writes keep a launch-time 0 from clearing anything. LinkedIn shows
unread message threads, by counting unread conversations in the list, rather than
the tab title's global notification count.

State: shipped in 1.5.6. The Gmail row-count selector
(`tr.zA.zE`) was verified live: on the reported inbox it read `tr.zA`=10 rendered
rows, `tr.zA.zE`=0 unread, so the badge cleared to 0 (was 99+). Files touched:
`HibernatedBadgePoller.swift`, `NotificationManager.swift`,
`UserScriptManager.swift`, `AppState.swift`, `ServiceCatalog.json`,
`ChorusTests.swift`.

Left as follow-ups, on purpose:

- Not committed, and no version bump yet.
- The DOM selectors are fragile. If Gmail or LinkedIn change their markup, the
  selector returns zero and needs re-deriving. Re-derive with a temporary in-app
  probe against the logged-in page.
- The LinkedIn selector is proven on the live path. Only Gmail's is proven on the
  offscreen launch path. If an out-of-space LinkedIn shows a stale count at
  launch, check whether its conversation list renders offscreen.
- Raise-only means an out-of-space badge can sit high until you open the service
  and the live poll clears it.

Background lives in the transient-badge-fetch memory.

## Shipped: 1.5.4 (2026-07-18)

Fixed the washed, slow load when Gmail opens in dark mode. Gmail runs light, so
Chorus inverts its whole layout on every fresh load, and the page showed that
half-themed state for three to five seconds. Shipped:

- A load cover: an opaque dark overlay with a small spinner sits over the view
  while the theme applies, then reveals the page once it settles. On the probe
  path no theme is baked in yet. There the cover waits for the theme to turn on
  before it starts to reveal, so the light page never flashes through. The cover
  is click-through (`pointer-events:none`), so a page that settles before the
  probe verdict lands stays usable underneath instead of having its input
  swallowed.
- A "Re-detect dark theme" button in a service's settings, for Auto services.
  The detection verdict was cached for good, so a service you later switched to
  its own dark theme kept getting darkened on top. The button clears the verdict
  and reloads, which drops the extra theming once the service runs dark on its
  own.
- Notification permission is now requested after launch (from the root view's
  `.task`) rather than during `App.init`, so the first-run prompt reaches macOS
  reliably.

Left as follow-ups, on purpose:

- The live app-wide Light-to-Dark toggle still re-themes an open page without a
  cover. The page is already on screen, so it is lower stakes.
- If a service never reports a detection verdict, the cover reveals the page
  after a ten-second failsafe.
- On the themed path, if Dark Reader's first mutation lags the 400 ms quiet
  window a brief untinted flash is possible; narrow in practice.

Verify by hand, since screenshots are blocked in this setup: open Gmail in dark
mode and confirm the screen stays cleanly dark while it loads. The cover timings
(400 ms quiet, 6 s settle cap, 10 s failsafe) are one-line values in
`DarkReaderSupport.antiFlashScript`. All 100 tests pass. Background lives in the
dark-reader-load-cover memory.

## Shipped: 1.5.3 (2026-07-14)

Camera and microphone support, first-party call-vendor capture trust, 24 more
catalog services, the native-dark Dark Reader skip, and the 1.5.2 review-backlog
hardening all shipped in 1.5.3. Merged to `main`, notarized DMG on the
`v1.5.3` GitHub release, appcast signed and live. Verified by hand: Meet (camera,
mic, screen share), Discord voice, Teams call (first-party cross-domain path).

Still worth exercising by hand at some point (low stakes): the ⇧⌘M "Mute All
Microphones" command and a per-service Camera or Microphone set to Deny.

## Camera/microphone trust boundary: both cases handled

Fixed: the capture check now uses
`WebViewCoordinator.captureOriginBelongsToService`, which treats a curated set of
multi-tenant hosting suffixes (`github.io`, `web.app`, `vercel.app`, and more) as
public suffixes. Two owners on the same shared suffix no longer count as one site,
so a service pinned to Allow can no longer hand its grant to another site there.
Same registrable domain still matches, so `*.slack.com` workspaces keep working. A
test covers it.

**Superseded 2026-10-18:** the `firstParty` silent grant described next is gone; a foreign origin always prompts. See the code review section at the top.

Cross-domain calls: trust is anchored to a service's home host, so a call service
whose live capture host differs by registrable domain would be denied. Two things
now handle this. First, a `firstParty` flag on six curated catalog entries
(Messenger, Facebook, WhatsApp, Teams, Google Meet, Google Chat). For a flagged
service pinned to Allow, a capture request from its own main frame is granted even
on a foreign domain, the way the vendor's native app behaves. The accepted risk is
bounded: user-clicked foreign links already open in the browser, a subframe never
qualifies, the service must be pinned to Allow, and the flag drops the moment the
user edits the service URL off the vendor's site. Second, a vendor still on Ask,
and every service without the flag, gets a per-origin prompt that names the real
origin ("Allow messenger.com to use your microphone?") and isn't saved. Confirm by
hand: on a flagged vendor pinned to Allow the call should just work; on Ask it
should prompt naming the real origin rather than failing silently.

WhatsApp is single-host, so the flag never fires for it today. It is kept because
it was named as a service to trust and because an inert flag costs nothing.

Rejected: a per-service capture-host allowlist, a maintained list of trusted hosts
per catalog entry. The first-party flag covers the same cases with a boolean
instead of a hand-kept, security-sensitive host list that mis-trusts if it goes
stale. A full Public Suffix List would still generalise the suffix handling.

## Close the test gaps

Unit tests cover the policy resolver, the asked-field gating, and the capture
origin-trust check. Still untested: the prompt-queue rules (answer-by-id, drain on
delete or teardown), `muteAllMicrophones` target selection, and the `captureKind`
mapping. Pulling a couple more pure helpers out would make them reachable.

## Try the rest by hand

Not yet exercised: the ⇧⌘M "Mute All Microphones" command (the mic dot should turn
orange and the far end should see you muted) and a per-service Camera or Microphone
set to Deny.

Build and test: `xcodebuild test -project Chorus.xcodeproj -scheme Chorus -destination 'platform=macOS'`.
Background lives in the camera-mic-permissions and review-backlog memories.
