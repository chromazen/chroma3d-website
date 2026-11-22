import type { SupabaseClient } from "npm:@supabase/supabase-js@2.119.0";
import { Invalid } from "./errors.ts";
import { digest, uuid } from "./files.ts";
import { challengeProof, newReceiptSecret, sealChallenge, verificationCode } from "./receiptCrypto.ts";

export const recoveryMessage = "If this request is eligible, a verification code will be sent to its verified contact email. Otherwise, contact the studio for an ownership check.";
type Context = { db: SupabaseClient; user: string | null; admin: boolean; network: string; secret?: string; rate: (key: string, limit: number) => Promise<void>; minimumMs?: number };
export async function receiptOperation(data: Record<string, unknown>, context: Context) {
  const { db, user, admin, secret } = context;
  async function call<T = Record<string, unknown>>(name: string, args: Record<string, unknown>) {
    const result = await db.rpc(name, args);
    if (result.error) throw new Invalid("Request access is unavailable. Contact the studio if you need help.", 409);
    return result.data as T;
  }
  if (data.command === "status") {
    await context.rate("receipt-status:" + context.network, 120);
    return call("guest_receipt_status", { p_id: uuid(data.id), p_hash: typeof data.receipt === "string" && /^[a-f0-9]{64}$/.test(data.receipt) ? await digest(data.receipt) : "" });
  }
  if (data.command === "request") {
    const start = performance.now(), challenge = crypto.randomUUID(), code = verificationCode();
    const email = typeof data.email === "string" ? data.email.trim().toLowerCase().slice(0, 254) : "";
    const reference = typeof data.reference === "string" ? data.reference.trim().toLowerCase().slice(0, 36) : "";
    try {
      const proof = await challengeProof(secret, challenge, code), sealed = await sealChallenge(secret, challenge, email, code);
      await call("guest_receipt_begin", { p_challenge: challenge, p_reference: reference, p_email: email, p_proof: proof, p_sealed: sealed, p_network: context.network, p_actor: admin ? user : null });
    } catch { /* Public responses do not reveal identity, eligibility, SMTP or configuration state. */ }
    const wait = Math.max(0, (context.minimumMs ?? 400) + crypto.getRandomValues(new Uint8Array(1))[0] % 81 - (performance.now() - start));
    await new Promise(resolve => setTimeout(resolve, wait));
    return { message: recoveryMessage, challenge_id: challenge };
  }
  if (data.command === "verify") {
    await context.rate("receipt-verify:" + context.network, 60);
    const challenge = uuid(data.challenge_id), input = typeof data.code === "string" ? data.code.trim() : "";
    const code = /^[0-9]{8}$/.test(input) ? input : "invalid";
    const credential = newReceiptSecret();
    let proof: string;
    try { proof = await challengeProof(secret, challenge, code); }
    catch { throw new Invalid("Verification is currently unavailable. Contact the studio.", 503); }
    const result = await call<{ ok: boolean; id: string; kind: "print" | "studio"; issued_at: string; expires_at: string; generation: number }>("guest_receipt_verify", {
      p_challenge: challenge, p_proof: proof, p_new_hash: await digest(credential), p_network: context.network,
    });
    if (!result.ok) throw new Invalid("Verification failed or expired. Request a new code or contact the studio.", 403);
    return { ...result, receipt: credential };
  }
  if (!admin || !user) throw new Invalid("Administrator MFA required", 403);
  if (data.command === "admin-status") return { ...await call("guest_receipt_admin_read", { p_id: uuid(data.id), p_actor: user, p_before: data.before ?? null }), recovery_configured: !!secret && /^[a-f0-9]{64}$/i.test(secret) };
  if (data.command === "admin") return call("guest_receipt_admin", { p_id: uuid(data.id), p_actor: user, p_action: data.operation,
    p_reason: data.reason, p_verified: data.identity_verified === true });
  if (data.command === "policy") return call("guest_receipt_policy", { p_actor: user, p_data: data.data, p_reason: data.reason });
  throw new Invalid("Unknown receipt operation", 400);
}
