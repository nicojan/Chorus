// Prints a fresh Ed25519 key pair to stdout. Writes no files.
//   seed        -> `wrangler secret put LICENSE_SIGNING_KEY`
//   public key  -> the app (32 raw bytes, base64)
// Run it once per environment: production and sandbox use separate pairs.
import { generateKeyPairSync } from "node:crypto";

const { privateKey, publicKey } = generateKeyPairSync("ed25519");
const seed = Buffer.from(privateKey.export({ format: "jwk" }).d, "base64url");
const raw = Buffer.from(publicKey.export({ format: "jwk" }).x, "base64url");

console.log(`LICENSE_SIGNING_KEY (secret, 32-byte seed, base64): ${seed.toString("base64")}`);
console.log(`Public key for the app (32 raw bytes, base64):      ${raw.toString("base64")}`);
