type Rpc = <T>(name: string, args?: Record<string, unknown>) => Promise<T>;
type Claim = { revision: number; url: string };

// A claimed revision is never submitted twice because its acknowledgement failed.
export async function dispatchCatalogue(rpc: Rpc, request: typeof fetch = fetch) {
  const job = await rpc<Claim | null>("catalogue_worker_claim");
  if (!job) return { state: "idle" };
  let status: number | null = null;
  if (/^https:\/\/api\.vercel\.com\/v1\/integrations\/deploy\/prj_D2Ln8B0ll10T9JqVhTAs6HCwqMZK\/[A-Za-z0-9]+$/.test(job.url)) {
    try {
      const response = await request(job.url, { method: "POST", redirect: "error", signal: AbortSignal.timeout(45000) });
      status = response.status;
      await response.body?.cancel();
    } catch { /* Unknown provider outcome requires reconciliation, not a resend. */ }
  }
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      if (await rpc<boolean>("catalogue_worker_finish", { p_revision: job.revision, p_status: status }))
        return { revision: job.revision, status, state: status != null && status >= 200 && status < 300 ? "build_requested" : "reconciliation_required" };
    } catch { /* Retry only the database acknowledgement. */ }
  }
  return { revision: job.revision, status, state: "acknowledgement_pending" };
}
