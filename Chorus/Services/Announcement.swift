import ChorusEngine
import Foundation
import OSLog

/// A message for everyone running Chorus, shown at launch.
///
/// Published as `docs/announcement.json`, which GitHub Pages serves next to the
/// appcast. Add the file to broadcast, delete it to stop. Later brings a
/// message back after `snoozeInterval`; Don't Show Again ends it on this Mac
/// for good. Both go by `id`, so a new message needs a new id. See
/// `release/ANNOUNCEMENTS.md` for the format and how to send one.
///
/// The text is shown as plain text, never as HTML or Markdown, and a link may
/// only go to nicojan.com or to the Chorus repository on GitHub. So someone
/// who tampered with the file on its way, or who could change it but not the
/// sites it may link to, could show words but could not send anyone to their
/// own site. Someone who can publish on nicojan.com or push to the Chorus
/// repository is past this guard: GitHub Pages serves this file from that
/// same repository.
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

    /// The hosts a link or share address may point to anywhere on.
    /// nicojan.github.io is left out on purpose: it serves every file in the
    /// Chorus repository's docs folder, and a page added there could send
    /// people anywhere.
    static let allowedHosts: Set<String> = ["nicojan.com", "www.nicojan.com"]

    /// The one place on github.com a link may point to.
    static let gitHubRepoPath = ["nicojan", "chorus"]

    /// Whether `url` is one Chorus will put behind a button: https, on one of
    /// `allowedHosts` or inside the Chorus repository on github.com, with no
    /// `.` or `..` step in its path. A browser resolves those, so
    /// github.com/nicojan/Chorus/../../elsewhere lands outside the repository.
    static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased() else { return false }
        // The path as written and as decoded: %2e%2e is .. once decoded, and
        // %2f is a slash that would hide one.
        let raw = url.absoluteString.lowercased()
        guard !raw.contains("%2e"), !raw.contains("%2f"), !raw.contains("%5c"), !raw.contains("\\") else { return false }
        let segments = url.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !segments.contains("."), !segments.contains("..") else { return false }
        if allowedHosts.contains(host) { return true }
        if host == "github.com" {
            let parts = segments.filter { !$0.isEmpty }.map { $0.lowercased() }
            return parts.starts(with: gitHubRepoPath)
        }
        return false
    }

    /// The message in `data`, or nil when there is none or it breaks a rule.
    /// One bad field drops the whole message: a half-shown message, or one
    /// with its button quietly gone, would say something it was not meant to.
    static func decode(_ data: Data) -> Announcement? {
        let decoder = JSONDecoder()
        // With or without fractional seconds: JavaScript's toISOString()
        // writes 2027-03-01T00:00:00.000Z, which plain .iso8601 refuses.
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let plain = ISO8601DateFormatter()
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = plain.date(from: text) ?? fractional.date(from: text) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not an ISO 8601 time: \(text)"))
        }
        let message: Announcement
        do {
            message = try decoder.decode(Announcement.self, from: data)
        } catch {
            AppLogger.general.notice("Announcement dropped: the file does not parse (\(String(describing: error), privacy: .public))")
            return nil
        }
        guard isValid(message) else {
            AppLogger.general.notice("Announcement \(message.id, privacy: .public) dropped: a field breaks a rule (length, or a link Chorus does not allow)")
            return nil
        }
        return message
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

    /// The most the file may be. Reading stops past it.
    static let maxFileSize = 16_384

    /// Reads the message. Nil when there is none (the usual case: the file is
    /// absent and Pages answers 404), when the network is down, or when it
    /// breaks a rule. Sends no cookies, and a user agent of plain "Chorus" in
    /// place of the system's, which names the app's build and the macOS
    /// version. GitHub still sees the Mac's IP address, as for any request.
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
            configuration.httpCookieAcceptPolicy = .never
            configuration.httpAdditionalHeaders = ["User-Agent": "Chorus"]
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            guard let (bytes, response) = try? await session.bytes(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  response.expectedContentLength <= Int64(maxFileSize) else { return nil }
            // Stop reading past the limit, whatever the server said the size was.
            var body = Data()
            do {
                for try await byte in bytes {
                    body.append(byte)
                    if body.count > maxFileSize { return nil }
                }
            } catch {
                return nil
            }
            data = body
        }
        return decode(data)
    }
}
