import { createHmac, generateKeyPairSync } from "node:crypto";
import { readFileSync, readdirSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";

export const PRODUCT_EXT = "prod-extensions-0000";
export const PRODUCT_ALL = "prod-all-0000000000";
export const BENEFIT_EXT = "benefit-extensions-00";
export const BENEFIT_ALL = "benefit-all-00000000";
export const ORG_ID = "e8ccaff2-e51c-402f-947a-1251f752f94d";
export const WEBHOOK_SECRET = `whsec_${Buffer.from("a-test-webhook-key-0123456789ab").toString("base64")}`;

export function newKeyPair() {
  const { privateKey, publicKey } = generateKeyPairSync("ed25519");
  const seed = Buffer.from(privateKey.export({ format: "jwk" }).d, "base64url");
  const raw = Buffer.from(publicKey.export({ format: "jwk" }).x, "base64url");
  return { seedBase64: seed.toString("base64"), publicRaw: raw };
}

// Verifies a token the way the app will: 32 raw public-key bytes, Ed25519.
export async function verifyToken(token, publicRaw, expectedPrefix = "CHORUS1") {
  const [prefix, payload, signature, extra] = token.split(".");
  if (prefix !== expectedPrefix || extra !== undefined) return null;
  const key = await crypto.subtle.importKey("raw", publicRaw, { name: "Ed25519" }, false, ["verify"]);
  const payloadBytes = Buffer.from(payload, "base64url");
  const ok = await crypto.subtle.verify({ name: "Ed25519" }, key, Buffer.from(signature, "base64url"), payloadBytes);
  return ok ? JSON.parse(payloadBytes.toString("utf8")) : null;
}

// A D1 stand-in on node:sqlite that runs the real migration file.
export function fakeD1() {
  const db = new DatabaseSync(":memory:");
  const dir = new URL("../migrations/", import.meta.url);
  for (const file of readdirSync(dir).filter((f) => f.endsWith(".sql")).sort()) {
    db.exec(readFileSync(new URL(file, dir), "utf8"));
  }
  return {
    raw: db,
    prepare(sql) {
      const statement = db.prepare(sql);
      return {
        bind: (...args) => ({
          run: async () => ({ meta: { changes: statement.run(...args).changes } }),
          first: async () => statement.get(...args) ?? null,
          all: async () => ({ results: statement.all(...args) }),
        }),
        all: async () => ({ results: statement.all() }),
      };
    },
  };
}

export function fakeLimiter(limit) {
  const counts = new Map();
  return {
    async limit({ key }) {
      const n = (counts.get(key) ?? 0) + 1;
      counts.set(key, n);
      return { success: n <= limit };
    },
  };
}

export function makeEnv(overrides = {}) {
  const keys = newKeyPair();
  return {
    keys,
    env: {
      DB: fakeD1(),
      RESTORE_LIMITER: fakeLimiter(10),
      FALLBACK_LIMITER: fakeLimiter(30),
      RESTORE_GLOBAL_LIMITER: fakeLimiter(1000),
      ACTIVATE_SCHEME: "chorus",
      LICENSE_SIGNING_KEY: keys.seedBase64,
      POLAR_WEBHOOK_SECRET: WEBHOOK_SECRET,
      POLAR_ACCESS_TOKEN: "polar_oat_test",
      POLAR_API_BASE: "https://polar.test",
      POLAR_ORGANIZATION_ID: ORG_ID,
      PRODUCTS: { [PRODUCT_EXT]: "extensions", [PRODUCT_ALL]: "all" },
      BENEFITS: { [BENEFIT_EXT]: "extensions", [BENEFIT_ALL]: "all" },
      CHECKOUT_LINKS: { extensions: "https://polar.test/checkout/ext", all: "https://polar.test/checkout/all" },
      ...overrides,
    },
  };
}

export function webhookKey(secret, form) {
  return form === "legacy" ? Buffer.from(secret, "utf8") : Buffer.from(secret.slice(6), "base64");
}

export function signedWebhook(body, { secret = WEBHOOK_SECRET, form = "standard", id = "msg_1", ts = Math.floor(Date.now() / 1000) } = {}) {
  const sig = createHmac("sha256", webhookKey(secret, form)).update(`${id}.${ts}.${body}`).digest("base64");
  return new Request("https://licenses.test/polar/webhook", {
    method: "POST",
    body,
    headers: { "webhook-id": id, "webhook-timestamp": String(ts), "webhook-signature": `v1,${sig}` },
  });
}

export const orderEvent = (type, data) => JSON.stringify({ type, timestamp: "2026-12-06T18:00:00Z", data });

export function paidOrder(overrides = {}) {
  return orderEvent("order.paid", {
    id: "order-0001",
    customer_id: "992fae2a-2a17-4b7a-8d9e-e287cf90131b",
    checkout_id: "00000001-0000-4000-8000-000000000000",
    product_id: PRODUCT_EXT,
    status: "paid",
    paid: true,
    ...overrides,
  });
}

// Swap global fetch for one test; always restore.
export async function withFetch(handler, run) {
  const original = globalThis.fetch;
  const calls = [];
  globalThis.fetch = async (url, init) => {
    calls.push({ url: String(url), init });
    return handler(String(url), init);
  };
  try {
    return await run(calls);
  } finally {
    globalThis.fetch = original;
  }
}

// A limiter that records every key it is asked about.
export function recordingLimiter(allow = true) {
  const keys = [];
  return { keys, async limit({ key }) { keys.push(key); return { success: allow }; } };
}

// Stand-in for the Workers Cache API (absent in Node). Keyed by URL.
export async function withCache(run) {
  const store = new Map();
  const original = globalThis.caches;
  globalThis.caches = {
    default: {
      async match(req) { return store.get(typeof req === "string" ? req : req.url)?.clone(); },
      async put(req, res) { store.set(typeof req === "string" ? req : req.url, res); },
    },
  };
  try {
    return await run(store);
  } finally {
    if (original === undefined) delete globalThis.caches;
    else globalThis.caches = original;
  }
}

// Capture console.log/error for the length of one run.
export async function captureLogs(run) {
  const originals = { log: console.log, error: console.error, warn: console.warn };
  const lines = [];
  console.log = console.error = console.warn = (...a) => lines.push(a.join(" "));
  try {
    await run(lines);
  } finally {
    Object.assign(console, originals);
  }
  return lines;
}

export const jsonResponse = (body, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
