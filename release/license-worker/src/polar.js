// The Polar calls the Worker makes. Every call pins the API version and has a
// timeout. None logs or returns a license key. A timeout is an error, never a miss.

export const POLAR_VERSION = "2027-01";
export const POLAR_TIMEOUT_MS = 8000;

const baseHeaders = { accept: "application/json", "Polar-Version": POLAR_VERSION };

async function readJson(response) {
  try {
    return await response.json();
  } catch {
    return null;
  }
}

function logFailure(what, error) {
  console.error(`polar ${what}: ${error?.name === "TimeoutError" ? "timed out" : "network error"}`);
}

// Statuses other than 200 are logged, 404 excepted when the caller expects it.
function logStatus(what, status, expected404) {
  if (status !== 200 && !(expected404 && status === 404)) console.error(`polar ${what} answered HTTP ${status}`);
}

async function polarFetch(what, url, init) {
  try {
    const response = await fetch(url, { ...init, signal: AbortSignal.timeout(POLAR_TIMEOUT_MS) });
    return { response };
  } catch (error) {
    logFailure(what, error);
    return { failed: true };
  }
}

// POST /v1/customer-portal/license-keys/validate. Public: no token.
// { found: false } for a key Polar does not know (404), { error: true } when
// Polar fails or rejects our request (including 422), else { found: true, data }.
export async function validateLicenseKey(env, key) {
  const { response, failed } = await polarFetch("validate", `${env.POLAR_API_BASE}/v1/customer-portal/license-keys/validate`, {
    method: "POST",
    headers: { ...baseHeaders, "content-type": "application/json" },
    body: JSON.stringify({ key, organization_id: env.POLAR_ORGANIZATION_ID }),
  });
  if (failed) return { error: true };
  logStatus("validate", response.status, true);
  if (response.status === 404) return { found: false };
  if (response.status !== 200) return { error: true };
  const data = await readJson(response);
  return data ? { found: true, data } : { error: true };
}

const authorized = (env) => ({ ...baseHeaders, authorization: `Bearer ${env.POLAR_ACCESS_TOKEN}` });

// GET /v1/checkouts/{id}. Needs POLAR_ACCESS_TOKEN (checkouts:read).
// { missing: true } for an unknown checkout (404), { error: true } on any other
// failure, else { checkout: { status, productId, organizationId, customerId } }.
export async function getCheckout(env, checkoutId) {
  const { response, failed } = await polarFetch("checkout", `${env.POLAR_API_BASE}/v1/checkouts/${encodeURIComponent(checkoutId)}`, {
    headers: authorized(env),
  });
  if (failed) return { error: true };
  logStatus("checkout", response.status, true);
  if (response.status === 404) return { missing: true };
  if (response.status !== 200) return { error: true };
  const data = await readJson(response);
  if (!data) return { error: true };
  return {
    checkout: {
      status: data.status,
      productId: data.product_id ?? data.product?.id ?? null,
      organizationId: data.organization_id ?? null,
      customerId: data.customer_id ?? null,
    },
  };
}

// GET /v1/orders/?checkout_id=... Needs orders:read.
// { order: { id, status } } or { order: null } when Polar has no order for the
// checkout yet, or lists one that does not belong to it; { error: true } on any failure.
export async function getOrderForCheckout(env, checkoutId) {
  const url = `${env.POLAR_API_BASE}/v1/orders/?checkout_id=${encodeURIComponent(checkoutId)}&limit=1`;
  const { response, failed } = await polarFetch("orders", url, { headers: authorized(env) });
  if (failed) return { error: true };
  logStatus("orders", response.status, false);
  if (response.status !== 200) return { error: true };
  const data = await readJson(response);
  if (!data) return { error: true };
  const item = Array.isArray(data.items) ? data.items[0] : undefined;
  if (!item) return { order: null };
  // Trust the order only if it names this checkout: the filter is Polar's, the check is ours.
  const belongs = typeof item.id === "string" && typeof item.checkout_id === "string" && item.checkout_id.toLowerCase() === checkoutId.toLowerCase();
  if (!belongs) {
    console.error("polar orders: the first order listed does not belong to this checkout; ignoring it");
    return { order: null };
  }
  return { order: { id: item.id, status: item.status } };
}
