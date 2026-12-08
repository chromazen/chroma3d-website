import { useEffect, useState } from "react";
import { operation, remember, type Receipt } from "./backend";
import { downloadReceipt, parseReceipt } from "./requestReceipt";
import { business } from "./content";
import { CommercialForm, field as f } from "./CommercialForm";
import type { Row } from "./commercial";

const receiptCall = <T = Row,>(command: string, data: Row) => operation<T>({ action: "receipt", command, ...data });
const date = (value: unknown) => value ? new Date(String(value)).toLocaleString("en-IN") : "Not established";
export function ReceiptRecovery({ reference = "", email = "", initialChallenge = "", onRenewed }: { reference?: string; email?: string; initialChallenge?: string; onRenewed: (receipt: Receipt) => void }) {
  const [challenge, setChallenge] = useState(initialChallenge), [busy, setBusy] = useState(false), [message, setMessage] = useState(""), [replacement, setReplacement] = useState<Receipt>();
  return <section className="form-stack" aria-label="Renew or recover request access">
    <h3>Renew or recover request access</h3>
    <p className="fine">Guest access lasts 90 days. Verification goes only to the original, trusted contact email. If it has not been verified, or access was revoked, contact the studio for an independent ownership check. Signed-in customers can continue through My Account.</p>
    {challenge && !replacement && <p className="fine">Verification request {challenge.slice(0, 8)}. Use the email with this request identifier in this tab. A new code request or access-security change invalidates earlier codes.</p>}
    {replacement ? <div role="status">
      <p>Access renewed until {date(replacement.expires_at)}. Your previous receipt no longer works. Save the replacement privately.</p>
      <div className="actions"><button className="primary" onClick={() => downloadReceipt(replacement)}>Download replacement receipt</button>
      <button className="secondary" onClick={() => onRenewed(replacement)}>Open your request</button></div>
    </div> : <form className="form-stack" onSubmit={async e => {
      e.preventDefault(); if (busy) return;
      const values = new FormData(e.currentTarget), form = e.currentTarget;
      setBusy(true); setMessage("");
      try {
        if (!challenge) {
          const result = await receiptCall<{ message: string; challenge_id: string }>("request", { reference: values.get("reference"), email: values.get("email") });
          setChallenge(result.challenge_id); setMessage(result.message);
        } else {
          const result = await receiptCall<Receipt>("verify", { challenge_id: challenge, code: values.get("code") });
          const next = parseReceipt(JSON.stringify(result)); remember(next); setReplacement(next);
        }
      } catch (err) { setMessage((err as Error).message); }
      finally { form.reset(); setBusy(false); }
    }}>
      {!challenge ? <>
        <label>Request reference or ID<input name="reference" required defaultValue={reference} maxLength={36} autoCapitalize="none" spellCheck={false} placeholder="8-character reference or full request ID" /></label>
        <label>Original contact email<input name="email" type="email" required defaultValue={email} maxLength={254} autoComplete="email" /></label>
      </> : <label>Verification code<input name="code" required inputMode="numeric" pattern="[0-9]{8}" maxLength={8} autoComplete="one-time-code" /></label>}
      <button className="primary" disabled={busy}>{busy ? "Checking…" : challenge ? "Verify and renew access" : "Request verification code"}</button>
      {challenge && <button type="button" className="inline-link" disabled={busy} onClick={() => { setChallenge(""); setMessage(""); }}>Use another request or request a new code</button>}
    </form>}
    {message && <p role="status">{message}</p>}
    <a className="inline-link" href={`https://wa.me/${business.whatsapp}`} target="_blank" rel="noopener noreferrer">Contact the studio for access help ↗</a>
  </section>;
}

export function GuestAccessState({ id, receipt }: { id: string; receipt: string }) {
  const [state, setState] = useState<Row>();
  useEffect(() => { let active = true; receiptCall("status", { id, receipt }).then(v => { if (active) setState(v); }).catch(() => { if (active) setState({ status: "unavailable" }); }); return () => { active = false; }; }, [id, receipt]);
  return <p role="status">{!state ? "Checking request access…" : state.status === "expired" ? "Your request access has expired. Verify your email to renew access below." : state.status === "active" ? `Guest access valid until ${date(state.expires_at)}. Opening your request does not extend this date.` : "Request access is unavailable. Contact the studio or use verified recovery below."}</p>;
}

