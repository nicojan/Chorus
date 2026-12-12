# Announcements

Chorus reads a message for everyone at launch and shows it. Later hides it for three days, and it comes back at the first launch after that. Don't Show Again hides it on that Mac for good. Use it sparingly: for news every user needs, such as Chorus Plus coming. Keep it short: two sentences is plenty.

## Sending one

1. Copy `release/announcement.example.json` to `docs/announcement.json` and edit it.
2. Try it in a Debug build first: `defaults write com.nicojan.Chorus.debug debugAnnouncementURL file:///full/path/to/docs/announcement.json`, then launch. Debug shows it at every launch, even after Later or Don't Show Again. Delete the key when you are done.
3. Run the text through the humanizer, as for any public text.
4. Commit and push to main. The Pages workflow publishes it, and GitHub's cache serves the new file within about ten minutes.

Each copy fetches the file once per launch, so a message reaches people as they next open Chorus. Most people leave it running, so expect days, not hours.

## Stopping one

Delete `docs/announcement.json` and push. That stops new copies from showing it; it does not take it off a screen where it is already up. Set `expires` as well, so a message stops even if the file stays up.

## The format

| Field | Required | What it does |
|---|---|---|
| `id` | yes | Later and Don't Show Again go by id. Use a new id for a new message: an id someone turned off stays off. |
| `title` | yes | Up to 80 characters. |
| `body` | yes | Up to 700 characters, plain text. `\n\n` starts a paragraph. Markdown shows as typed. |
| `expires` | no | An ISO 8601 time, such as `2027-03-01T00:00:00Z`. Not shown after it. |
| `minVersion`, `maxVersion` | no | The versions that show it, both inclusive. Set `maxVersion` to the last release before Plus, so the Plus release never shows a message about Plus coming. |
| `link` | no | `title` (up to 30 characters) and `url`: a button that opens the page in the browser. |
| `share` | no | `title` (up to 30 characters), `text` (up to 280) and `url`: the main button, which opens the Mac's share menu with the text and the address. |

A link or share address must be https on `nicojan.com`, `www.nicojan.com`, `nicojan.github.io`, or under `github.com/nicojan`. Chorus drops the whole message if one field breaks a rule, and a message it drops shows nothing. Check a new message in a Debug build before you push it.

## What it sends

A plain GET for the file, with no cookies and nothing about the Mac. GitHub Pages keeps no request logs. Versions released before this feature never ask.
