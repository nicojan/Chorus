// Reads a request body without trusting its size.

export const MAX_BODY_BYTES = 64 * 1024;

// Returns the body as text, or null when it is over maxBytes. A declared
// content-length over the cap is refused before any byte is read; a body
// that lies, or has no length, is cut off once it passes the cap.
export async function readBody(request, maxBytes = MAX_BODY_BYTES) {
  const declared = Number(request.headers.get("content-length"));
  if (Number.isFinite(declared) && declared > maxBytes) return null;

  if (!request.body) {
    const whole = await request.text();
    return new TextEncoder().encode(whole).length > maxBytes ? null : whole;
  }
  const reader = request.body.getReader();
  const chunks = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > maxBytes) {
      await reader.cancel();
      return null;
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return new TextDecoder().decode(bytes);
}
