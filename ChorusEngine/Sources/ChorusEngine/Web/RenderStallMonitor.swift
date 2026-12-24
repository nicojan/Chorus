import Foundation
import OSLog

/// Finds web content processes that can no longer draw.
///
/// On 2026-12-12 WebKit's GPU process stalled at 03:55, and four pages stayed
/// blank for over eight hours: their content processes kept running scripts but
/// every drawing command failed. The page's layout and scroll bars showed, with
/// nothing in them. Reload went to the same process and drew nothing, and the
/// stuck-page check on Reload passed, because the page still answered a script.
/// Loading the address fresh (Home) brought the page back.
///
/// Nothing public reports this state. WebKit logs it in the app's own process,
/// once every few seconds per stuck process:
///
///     WebContent[81030] RemoteGraphicsContextProxy::send - failed, name:…, error:FailedToAcquireBufferSpan
///
/// So the monitor reads the app's own log (`OSLogStore` scoped to this process
/// needs no entitlement) and names the processes that keep failing. A process
/// that fails for at least `minimumSpan` is taken as stuck: a GPU process that
/// is only busy, or one WebKit is restarting, clears within seconds.
///
/// Reading the log costs this process about 2 ms of CPU; `logd` spends about
/// 1.5 s answering, measured 2026-12-12. Run it off the main thread.
enum RenderStallMonitor {
    /// The text WebKit logs for a drawing command that could not be sent.
    static let failureMarker = "FailedToAcquireBufferSpan"

    /// How far back each check reads.
    static let window: TimeInterval = 180

    /// How long a process must keep failing before it is taken as stuck. The
    /// 2026-12-12 processes failed about every 10 s for eight hours.
    static let minimumSpan: TimeInterval = 30

    /// How many failures, at least, within the window.
    static let minimumFailures = 3

    /// How often the background check runs.
    static let interval: Duration = .seconds(120)

    /// One failed drawing command, from one content process.
    struct Failure: Equatable, Sendable {
        let date: Date
        let pid: Int32
    }

    /// The content process a WebKit log line names, as in `WebContent[81030]`.
    static func pid(inMessage message: String) -> Int32? {
        guard let open = message.range(of: "WebContent[") else { return nil }
        let digits = message[open.upperBound...].prefix { $0.isNumber }
        guard !digits.isEmpty,
              message[open.upperBound...].dropFirst(digits.count).first == "]",
              let pid = Int32(digits), pid > 0 else { return nil }
        return pid
    }

    /// The processes that kept failing to draw: at least `minimumFailures`
    /// failures in the last `window`, the first and last at least `minimumSpan`
    /// apart.
    static func stalledPIDs(_ failures: [Failure], now: Date) -> Set<Int32> {
        let recent = failures.filter { now.timeIntervalSince($0.date) <= window }
        let byPID = Dictionary(grouping: recent, by: \.pid)
        let stalled = byPID.compactMap { pid, list -> Int32? in
            guard list.count >= minimumFailures,
                  let first = list.map(\.date).min(),
                  let last = list.map(\.date).max(),
                  last.timeIntervalSince(first) >= minimumSpan else { return nil }
            return pid
        }
        return Set(stalled)
    }

    /// The drawing failures this process has logged since `date`. Empty when
    /// the log cannot be read. Blocks while `logd` answers, so never call it
    /// on the main thread.
    static func readFailures(since date: Date) -> [Failure] {
        do {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let predicate = NSPredicate(
                format: "subsystem == %@ AND composedMessage CONTAINS %@",
                "com.apple.WebKit", failureMarker
            )
            let entries = try store.getEntries(at: store.position(date: date), matching: predicate)
            return entries.compactMap { entry -> Failure? in
                guard entry.date >= date,
                      let pid = pid(inMessage: entry.composedMessage) else { return nil }
                return Failure(date: entry.date, pid: pid)
            }
        } catch {
            AppLogger.webView.error("Could not read the log for stalled pages: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// The processes stuck right now, read from the log.
    static func currentlyStalledPIDs() async -> Set<Int32> {
        let now = Date()
        let failures = await Task.detached(priority: .utility) {
            readFailures(since: now.addingTimeInterval(-window))
        }.value
        return stalledPIDs(failures, now: Date())
    }
}
