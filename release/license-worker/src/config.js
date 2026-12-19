// Checks the Worker's configuration on every request. A placeholder left in
// wrangler.toml, an empty map or a missing secret must fail loudly instead of
// quietly issuing nothing or signing with the wrong key.

import { FEATURES, b64Decode } from "./token.js";

const UUID = /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/;
const SCHEME = /^[a-z][a-z0-9+.-]{0,31}$/;
const PLACEHOLDER = "REPLACE_WITH";
const LIMITERS = ["RESTORE_LIMITER", "FALLBACK_LIMITER", "RESTORE_GLOBAL_LIMITER"];
const WEBHOOK_SECRET = /^whsec_\S+$/;

export const isUuid = (value) => typeof value === "string" && UUID.test(value);

// A map var arrives as an object from [vars.X] tables, or as a JSON string.
// Returns null when it is neither (including a string that is not valid JSON).
function parseMap(value) {
  if (typeof value === "string") {
    try {
      value = JSON.parse(value);
    } catch {
      return null;
    }
  }
  return value && typeof value === "object" && !Array.isArray(value) ? value : null;
}

// featureSide says which side of the map holds the feature ids: values for
// PRODUCTS and BENEFITS (id -> feature), keys for CHECKOUT_LINKS (feature -> link).
function mapProblems(name, value, featureSide) {
  const map = parseMap(value);
  if (!map) return [`${name} is missing or not a JSON object`];
  const entries = Object.entries(map);
  if (entries.length === 0) return [`${name} is empty`];
  const problems = [];
  if (entries.some(([k, v]) => k.includes(PLACEHOLDER) || String(v).includes(PLACEHOLDER))) {
    problems.push(`${name} still holds a ${PLACEHOLDER} placeholder`);
  }
  const features = entries.map(([k, v]) => (featureSide === "keys" ? k : v));
  if (features.some((f) => !FEATURES.includes(f))) problems.push(`${name} names a feature id that Plus does not have`);
  return problems;
}

function webhookSecretProblem(secret) {
  if (secret === "") return ["POLAR_WEBHOOK_SECRET is not set"];
  return WEBHOOK_SECRET.test(secret) ? [] : ["POLAR_WEBHOOK_SECRET is malformed (expected whsec_...)"];
}

const limiterProblems = (env) =>
  LIMITERS.filter((name) => typeof env[name]?.limit !== "function").map((name) => `${name} is not bound`);

function signingKeyProblem(seed) {
  if (typeof seed !== "string" || seed === "") return ["LICENSE_SIGNING_KEY is not set"];
  try {
    return b64Decode(seed).length === 32 ? [] : ["LICENSE_SIGNING_KEY is not a 32-byte seed"];
  } catch {
    return ["LICENSE_SIGNING_KEY is not base64"];
  }
}

// Returns { ok: true, products, benefits, checkoutLinks } or { ok: false, problems }.
// Problems name the setting, never its value.
export function loadConfig(env) {
  const webhookSecret = typeof env.POLAR_WEBHOOK_SECRET === "string" ? env.POLAR_WEBHOOK_SECRET.trim() : "";
  const problems = [
    ...mapProblems("PRODUCTS", env.PRODUCTS, "values"),
    ...mapProblems("BENEFITS", env.BENEFITS, "values"),
    ...mapProblems("CHECKOUT_LINKS", env.CHECKOUT_LINKS, "keys"),
    ...webhookSecretProblem(webhookSecret),
    ...limiterProblems(env),
    ...signingKeyProblem(env.LICENSE_SIGNING_KEY),
    ...(isUuid(env.POLAR_ORGANIZATION_ID) ? [] : ["POLAR_ORGANIZATION_ID is not a UUID"]),
    ...(typeof env.POLAR_API_BASE === "string" && env.POLAR_API_BASE.startsWith("https://") ? [] : ["POLAR_API_BASE is not an https URL"]),
    ...(typeof env.ACTIVATE_SCHEME === "string" && SCHEME.test(env.ACTIVATE_SCHEME) ? [] : ["ACTIVATE_SCHEME is missing or malformed"]),
  ];
  if (problems.length > 0) return { ok: false, problems };
  return {
    ok: true,
    products: parseMap(env.PRODUCTS),
    benefits: parseMap(env.BENEFITS),
    checkoutLinks: parseMap(env.CHECKOUT_LINKS),
    activateScheme: env.ACTIVATE_SCHEME,
    webhookSecret,
  };
}
