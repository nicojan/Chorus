// Rate limiting through the Workers Rate Limiting bindings.

// An IPv6 client can rotate through its whole /64, so key on the /64.
// IPv4 and anything unparseable are used as they are.
export function clientKey(address) {
  if (!address) return "unknown";
  if (!address.includes(":")) return address;
  const bare = address.split("%")[0].toLowerCase();
  if (bare.includes(".")) return bare; // IPv4-mapped
  const [head, tail] = bare.split("::");
  const front = head ? head.split(":") : [];
  const back = tail ? tail.split(":") : [];
  const groups = tail === undefined ? front : [...front, ...Array(Math.max(0, 8 - front.length - back.length)).fill("0"), ...back];
  return `${groups.slice(0, 4).map((g) => g.replace(/^0+(?=.)/, "")).join(":")}::/64`;
}

// True when the call may go ahead. loadConfig has already refused to run without
// the bindings, so a missing one here is denied, never waved through.
export async function allowed(env, bindingName, key) {
  const limiter = env[bindingName];
  if (typeof limiter?.limit !== "function") return false;
  const { success } = await limiter.limit({ key });
  return success;
}
