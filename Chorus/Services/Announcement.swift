import Foundation

/// A message for everyone running Chorus, shown at launch.
///
/// Published as `docs/announcement.json`, which GitHub Pages serves next to the
/// appcast. Add the file to broadcast, delete it to stop. Later brings a
/// message back after `snoozeInterval`; Don't Show Again ends it on this Mac
/// for good. Both go by `id`, so a new message needs a new id. See
/// `release/ANNOUNCEMENTS.md` for the format and how to send one.
///
/// The text is shown as plain text, never as HTML or Markdown, and a link may
/// only go to one of `allowedHosts`, so a file that someone else managed to
/// put there could show words but could not send anyone to their site.
struct Announcement: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let body: String
    /// After this moment the message is no longer shown.
    let expires: Date?
    /// The oldest version that shows it, inclusive.
    let minVersion: String?
    /// The newest version that shows it, inclusive.
    let maxVersion: String?
    /// A button that opens a page in the browser.
    let link: Link?
    /// A button that opens the share menu, to pass Chorus on.
    let share: Share?

    struct Link: Decodable, Equatable, Sendable {
        let title: String
        let url: URL
    }

    struct Share: Decodable, Equatable, Sendable {
        let title: String
        let text: String
        let url: URL
    }
}

enum Announcements {
    /// Where the message lives. GitHub Pages, like the appcast before 1.5.20.
    static let feedURL = URL(string: "https://nicojan.github.io/Chorus/announcement.json")!

    /// The ids someone chose Don't Show Again for on this Mac.
    static let dismissedIDsKey = "chorus.dismissedAnnouncementIDs"

    /// When each message put off with Later may come back, by id.
    static let snoozedUntilKey = "chorus.snoozedAnnouncements"

    /// How long Later puts a message off: it comes back at the first launch
    /// after this.
    static let snoozeInterval: TimeInterval = 3 * 24 * 60 * 60

    #if DEBUG
    /// Reads the message from this address instead, a `file://` one included,
    /// and shows it even when it was put off or turned off. For trying a message
    /// out in a Debug build before publishing it.
    static let debugURLKey = "debugAnnouncementURL"
    #endif

    static let maxIDLength = 64
    static let maxTitleLength = 80
    static let maxBodyLength = 700
    static let maxButtonTitleLength = 30
    static let maxShareTextLength = 280

    /// The only hosts a link or share address may point to.
    static let allowedHosts: Set<String> = ["nicojan.com", "www.nicojan.com", "nicojan.github.io"]

    /// Whether `url` is one Chorus will put behind a button: https, and on
    /// one of `allowedHosts` or under github.com/nicojan.
    static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased() else { return false }
        if allowedHosts.contains(host) { return true }
        if host == "github.com" {
            let parts = url.path.split(separator: "/")
            return parts.first?.lowercased() == "nicojan"
        }
        return false
    }

    /// The message in `data`, or nil when there is none or it breaks a rule.
    /// One bad field drops the whole message: a half-shown message, or one
    /// with its button quietly gone, would say something it was not meant to.
    static func decode(_ data: Data) -> Announcement? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let message = try? decoder.decode(Announcement.self, from: data) else { return nil }
        return isValid(message) ? message : nil
    }

    static func isValid(_ message: Announcement) -> Bool {
        func fits(_ text: String, _ limit: Int) -> Bool {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && text.count <= limit
        }
        guard fits(message.id, maxIDLength),
              fits(message.title, maxTitleLength),
              fits(message.body, maxBodyLength) else { return false }
        if let link = message.link {
            guard fits(link.title, maxButtonTitleLength), isAllowed(link.url) else { return false }
        }
        if let share = message.share {
            guard fits(share.title, maxButtonTitleLength),
                  fits(share.text, maxShareTextLength),
                  isAllowed(share.url) else { return false }
        }
        return true
    }

    /// Whether this copy shows the message now: not turned off here, not put
    /// off until later than `now`, not expired, and this version inside its
    /// range.
    static func shouldShow(
        _ message: Announcement, appVersion: String, now: Date,
        dismissedIDs: [String], snoozedUntil: [String: Date]
    ) -> Bool {
        guard !dismissedIDs.contains(message.id) else { return false }
        if let until = snoozedUntil[message.id], now < until { return false }
        if let expires = message.expires, now >= expires { return false }
        if let min = message.minVersion,
           appVersion.compare(min, options: .numeric) == .orderedAscending { return false }
        if let max = message.maxVersion,
           appVersion.compare(max, options: .numeric) == .orderedDescending { return false }
        return true
    }

    /// Reads the message. Nil when there is none (the usual case: the file is
    /// absent and Pages answers 404), when the network is down, or when it
    /// breaks a rule. Sends no cookies and nothing about this Mac.
    static func fetch(from url: URL = feedURL) async -> Announcement? {
        let data: Data
        if url.isFileURL {
            #if DEBUG
            guard let local = try? Data(contentsOf: url) else { return nil }
            data = local
            #else
            return nil
            #endif
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 15
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.httpShouldSetCookies = false
            let session = URLSession(configuration: configuration)
            defer { session.finishTasksAndInvalidate() }
            guard let (body, response) = try? await session.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  body.count <= 16_384 else { return nil }
            data = body
        }
        return decode(data)
    }
}
