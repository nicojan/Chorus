import assert from "node:assert/strict";
import { test } from "node:test";
import worker from "../src/index.js";
import { captureLogs, makeEnv, paidOrder, signedWebhook } from "./helpers.mjs";

const hook = (env) => worker.fetch(signedWebhook(paidOrder()), env);
const buy = (env) => worker.fetch(new Request("https://licenses.test/chorus/buy/extensions"), env);
const rows = (env) => env.DB.raw.prepare("SELECT * FROM licenses").all();

const BROKEN = {
  "a map value holds REPLACE_WITH": { CHECKOUT_LINKS: { extensions: "https://REPLACE_WITH_PRODUCTION_CHECKOUT_LINK" } },
  "a map key holds REPLACE_WITH": { PRODUCTS: { REPLACE_WITH_PRODUCTION_PRODUCT_ID: "extensions" } },
  "PRODUCTS is empty": { PRODUCTS: {} },
  "BENEFITS is empty": { BENEFITS: {} },
  "CHECKOUT_LINKS is empty": { CHECKOUT_LINKS: {} },
  "PRODUCTS is missing": { PRODUCTS: undefined },
  "PRODUCTS is invalid JSON": { PRODUCTS: "{not json" },
  "organization id is not a UUID": { POLAR_ORGANIZATION_ID: "REPLACE_WITH_PRODUCTION_ORGANIZATION_ID" },
  "signing key is missing": { LICENSE_SIGNING_KEY: undefined },
  "signing key is not a 32-byte seed": { LICENSE_SIGNING_KEY: Buffer.alloc(8).toString("base64") },
  "activation scheme is missing": { ACTIVATE_SCHEME: undefined },
  "a PRODUCTS value is not a feature id": { PRODUCTS: { "prod-x-0000": "gold" } },
  "a BENEFITS value is not a feature id": { BENEFITS: { "benefit-x-0000": "Extensions" } },
  "a CHECKOUT_LINKS key is not a feature id": { CHECKOUT_LINKS: { gold: "https://polar.test/x" } },
  "RESTORE_LIMITER is not bound": { RESTORE_LIMITER: undefined },
  "FALLBACK_LIMITER is not bound": { FALLBACK_LIMITER: undefined },
  "RESTORE_GLOBAL_LIMITER is not bound": { RESTORE_GLOBAL_LIMITER: undefined },
  "a limiter binding has no limit()": { RESTORE_GLOBAL_LIMITER: {} },
  "webhook secret is missing": { POLAR_WEBHOOK_SECRET: undefined },
  "webhook secret is blank": { POLAR_WEBHOOK_SECRET: "  \n" },
  "webhook secret does not start with whsec_": { POLAR_WEBHOOK_SECRET: "polar_oat_nope" },
  "webhook secret has whitespace inside": { POLAR_WEBHOOK_SECRET: "whsec_ab cd" },
};

for (const [name, override] of Object.entries(BROKEN)) {
  test(`config: ${name} -> webhook 500 (so Polar retries), other routes 503, both logged`, async () => {
    const { env } = makeEnv(override);
    const logs = await captureLogs(async () => {
      assert.equal((await hook(env)).status, 500);
      assert.equal((await buy(env)).status, 503);
    });
    assert.ok(logs.some((l) => /config/i.test(l)), "the problem is logged");
    assert.equal(rows(env).length, 0, "nothing is signed on a broken config");
  });
}

test("config: logs name the problem but never a secret value", async () => {
  const { env } = makeEnv({ PRODUCTS: {} });
  const logs = await captureLogs(() => hook(env));
  const all = logs.join("\n");
  assert.ok(!all.includes(env.POLAR_WEBHOOK_SECRET));
  assert.ok(!all.includes(env.LICENSE_SIGNING_KEY));
});

test("config: maps given as JSON strings are accepted", async () => {
  const { env } = makeEnv();
  const stringy = { ...env, PRODUCTS: JSON.stringify(env.PRODUCTS), BENEFITS: JSON.stringify(env.BENEFITS), CHECKOUT_LINKS: JSON.stringify(env.CHECKOUT_LINKS) };
  assert.equal((await hook(stringy)).status, 200);
  assert.equal(rows(stringy).length, 1);
});

test("config: a good config passes", async () => {
  const { env } = makeEnv();
  assert.equal((await hook(env)).status, 200);
  assert.equal((await buy(env)).status, 302);
});

test("config: a webhook secret pasted with a trailing newline is trimmed and still verifies", async () => {
  const { env } = makeEnv();
  assert.equal((await hook({ ...env, POLAR_WEBHOOK_SECRET: `${env.POLAR_WEBHOOK_SECRET}\n` })).status, 200);
  assert.equal(rows(env).length, 1);
});

test("config: every feature id Plus ships is accepted in the maps", async () => {
  const { env } = makeEnv();
  const all = ["extensions", "customJavaScript", "everySpace", "macApps", "all"];
  const products = Object.fromEntries(all.map((f, i) => [`prod-${i}-aaaaaaaa`, f]));
  const links = Object.fromEntries(all.map((f) => [f, "https://polar.test/x"]));
  const res = await worker.fetch(new Request("https://licenses.test/chorus/buy/macApps"), { ...env, PRODUCTS: products, BENEFITS: products, CHECKOUT_LINKS: links });
  assert.equal(res.status, 302);
});
