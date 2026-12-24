# Chorus Plus: copy draft for review

Draft only. Nothing here is published or in the README yet. Each block says where it goes. Decisions still open are marked **Decide**.

Reviewed 2026-12-08 against the code and the license Worker; the changes are listed under "Review notes" at the end.

## 1. README: the comparison paragraph (replaces the one under "How Chorus compares")

```
Chorus, Rambox, and Franz all put your web apps in one window. They differ in how they are built and what they cost. Rambox and Franz are Electron apps that bundle Chromium and run on Windows and Linux as well as macOS, and both charge for the full feature set. Franz's free tier stops at three services and one workspace. Chorus is a native macOS app. It uses the system's own WebKit instead of shipping a browser inside itself. Everything most people use is free, with no limit on services or spaces, and the source is open under the MIT license. Four extra features cost a one-time fee.
```

## 2. README: the table's Price row

```
| Price | Free; four extras US$3 each or US$10 together, paid once | Freemium | Freemium; free tier caps at 3 services |
```

And the sentence under the table, which says "native and free", becomes:

```
Chorus makes two trades for staying native. It runs only on macOS, and it ships with more than seventy preset services where Rambox lists several hundred, though you can add any site by its URL. It also keeps your data on your Mac rather than syncing across devices.
```

## 3. README: a new section, "Chorus Plus", after "How Chorus compares"

```
## Chorus Plus

Four features cost money:

- Web extensions, from the catalog or from a file
- Custom JavaScript in a service's page
- Services that show in every space
- Mac apps in the rail

Each one is US$3, or US$10 buys all four and any I add later. You pay once; there is no subscription. One license works on all the Macs you use. Spaces, groups, the user-agent picker, custom CSS, dark mode, blocking and the rest stay free.

Each feature has a free 14-day trial, which starts when you press Start Trial. When a trial ends, Chorus deletes nothing: your services stay in every space, your scripts keep running, and your Mac apps stay in the rail. To change a script, add a Mac app or put another service in every space, you need to buy that feature. Extensions stay in the list but do not run until you buy them.

If you used Chorus before Chorus Plus existed, every feature is yours at no cost. Chorus works this out the first time the new version opens.

Chorus is still open source under the MIT license, so you could build a copy with the checks taken out. I ask you to pay if you use these features: the money pays for the time Chorus takes.
```

## 4. README: added to "What Chorus sends"

```
Buying Chorus Plus goes through Polar, which takes the payment and sends the receipt. Chorus never sees your card. After you pay, Polar sends you to a page on licenses.nicojan.com that hands your license to Chorus. The license holds the order number and the features you bought, not your name or email, and Chorus checks it on your Mac. If you restore a purchase, Chorus sends the key from your receipt to that server, which asks Polar whether the key is real and sends back a license. The server keeps, for each purchase, the order and checkout numbers, Polar's number for you as a customer, the feature and the license it signed. It keeps them so it can send the same license again and turn down a restore after a refund. It never gets your name, email or card. Once a day, a Mac that holds a license also downloads the list of refunded orders from that server. The request carries nothing about you or your license, and every copy of Chorus gets the same list.
```

## 5. Terms and refunds (README section, and the text for Polar's refund policy field)

Refund window: 14 days, the same as the trial (Nico, 2026-12-06).

```
## Refunds

If Chorus Plus does not work for you, email me at hi@nicojan.com within 14 days of buying it and I will refund you in full. I do not ask why. Polar sends the money back to the card you paid with. The license stops working the next time Chorus checks for refunds, which it does once a day.
```

Polar's refund field (shorter):

```
Full refund within 14 days of purchase. Email hi@nicojan.com and say which order.
```

Contact address: hi@nicojan.com (Nico, 2026-12-06).

## 6. In-app strings (already in the code, listed here for review)

The Plus sheet (`Chorus/Views/Plus/PlusSheet.swift`):

| Where | Text |
|---|---|
| Title, from a gate | `<Feature> is part of Chorus Plus` |
| Title, opened on purpose | `Chorus Plus` |
| Summary, opened on purpose | `A few extra features, each with a free trial. Everything else in Chorus stays free.` |
| Trial offer | `Try it free for 14 days. Nothing you set up goes away when the trial ends.` / button `Start Trial` |
| Trial over | `Your trial ended on <date>. What you set up during it is still here.` |
| Buy buttons | `Buy <Feature>: US$3`, `Buy All Features: US$10` |
| License entry | `Already bought it?`, fields `License (starts with CHORUS1)` and `Key from your receipt (CHORUS-…)`, buttons `Activate`, `Restore` |
| Close button | `Close`, or `Not Now` / `Continue` when a gate is waiting |

