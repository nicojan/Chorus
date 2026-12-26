import Foundation

/// Reads `chorus://activate?license=<token>`, the link the license Worker's
/// success page opens after a purchase.
enum PlusActivation {
    /// `chorus`, or `chorus-debug` in Debug builds, so a sandbox license
    /// never reaches the installed release copy.
    static var scheme: String {
        #if DEBUG
        "chorus-debug"
        #else
        "chorus"
        #endif
    }
    static let host = "activate"

    static func licenseToken(from url: URL) -> String? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == host,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let token = items.first(where: { $0.name == "license" })?.value,
              !token.isEmpty
        else { return nil }
        return token
    }
}
