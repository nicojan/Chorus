// Standard Webhooks verification for Polar (https://www.standardwebhooks.com).
// Headers: webhook-id, webhook-timestamp, webhook-signature ("v1,<base64>", maybe
// several separated by spaces). Signed content: `${id}.${timestamp}.${body}`.

import { b64Decode } from "./token.js";

export const TOLERANCE_SECONDS = 300;
const SECRET_PREFIX = "whsec_";

// Polar signs with one of two keys, depending on when the secret was created:
// the Standard Webhooks key (the part after whsec_, base64-decoded) or the legacy
// key (the UTF-8 bytes of the whole whsec_ string). Accept a match on either.
function candidateKeys(secret) {
  const keys = [new TextEncoder().encode(secret)];
  if (secret.startsWith(SECRET_PREFIX)) {
    try {
      keys.unshift(b64Decode(secret.slice(SECRET_PREFIX.length)));
    } catch {
      // not base64: only the legacy key applies
    }
  }
  return keys;
}

function signatureBytes(header) {
  return header
    .split(" ")
    .map((part) => part.split(","))
    .filter(([version, value]) => version === "v1" && value)
    .flatMap(([, value]) => {
      try {
        return [b64Decode(value)];
      } catch {
        return [];
      }
    });
}

export async function verifyWebhook({ secret, headers, body, nowMs = Date.now() }) {
  const id = headers.get("webhook-id");
  const timestamp = headers.get("webhook-timestamp");
  const signatureHeader = headers.get("webhook-signature");
  if (!secret || !id || !timestamp || !signatureHeader) return false;
  if (!/^\d{1,12}$/.test(timestamp)) return false;
  if (Math.abs(nowMs / 1000 - Number(timestamp)) > TOLERANCE_SECONDS) return false;

  const signatures = signatureBytes(signatureHeader);
  if (signatures.length === 0) return false;

  const data = new TextEncoder().encode(`${id}.${timestamp}.${body}`);
  for (const keyBytes of candidateKeys(secret)) {
    const key = await crypto.subtle.importKey(
      "raw",
      keyBytes,
      { name: "HMAC", hash: "SHA-256" },
      false,
      ["verify"],
    );
    for (const signature of signatures) {
      // subtle.verify compares in constant time.
      if (await crypto.subtle.verify("HMAC", key, signature, data)) return true;
    }
  }
  return false;
}
