// Runs the success page's script in a vm with a fake DOM and a virtual clock.
import assert from "node:assert/strict";
import { test } from "node:test";
import vm from "node:vm";
import { successPageScript } from "../src/success-page.js";

const ID = "00000001-0000-4000-8000-000000000000";
const SAMPLE_LICENSE = "CHORUS1.abc.def";

function runPage(fetchImpl, scheme = "chorus") {
  let now = 0;
  let nextId = 0;
  let timers = [];
  const elements = {};
  for (const name of ["waiting", "ready", "late", "token", "open", "copy"]) {
    elements[name] = { hidden: name === "ready" || name === "late", value: "", href: "#", textContent: "", select() {}, addEventListener() {} };
  }
  const element = (name) => elements[name];
  const sandbox = {
    document: { getElementById: element },
    window: { location: "" },
    navigator: {},
    fetch: fetchImpl,
    AbortController,
    encodeURIComponent,
    Promise,
    Date: { now: () => now },
    setTimeout(fn, ms) {
      const id = ++nextId;
      timers.push({ id, at: now + ms, fn });
      return id;
    },
    clearTimeout(id) {
      timers = timers.filter((t) => t.id !== id);
    },
  };
  new vm.Script(successPageScript(ID, scheme)).runInNewContext(sandbox);
  const settle = async () => {
    for (let i = 0; i < 20; i++) await Promise.resolve();
  };
  return {
    elements,
    sandbox,
    now: () => now,
    async advance(ms) {
      const target = now + ms;
      await settle();
      for (;;) {
        const due = timers.filter((t) => t.at <= target).sort((a, b) => a.at - b.at)[0];
        if (!due) break;
        timers = timers.filter((t) => t !== due);
        now = due.at;
        due.fn();
        await settle();
      }
      now = target;
      await settle();
    },
  };
}

const ok = (body) => ({ ok: true, json: async () => body });

test("page: a license found on the first poll opens the app and fills the textarea", async () => {
  const page = runPage(async () => ok({ license: SAMPLE_LICENSE }));
  await page.advance(100);
  assert.equal(page.elements.ready.hidden, false);
  assert.equal(page.elements.waiting.hidden, true);
  assert.equal(page.elements.token.value, SAMPLE_LICENSE);
  assert.equal(page.sandbox.window.location, `chorus://activate?license=${SAMPLE_LICENSE}`);
});

test("page: the sandbox scheme is used when given", async () => {
  const page = runPage(async () => ok({ license: SAMPLE_LICENSE }), "chorus-debug");
  await page.advance(100);
  assert.equal(page.sandbox.window.location, `chorus-debug://activate?license=${SAMPLE_LICENSE}`);
});

test("page: a poll that hangs forever still ends in the 'use Restore' message at 60 s", async () => {
  const page = runPage(() => new Promise(() => {})); // never settles, ignores abort
  await page.advance(59000);
  assert.equal(page.elements.late.hidden, true, "not yet");
  await page.advance(2000);
  assert.equal(page.elements.late.hidden, false);
  assert.equal(page.elements.waiting.hidden, true);
});

test("page: a poll that hangs is aborted after 8 s and the next poll still runs", async () => {
  const calls = [];
  const fetchImpl = (_url, init) => {
    calls.push(init);
    if (calls.length === 1) {
      return new Promise((_, reject) => init.signal.addEventListener("abort", () => reject(new Error("aborted"))));
    }
    return Promise.resolve(ok({ license: SAMPLE_LICENSE }));
  };
  const page = runPage(fetchImpl);
  await page.advance(7000);
  assert.equal(calls.length, 1, "still waiting on the first poll");
  await page.advance(4000);
  assert.ok(calls.length >= 2);
  assert.equal(page.elements.ready.hidden, false);
});

test("page: a late answer after the 60 s message does not flip the page back", async () => {
  let release;
  const page = runPage(() => new Promise((resolve) => { release = () => resolve(ok({ license: SAMPLE_LICENSE })); }));
  await page.advance(61000);
  release();
  await page.advance(100);
  assert.equal(page.elements.late.hidden, false);
  assert.equal(page.elements.ready.hidden, true);
});

test("page: it polls every 2 s while the license is not there, and adds fallback=1 only after 20 s", async () => {
  const urls = [];
  const page = runPage(async (url) => { urls.push(url); return { ok: false, json: async () => ({}) }; });
  await page.advance(19000);
  assert.ok(urls.length >= 9 && urls.length <= 11, `${urls.length} polls in 19 s`);
  assert.ok(urls.every((u) => !u.includes("fallback=1")));
  await page.advance(30000);
  assert.ok(urls.some((u) => u.includes("fallback=1")));
});

test("page: a plain poll is cut off at 8 s and a fallback=1 poll at 18 s, still inside the 60 s limit", async () => {
  const spans = [];
  let clock;
  const fetchImpl = (url, init) => {
    const span = { fallback: url.includes("fallback=1"), start: clock?.now() ?? 0, end: null };
    spans.push(span);
    return new Promise((_, reject) =>
      init.signal.addEventListener("abort", () => {
        span.end = clock.now();
        reject(new Error("aborted"));
      }),
    );
  };
  const page = runPage(fetchImpl);
  clock = page;
  await page.advance(61000);
  const plain = spans.filter((s) => !s.fallback && s.end !== null);
  const fallback = spans.filter((s) => s.fallback && s.end !== null);
  assert.ok(plain.length >= 2);
  assert.ok(fallback.length >= 1, "a fallback poll happened and finished");
  assert.ok(plain.every((s) => s.end - s.start === 8000), JSON.stringify(plain));
  assert.ok(fallback.every((s) => s.end - s.start === 18000), JSON.stringify(fallback));
  assert.equal(page.elements.late.hidden, false);
});
