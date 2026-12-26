import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { test } from "node:test";
import { b64urlEncode, formatIssued, signLicense } from "../src/token.js";
import { newKeyPair, verifyToken } from "./helpers.mjs";

test("a signed token has the CHORUS1.payload.signature shape and verifies against the raw public key", async () => {
  const { seedBase64, publicRaw } = newKeyPair();
  assert.equal(publicRaw.length, 32, "the app reads 32 raw bytes");
  const token = await signLicense(seedBase64, { features: ["extensions"], order: "order-1", issued: "2026-12-06T18:00:00Z" });
  const parts = token.split(".");
  assert.equal(parts.length, 3);
  assert.equal(parts[0], "CHORUS1");
  assert.match(token, /^CHORUS1\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/, "base64url, no padding");
  assert.equal(Buffer.from(parts[2], "base64url").length, 64);
  assert.deepEqual(await verifyToken(token, publicRaw), {
    v: 1,
    features: ["extensions"],
    order: "order-1",
    issued: "2026-12-06T18:00:00Z",
  });
});

test("a signature does not verify under another key or after the payload changes", async () => {
  const a = newKeyPair();
  const b = newKeyPair();
  const token = await signLicense(a.seedBase64, { features: ["extensions"], order: "o", issued: "2026-12-06T18:00:00Z" });
  assert.equal(await verifyToken(token, b.publicRaw), null);
  const [p, payload, sig] = token.split(".");
  const forged = b64urlEncode(Buffer.from(JSON.stringify({ v: 1, features: ["all"], order: "o", issued: "2026-12-06T18:00:00Z" })));
  assert.notEqual(forged, payload);
  assert.equal(await verifyToken(`${p}.${forged}.${sig}`, a.publicRaw), null);
});

test("a seed that is not 32 bytes is refused", async () => {
  await assert.rejects(signLicense(Buffer.alloc(16).toString("base64"), { features: ["all"], order: "o", issued: "x" }));
  await assert.rejects(signLicense("not base64!", { features: ["all"], order: "o", issued: "x" }));
});

test("issued timestamps carry no fractional seconds", () => {
  assert.equal(formatIssued(new Date("2026-12-06T18:00:00.123Z")), "2026-12-06T18:00:00Z");
});

test("scripts/keygen.mjs prints a seed the Worker signs with and the matching public key", async () => {
  const out = execFileSync("node", [new URL("../scripts/keygen.mjs", import.meta.url).pathname], { encoding: "utf8" });
  const [seedLine, publicLine] = out.trim().split("\n");
  const seed = seedLine.split(": ").at(-1);
  const publicKey = Buffer.from(publicLine.split(": ").at(-1), "base64");
  assert.equal(Buffer.from(seed, "base64").length, 32);
  assert.equal(publicKey.length, 32);
  const token = await signLicense(seed, { features: ["all"], order: "o", issued: "2026-12-06T18:00:00Z" });
  assert.ok(await verifyToken(token, publicKey));
});

// Shared with the Swift tests. Ed25519 is deterministic, so the token is fixed.
const FIXTURE_SEED = Buffer.alloc(32, 7).toString("base64");
const FIXTURE_PAYLOAD = '{"v":1,"features":["extensions"],"order":"ord_fixture","issued":"2026-12-06T18:00:00Z"}';
const FIXTURE_TOKEN =
  "CHORUS1.eyJ2IjoxLCJmZWF0dXJlcyI6WyJleHRlbnNpb25zIl0sIm9yZGVyIjoib3JkX2ZpeHR1cmUiLCJpc3N1ZWQiOiIyMDI2LTEyLTA2VDE4OjAwOjAwWiJ9.mlQXR8hQsxEZJ3CIwK4yxoGA3lJZF_p-10574xzJqKH8rfUO6dl5-90QoorlH4ZLP_MVeWNrklVl3JLos8wDCg";
const FIXTURE_PUBLIC_KEY = "6kpsY+KcUgq+9VB7Ey7F+ZVHdq6+vnuSQh7qaRRG0iw=";

test("fixture: the seed of 32 bytes of 7 signs the fixed payload to one exact token", async () => {
  const token = await signLicense(FIXTURE_SEED, { features: ["extensions"], order: "ord_fixture", issued: "2026-12-06T18:00:00Z" });
  assert.equal(Buffer.from(token.split(".")[1], "base64url").toString("utf8"), FIXTURE_PAYLOAD, "exact payload bytes, no spaces");
  assert.equal(token, FIXTURE_TOKEN);
});

test("fixture: the token verifies against the fixture public key", async () => {
  assert.ok(await verifyToken(FIXTURE_TOKEN, Buffer.from(FIXTURE_PUBLIC_KEY, "base64")));
});

// Shared with the Swift tests (PlusTests.revocationFixture).
const REVOKED_FIXTURE =
  "CHORUSREVOKED1.eyJ2IjoxLCJraW5kIjoicmV2b2tlZCIsIm9yZGVycyI6WyJvcmRfZml4dHVyZSJdLCJpc3N1ZWQiOiIyMDI2LTEyLTA2VDE4OjAwOjAwWiJ9.XGqZb8sCAakaBaWxiQ5aX8MVh0lSSXzkMOUJdy8cnNiRjDNA4AUk36JaX1bceQ6lT_wPtk8nayz4bDZLOwNuAg";

test("fixture: the test seed signs the fixed revocation list to one exact token", async () => {
  const { signRevocations } = await import("../src/token.js");
  assert.equal(await signRevocations(FIXTURE_SEED, { orders: ["ord_fixture"], issued: "2026-12-06T18:00:00Z" }), REVOKED_FIXTURE);
});
