import CryptoKit
import Foundation

enum LicenseError: Error, Equatable {
    /// Not a `CHORUS1.<payload>.<signature>` token, or its payload is not the expected JSON.
    case malformed
    /// No trusted key signed this payload.
    case badSignature
    /// A newer token format than this build reads.
    case unsupportedVersion
    /// Signed, but names no feature this build knows.
    case noFeatures
    /// Signed, but its order is on the list of refunded orders.
    case refunded
}

/// A signed Chorus Plus license, checked offline against the keys this build
/// trusts. The format is in docs/internal/PLUS-LICENSE.md.
struct License: Equatable, Sendable, Identifiable {
    static let prefix = "CHORUS1"
    static let allFeatureID = "all"

    let features: Set<PremiumFeature>
    /// Bought as the bundle: covers every feature, including later ones.
    let coversAll: Bool
    /// The Polar order the license came from; shown so a buyer can quote it.
    let order: String?
    let issued: Date?
    /// The token as stored, with any whitespace taken out.
    let token: String

    var id: String { token }

    func covers(_ feature: PremiumFeature) -> Bool {
        coversAll || features.contains(feature)
    }

    private struct Payload: Decodable {
        let v: Int
        let features: [String]
        let order: String?
        let issued: String?
    }

    init(token raw: String, trustedKeys: [Curve25519.Signing.PublicKey]) throws {
        // Whitespace is never part of a token, so a token an email client broke
        // across lines reads the same once it is taken out.
        let token = String(raw.filter { !$0.isWhitespace })
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == Self.prefix,
              let payload = Data(base64URL: String(parts[1])), !payload.isEmpty,
              let signature = Data(base64URL: String(parts[2])), signature.count == 64
        else { throw LicenseError.malformed }

        guard trustedKeys.contains(where: { $0.isValidSignature(signature, for: payload) }) else {
            throw LicenseError.badSignature
        }
        // The version first: a later format may drop or rename the other
        // fields, and must still read as "update Chorus", not "not a license".
        try requireVersion1(payload)
        guard let decoded = try? JSONDecoder().decode(Payload.self, from: payload) else {
            throw LicenseError.malformed
        }

        let all = decoded.features.contains(Self.allFeatureID)
        let known = Set(decoded.features.compactMap(PremiumFeature.init(rawValue:)))
        guard all || !known.isEmpty else { throw LicenseError.noFeatures }

        self.features = known
        self.coversAll = all
        self.order = decoded.order
        self.issued = decoded.issued.flatMap { ISO8601DateFormatter().date(from: $0) }
        self.token = token
    }
}

/// The license Worker's signed list of refunded orders (`GET /chorus/revoked`).
/// A license whose order is on it stops granting anything. The format is in
/// docs/internal/PLUS-LICENSE.md.
struct RevocationList: Equatable, Sendable {
    static let prefix = "CHORUSREVOKED1"

    /// Order ids, lowercased.
    let orders: Set<String>
    let issued: Date
    let token: String

    private struct Payload: Decodable {
        let v: Int
        let kind: String
        let orders: [String]
        let issued: String
    }

    init(token raw: String, trustedKeys: [Curve25519.Signing.PublicKey]) throws {
        let token = String(raw.filter { !$0.isWhitespace })
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == Self.prefix,
              let payload = Data(base64URL: String(parts[1])), !payload.isEmpty,
              let signature = Data(base64URL: String(parts[2])), signature.count == 64
        else { throw LicenseError.malformed }
        guard trustedKeys.contains(where: { $0.isValidSignature(signature, for: payload) }) else {
            throw LicenseError.badSignature
        }
        try requireVersion1(payload)
        guard let decoded = try? JSONDecoder().decode(Payload.self, from: payload),
              decoded.kind == "revoked",
              let issued = ISO8601DateFormatter().date(from: decoded.issued)
        else { throw LicenseError.malformed }

        self.orders = Set(decoded.orders.map { $0.lowercased() }.filter { !$0.isEmpty })
        self.issued = issued
        self.token = token
    }

    func revokes(_ license: License) -> Bool {
        guard let order = license.order?.lowercased(), !order.isEmpty else { return false }
        return orders.contains(order)
    }

    /// The token in the Worker's reply, `{ "list": "<token>" }`.
    static func token(fromReply data: Data) -> String? {
        struct Reply: Decodable { let list: String }
        return (try? JSONDecoder().decode(Reply.self, from: data))?.list
    }
}

/// Throws `.unsupportedVersion` for a signed payload of another format and
/// `.malformed` for one with no numeric `v`. Reads nothing else, so a later
/// format that changes every other field still says which version it is.
private func requireVersion1(_ payload: Data) throws {
    struct Version: Decodable { let v: Int }
    guard let version = try? JSONDecoder().decode(Version.self, from: payload) else { throw LicenseError.malformed }
    guard version.v == 1 else { throw LicenseError.unsupportedVersion }
}

/// The public keys whose signatures make a license. The private halves live
/// only in the license Worker's secrets (release/license-worker).
enum PlusKeys {
    /// Signs licenses sold through polar.sh (licenses.nicojan.com). Release
    /// builds trust nothing else.
    static let productionPublicKeys: [String] = ["882IIg0S+pUIAWNPuXf8UafWtxwHYoVCoHXiYcpFatw="]
    /// Signs licenses from Polar's sandbox (licenses-sandbox.nicojan.com).
    static let sandboxPublicKeys: [String] = ["E1Qs67OG6oT+ehbipCKwFeUBd3Lx5U4RRdmPQJDqLgw="]
    /// The unit-test key (seed of 32 bytes of 7). Public, so trusted by Debug builds only.
    static let testPublicKey = key("6kpsY+KcUgq+9VB7Ey7F+ZVHdq6+vnuSQh7qaRRG0iw=")!

    static var trusted: [Curve25519.Signing.PublicKey] {
        trusted(isDebug: PlusConfig.isDebugBuild)
    }

    static func trusted(isDebug: Bool) -> [Curve25519.Signing.PublicKey] {
        isDebug ? sandboxPublicKeys.compactMap(key) + [testPublicKey] : productionPublicKeys.compactMap(key)
    }

    private static func key(_ base64: String) -> Curve25519.Signing.PublicKey? {
        Data(base64Encoded: base64).flatMap { try? Curve25519.Signing.PublicKey(rawRepresentation: $0) }
    }
}

extension Data {
    /// Decodes unpadded base64url (RFC 4648 §5), the form licenses use. Nil
    /// for any character outside the alphabet, padding included.
    init?(base64URL string: String) {
        guard string.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        var base64 = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        self.init(base64Encoded: base64)
    }
}
