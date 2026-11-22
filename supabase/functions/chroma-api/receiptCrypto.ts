const bytes = (value: string) => new TextEncoder().encode(value);
const hex = (value: ArrayBuffer | Uint8Array) => Array.from(new Uint8Array(value), b => b.toString(16).padStart(2, "0")).join("");
export const newReceiptSecret = () => hex(crypto.getRandomValues(new Uint8Array(32)));
export function verificationCode() {
  const n = new Uint32Array(1), bound = Math.floor(2 ** 32 / 100000000) * 100000000;
  do { crypto.getRandomValues(n); } while (n[0] >= bound);
  return String(n[0] % 100000000).padStart(8, "0");
}
async function key(value: string | undefined, purpose: "seal" | "proof") {
  if (!value || !/^[a-f0-9]{64}$/i.test(value)) throw Error("RECOVERY_KEY_NOT_CONFIGURED");
  const material = await crypto.subtle.importKey("raw", Uint8Array.from(value.match(/../g)!, v => parseInt(v, 16)), "HKDF", false, ["deriveKey"]);
  return crypto.subtle.deriveKey({ name: "HKDF", hash: "SHA-256", salt: bytes("Chroma3D guest recovery v1"), info: bytes(purpose) }, material,
    purpose === "seal" ? { name: "AES-GCM", length: 256 } : { name: "HMAC", hash: "SHA-256", length: 256 }, false,
    purpose === "seal" ? ["encrypt", "decrypt"] : ["sign"]);
}
export async function challengeProof(secret: string | undefined, id: string, code: string) {
  return hex(await crypto.subtle.sign("HMAC", await key(secret, "proof"), bytes(id + ":" + code)));
}
export async function sealChallenge(secret: string | undefined, id: string, email: string, code: string) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const data = await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData: bytes(id + ":" + email.toLowerCase()) }, await key(secret, "seal"), bytes(code));
  return { v: 1, iv: hex(iv), data: hex(data) };
}
export async function openChallenge(secret: string | undefined, id: string, email: string, sealed: unknown) {
  const box = sealed as { v?: number; iv?: string; data?: string };
  if (box?.v !== 1 || !/^[a-f0-9]{24}$/.test(box.iv ?? "") || !/^[a-f0-9]{48}$/.test(box.data ?? "")) throw Error("INVALID_RECOVERY_MESSAGE");
  try {
    const fromHex = (s: string) => Uint8Array.from(s.match(/../g)!, v => parseInt(v, 16));
    const raw = await crypto.subtle.decrypt({ name: "AES-GCM", iv: fromHex(box.iv!), additionalData: bytes(id + ":" + email.toLowerCase()) }, await key(secret, "seal"), fromHex(box.data!));
    const code = new TextDecoder().decode(raw);
    if (!/^[0-9]{8}$/.test(code)) throw Error();
    return code;
  } catch { throw Error("RECOVERY_MESSAGE_UNAVAILABLE"); }
}
