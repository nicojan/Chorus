import assert from "node:assert/strict";
import { test } from "node:test";
import worker from "../src/index.js";
import { captureLogs, makeEnv, recordingLimiter } from "./helpers.mjs";

const ping = (env) => worker.fetch(new Request("https://licenses.test/chorus/buy/extensions"), env);

test("a missing limiter binding is a config error: 503 and a log line naming it", async () => {
  for (const name of ["RESTORE_LIMITER", "FALLBACK_LIMITER", "RESTORE_GLOBAL_LIMITER"]) {
    const { env } = makeEnv({ [name]: undefined });
    const logs = await captureLogs(async () => assert.equal((await ping(env)).status, 503, name));
    assert.ok(logs.some((l) => l.includes(name)), `${name} is named in the log`);
  }
});

test("bound limiters do not block a request that does not use them", async () => {
  const { env } = makeEnv({ RESTORE_LIMITER: recordingLimiter(false) });
  assert.equal((await ping(env)).status, 302);
});
