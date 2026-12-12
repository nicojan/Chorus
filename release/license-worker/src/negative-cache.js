// Remembers, for 60 seconds, a checkout Polar said is unknown or not paid, so a
// buyer's page (or someone guessing ids) cannot make the Worker ask Polar twice.
// Uses the Workers Cache API; where it does not exist (Node tests) it does nothing.

const MISS_SECONDS = 60;
const cacheKey = (checkoutId) => new Request(`https://negative-cache.invalid/fallback/${checkoutId}`);
const store = () => globalThis.caches?.default ?? null;

export async function isKnownMiss(checkoutId) {
  try {
    const hit = await store()?.match(cacheKey(checkoutId));
    return hit !== undefined && hit !== null;
  } catch {
    return false;
  }
}

export async function rememberMiss(checkoutId) {
  try {
    await store()?.put(cacheKey(checkoutId), new Response("miss", { headers: { "cache-control": `max-age=${MISS_SECONDS}` } }));
  } catch {
    // a cache failure only costs one more Polar call
  }
}
