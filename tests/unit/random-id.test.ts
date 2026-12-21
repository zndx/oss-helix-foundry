import { afterEach, describe, expect, it, vi } from "vitest";
import { installRandomUUID, randomId } from "@/shared/random-id";

const V4 =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

// 01..10 with the version and variant bits set: byte 6 is 0x07 -> 0x47,
// byte 8 is 0x09 -> 0x89.
const FIXED = "01020304-0506-4708-890a-0b0c0d0e0f10";

function fill(target: Uint8Array): Uint8Array {
  for (let i = 0; i < target.length; i++) target[i] = i + 1;
  return target;
}

afterEach(() => {
  vi.unstubAllGlobals();
});

describe("randomId", () => {
  it("returns a uuid v4", () => {
    const id = randomId();
    expect(id).toMatch(V4);
    expect(randomId()).not.toBe(id);
  });

  it("builds the id from getRandomValues when randomUUID is missing", () => {
    vi.stubGlobal("crypto", { getRandomValues: fill });
    expect(typeof crypto.randomUUID).toBe("undefined");
    expect(randomId()).toBe(FIXED);
  });

  it("installs randomUUID without calling itself", () => {
    let reads = 0;
    const bare: {
      getRandomValues: (target: Uint8Array) => Uint8Array;
      randomUUID?: () => string;
    } = {
      getRandomValues(target) {
        reads += 1;
        return fill(target);
      },
    };
    vi.stubGlobal("crypto", bare);
    installRandomUUID();
    expect(bare.randomUUID?.()).toBe(FIXED);
    expect(bare.randomUUID?.()).toBe(FIXED);
    expect(reads).toBe(2);
    expect(randomId()).toBe(FIXED);
    expect(reads).toBe(3);
  });

  it("leaves a context that already has randomUUID alone", () => {
    const native = crypto.randomUUID;
    installRandomUUID();
    expect(crypto.randomUUID).toBe(native);
  });
});
