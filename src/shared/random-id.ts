// UUID v4. crypto.randomUUID exists only in a secure context (https, or a
// loopback name). The lab UI is plain http on the box's hostname, so the
// method is missing there while getRandomValues still works. A polyfill that
// called randomId, and a randomId that called the polyfill, would recurse, so
// both build the id here and neither calls crypto.randomUUID.

function uuidV4(): string {
  const bytes = new Uint8Array(16);
  crypto.getRandomValues(bytes);
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join(
    "",
  );
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

/** A UUID v4, including on an http origin that is not a secure context. */
export function randomId(): string {
  return uuidV4();
}

/**
 * Defines crypto.randomUUID when the page has none, so a library that calls
 * it does not throw. A secure context already has the method and is left as
 * it is. Safari may refuse the definition; call sites use randomId.
 */
export function installRandomUUID(): void {
  if (typeof crypto === "undefined" || typeof crypto.randomUUID === "function")
    return;
  const uuid = () => uuidV4();
  try {
    Object.defineProperty(crypto, "randomUUID", {
      value: uuid,
      configurable: true,
      writable: true,
    });
  } catch {
    try {
      (crypto as { randomUUID?: () => string }).randomUUID = uuid;
    } catch {
      // The page's own calls go through randomId.
    }
  }
}