Feature summaries (`Chorus/Plus/PremiumFeature.swift`):

| Feature | Summary |
|---|---|
| Extensions | Add web extensions to your services, from the catalog or from a file. |
| Custom JavaScript | Run your own script in a service's page. |
| Services in Every Space | Keep a service in the rail of every space. |
| Mac Apps in the Rail | Put Mac apps in the rail beside your services. |

Messages (`Chorus/App/AppState+Plus.swift`):

| When | Text |
|---|---|
| License added | `Thank you. This Mac now has <features>.` |
| Bad signature | `Chorus could not confirm this license. Copy it again from the page you bought it on, or restore it with the key from your receipt.` |
| Newer format | `This license needs a newer Chorus. Update Chorus, then try again.` |
| Unknown feature | `This license is for a feature this version of Chorus does not have. Update Chorus, then try again.` |
| Not a license | `That is not a Chorus license. It starts with CHORUS1.` |
| Restore, empty | `Paste the license key from your receipt email.` |
| Restore, rate limit | `Too many tries. Wait a minute, then try again.` |
| Restore, unknown key | `Polar does not know that key. Copy it again from your receipt email.` |
| Restore, refunded, or a refunded license pasted | `That purchase was refunded, so its license no longer works.` |
| Restore, server down | `Chorus could not reach the license server. Try again later.` |
| Restore, no connection | `Chorus could not reach the license server. Check your connection, then try again.` |

Gates in place:

| Where | Text |
|---|---|
| Settings > Extensions, held at launch | `Your extensions are kept but not running. Extensions are part of Chorus Plus.` / `Chorus Plus…` (shown only while one is on) |
| Edit Service, no script | `Custom JavaScript is part of Chorus Plus.` / `Get Custom JavaScript` |
| Edit Service, script kept | `Your script still runs. Changing it is part of Chorus Plus.` |
| Settings > Chorus Plus, founder | `You used Chorus before Chorus Plus existed, so every feature is yours. Thank you.` |

Settings > Chorus Plus:

| Where | Text |
|---|---|
| Section titles | `Features`, `Licenses on This Mac`, `All Features`, `Already Bought It?` |
| Feature status | `Bought`, `Yours`, `Free in this version`, `Trial: <n> days left` (`Trial: 1 day left`), `Free trial available`, `Trial ended` |
| Feature button | `Get It` |
| License row | `Order <id>` / `Remove`; a refunded one adds `Refunded: this license no longer works.` |
| Buy | `Buy All Features: US$10`, `Or buy one feature for US$3 with its Get It button.` (was `Or US$3 for one feature: use Get It beside it.`) |
| Debug builds only | `Debug`, `Override`, `None`, `Simulate a new install`, `Unlock everything`, `Unlocked (Debug)` |

## Review notes (2026-12-08)

Checked against the code on `feat/chorus-plus`, the license Worker and the competitors' pricing pages.

- **Section 3, trial start.** The draft said a trial "starts the first time you use it". In the app it starts only when you press Start Trial (`PlusSheet.swift`). Fixed.
- **Section 3, after a trial.** Added what stops working: changing a script, adding a Mac app, putting another service in every space. Without it, "Chorus deletes nothing" reads as if nothing changes.
- **Section 4, what the server keeps.** The draft said the server keeps "the order number and the license". D1 also stores the checkout id, Polar's customer id, the feature and the dates (`release/license-worker/src/store.js`). The customer id is what refuses a restore after a refund. Listed them all, said what they are for, and added the success page, which the draft skipped.
- **Section 5, refund timing.** "Within a day" holds only while the Mac is on and online. Now it says the license stops at the next daily check.
- **Settings > Chorus Plus, Buy line.** "use Get It beside it" repeats "it" and reads oddly. Changed the string in `PlusSettingsView.swift` too.
- **Section 3, how many Macs.** Added 2026-12-24, after Nico signed off the rest, so he has not read this sentence: "One license works on all the Macs you use."
- **Checked and left alone.** Franz's free tier is 3 services and 1 workspace (meetfranz.com/pricing). Rambox has a free Basic plan, so "Freemium" fits. The catalog has 75 presets, so "more than seventy" holds. The US$10 license covers features added later (`License.coversAll`).
- **Decided 2026-12-15 (Nico).** Section 1's "stays lighter on memory" is cut: nobody has measured it against Rambox or Franz, and "instead of shipping a browser inside itself" already says how Chorus differs. `marketing/reddit-post.md` makes the same claim; cut it there too before posting.