type AdminState = Row & { audit?: { id: number; after_data: Row; reason: string; created_at: string }[]; policy?: Row };
export function GuestReceiptAdmin({ id, email }: { id: string; email: string }) {
  const [state, setState] = useState<AdminState>(), [version, refresh] = useState(0), [before, setBefore] = useState<number>(), [error, setError] = useState(""), [message, setMessage] = useState("");
  const [sending, setSending] = useState(false);
  const [recoveryChallenge, setRecoveryChallenge] = useState("");
  useEffect(() => { let active = true; receiptCall<AdminState>("admin-status", { id, before }).then(v => { if (active) { setState(v); setError(""); } }).catch(e => { if (active) setError(e.message); }); return () => { active = false; }; }, [id, before, version]);
  if (!state) return <p role="status">{error || "Loading guest access controls…"}</p>;
  if (state.account_owned) return <p className="fine">Access follows the authenticated customer account. No guest credential is issued or restored.</p>;
  return <section className="form-stack" aria-label="Guest receipt administration">
    <h3>Guest request access</h3>
    <p>Status: {String(state.status)} · Generation {String(state.generation)}<br />Issued {date(state.issued_at)} · Expires {date(state.expires_at)}<br />Last access {date(state.last_access_at)} · Revoked {date(state.revoked_at)}</p>
    <p>Original contact: {email}. Recovery channel {state.recovery_verified ? "verified" : "requires independent ownership verification"}; renewal {state.recovery_blocked ? "blocked by administrator" : "subject to email verification"}.</p>
    {!state.recovery_configured && <p role="status">Email recovery is not configured on this environment. No verification email will be sent.</p>}
    {!!state.mail && <p className="fine">Latest verification notification: {String((state.mail as Row).status) === "delivered" ? "accepted by SMTP" : String((state.mail as Row).status)}. This does not confirm inbox delivery.</p>}
    <CommercialForm title="Receipt security decision" submit="Apply security decision" fields={[
      { key: "operation", label: "Action", required: true, options: [{ value: "revoke", label: "Revoke access immediately" }, { value: "verify_identity", label: "Verify original recovery identity" }, { value: "restore", label: "Restore verified renewal eligibility" }] },
      f("identity_verified", "I independently verified ownership of the original email, beyond receipt possession", "checkbox"),
      { ...f("reason", "Security reason / verification evidence (20+ characters; no credentials or private documents)", "textarea"), required: true },
    ]} save={async v => { await receiptCall("admin", { id, ...v }); setRecoveryChallenge(""); setBefore(undefined); refresh(n => n + 1); }}>
      <p className="fine">Check original project correspondence or independently verified records. Restoration permits a new email challenge; it never reactivates the old receipt. Revocation cannot retract previously downloaded data. Existing signed file links may remain usable for up to their short expiry.</p>
    </CommercialForm>
    <button className="secondary" disabled={sending || !state.recovery_configured || !state.recovery_verified || !!state.recovery_blocked} onClick={async () => {
      setSending(true);
      try { const result = await receiptCall<{ message: string; challenge_id: string }>("request", { reference: id, email }); setRecoveryChallenge(result.challenge_id); setMessage(result.message); refresh(n => n + 1); } catch (e) { setError((e as Error).message); }
      finally { setSending(false); }
    }}>{sending ? "Requesting verification…" : "Initiate verified email recovery"}</button>
    {recoveryChallenge && <ReceiptRecovery key={recoveryChallenge} reference={id} email={email} initialChallenge={recoveryChallenge}
      onRenewed={() => { setRecoveryChallenge(""); refresh(n => n + 1); }} />}
    {message && <p role="status">{message}</p>}{error && <p role="alert">{error}</p>}
    <details><summary>Verification limits</summary><CommercialForm title="Reviewed verification policy" initial={state.policy} fields={[
      f("challenge_seconds", "Challenge lifetime (seconds)", "number"), f("max_attempts", "Attempts per challenge", "number"), f("request_hour_limit", "Issuances per request / hour", "number"),
      f("identity_hour_limit", "Issuances per identity / hour", "number"), f("network_hour_limit", "Issuances per network / hour", "number"), f("reason", "Policy change reason (20+ characters)", "textarea"),
    ]} save={async v => { await receiptCall("policy", { data: v, reason: v.reason }); refresh(n => n + 1); }}><p className="fine">Receipt lifetime stays fixed at 90 days. Limits affect future challenges.</p></CommercialForm></details>
    <details><summary>Credential security history</summary>{state.audit?.map(event => <p key={event.id}>{date(event.created_at)} · {String(event.after_data.event)} · generation {String(event.after_data.generation)} · {String(event.after_data.actor_category)}<br />{event.reason}</p>)}
      {!!before && <button onClick={() => setBefore(undefined)}>Latest events</button>}
      {state.audit?.length === 50 && <button onClick={() => setBefore(state.audit!.at(-1)!.id)}>Earlier events</button>}
    </details>
  </section>;
}
