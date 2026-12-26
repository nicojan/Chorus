// License tokens: CHORUS1.<base64url payload>.<base64url Ed25519 signature>.
// The format is defined in docs/internal/PLUS-LICENSE.md; change both together.

export const TOKEN_PREFIX = "CHORUS1";

// Feature ids a license may carry (docs/internal/PLUS-LICENSE.md).
export const FEATURES = ["extensions", "customJavaScript", "everySpace", "macApps", "all"];

// PKCS#8 wrapper for a raw Ed25519 seed. WebCrypto imports a private key as
// pkcs8 or jwk, never raw, so the 32-byte seed goes behind this fixed header.
const PKCS8_ED25519_PREFIX = Uint8Array.from([
  0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x04, 0x22, 0x04, 0x20,
]);
const SEED_BYTES = 32;

export function b64urlEncode(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
}

// Decodes standard base64. Throws on anything else.
export function b64Decode(text) {
  if (typeof text !== "string" || !/^[A-Za-z0-9+/]*={0,2}$/.test(text)) {
    throw new Error("not base64");
  }
  return Uint8Array.from(atob(text), (c) => c.charCodeAt(0));
}

export async function importSigningKey(seedBase64) {
  const seed = b64Decode(seedBase64 ?? "");
  if (seed.length !== SEED_BYTES) throw new Error("signing seed must be 32 bytes");
  const pkcs8 = new Uint8Array(PKCS8_ED25519_PREFIX.length + SEED_BYTES);
  pkcs8.set(PKCS8_ED25519_PREFIX);
  pkcs8.set(seed, PKCS8_ED25519_PREFIX.length);
  return crypto.subtle.importKey("pkcs8", pkcs8, { name: "Ed25519" }, false, ["sign"]);
}

// RFC 3339 UTC to the second. The app's ISO8601DateFormatter rejects fractions.
export function formatIssued(date) {
  return date.toISOString().replace(/\.\d{3}Z$/, "Z");
}

export async function signLicense(seedBase64, { features, order, issued }) {
  const key = await importSigningKey(seedBase64);
  const payload = new TextEncoder().encode(JSON.stringify({ v: 1, features, order, issued }));
  const signature = new Uint8Array(await crypto.subtle.sign({ name: "Ed25519" }, key, payload));
  return `${TOKEN_PREFIX}.${b64urlEncode(payload)}.${b64urlEncode(signature)}`;
}

// The list of refunded orders: CHORUSREVOKED1.<payload>.<signature>, signed with
// the license key. Its prefix and its payload ("kind", no "features") both keep
// it from passing for a license, and a license from passing for it.
export const REVOKED_PREFIX = "CHORUSREVOKED1";

export async function signRevocations(seedBase64, { orders, issued }) {
  const key = await importSigningKey(seedBase64);
  const payload = new TextEncoder().encode(JSON.stringify({ v: 1, kind: "revoked", orders, issued }));
  const signature = new Uint8Array(await crypto.subtle.sign({ name: "Ed25519" }, key, payload));
  return `${REVOKED_PREFIX}.${b64urlEncode(payload)}.${b64urlEncode(signature)}`;
}
