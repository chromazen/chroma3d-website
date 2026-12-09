import { useEffect, useState } from "react";
import {
  commercial,
  money,
  billingFields,
  indiaStates,
  type Row,
  type Policy,
} from "./commercial";
import { CommercialForm, field as f, type Field } from "./CommercialForm";
import { operation } from "./backend";
type Target = { id: string; receipt?: string; kind: string };
type Quote = {
  id: string;
  revision: number;
  status: string;
  valid_until: string;
  terms: string;
  snapshot: Row;
  production: Row;
  milestones: Row[];
};
type Data = {
  billing: Row;
  quotes: Quote[];
  production: Row[];
  final_files_released: boolean;
};
export default function ServiceCommerce({
  target,
  admin,
  refreshVersion,
  specification = {},
}: {
  target: Target;
  admin: boolean;
  refreshVersion: number;
  specification?: Row;
}) {
  const [data, setData] = useState<Data>(),
    [error, setError] = useState(""),
    [version, setVersion] = useState(0),
    [tax, setTax] = useState<Row[]>([]);
  const [policies, setPolicies] = useState<Policy[]>([]),
    [links, setLinks] = useState<Record<string, string>>({}),
    [busy, setBusy] = useState(false);
  const [ack, setAck] = useState("");
  const [declineReason, setDeclineReason] = useState("");
  const { id, receipt } = target;
  const material = String(specification.material || "").trim().toUpperCase();
  function production(v: Row) {
    return {
      hours: v.hours, material_g: v.material_g, evidence: v.evidence,
      package_weight_g: v.package_weight_g, package_longest_mm: v.package_longest_mm,
      verified: v.reviewed, plate_count: v.plate_count, mass_includes_waste: v.mass_includes_waste,
      ...(target.kind === "print" ? { material, quantity: v.quantity, estimate_basis: "whole_job" } : {}),
    };
  }
  useEffect(() => {
    let active = true;
    commercial<Data>("request", { id, receipt })
      .then((v) => {
        if (active) {
          setData(v);
          setError("");
        }
      })
      .catch((e) => {
        if (active) setError(e.message);
      });
    if (admin)
      commercial<{ tax_rules: Row[]; policies: Policy[] }>("settings")
        .then((s) => {
          if (active) {
            setTax(s.tax_rules);
            setPolicies(s.policies);
          }
        })
        .catch((e) => {
          if (active) setError(e.message);
        });
    return () => {
      active = false;
    };
  }, [id, receipt, admin, version, refreshVersion]);
  const refresh = () => setVersion((v) => v + 1);
  async function run(fn: () => Promise<unknown>) {
    setBusy(true);
    setError("");
    try {
      await fn();
      refresh();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }
  const fields: Field[] = billingFields.map(([key, label]) => ({
    ...f(key, label),
    options: key === "state_code" ? indiaStates : undefined,
    required: key !== "gstin",
  }));
  return (
    <section className="service-commerce">
      <h3>Quotation & payments</h3>
      {error && <p role="alert">{error}</p>}
      {!data ? (
        <p role="status">Loading commercial details…</p>
      ) : (
        <>
          {!data.quotes.some((q) => q.status === "accepted") && (
            <details open={!data.billing}>
              <summary>Billing & delivery details for quotation</summary>
              <CommercialForm
                key={version}
                title="Quotation billing"
                fields={fields}
                initial={data.billing || {}}
                save={(v) =>
                  commercial("billing", { id, receipt, billing: v }).then(
                    refresh,
                  )
                }
                submit="Save billing details"
              >
                <p>
                  India only. Use the intended delivery address for physical
                  work. Different-state billing and delivery need manual review.
                </p>
              </CommercialForm>
            </details>
          )}
          {data.quotes
            .sort((a, b) => b.revision - a.revision)
            .map((q) => (
              <article key={q.id} className="commercial-summary">
                <h4>
                  Quotation {q.revision} · {q.status}
                </h4>
                <p>
                  Total {money(q.snapshot.total_minor)} · includes GST{" "}
                  {money(q.snapshot.tax_minor)} · shipping{" "}
                  {money(q.snapshot.shipping_total_minor)}
                </p>
                <p>Valid until {new Date(q.valid_until).toLocaleString()}</p>
                <p className="policy-body">{q.terms}</p>
                {target.kind === "print" && q.production.quantity != null && <p>Quoted quantity: {String(q.production.quantity)} · Material: {String(q.production.material)} · Manufacturing estimate covers the whole job.</p>}
                {!admin &&
                  q.status === "issued" &&
                  Date.parse(q.valid_until) > Date.now() && (
                    <>
                      <label>
                        <input
                          type="checkbox"
                          checked={ack === q.id}
                          onChange={(e) => setAck(e.target.checked ? q.id : "")}
                        />{" "}
                        I accept this quotation and the{" "}
                        <a href="/terms" target="_blank" rel="noopener">
                          quoted terms
                        </a>
                        .
                      </label>
                      <button
                        disabled={busy || ack !== q.id}
                        onClick={() =>
                          run(() =>
                            commercial("accept-quote", {
                              id,
                              receipt,
                              quote_id: q.id,
                              terms_id: q.snapshot.terms_id,
                            }),
                          )
                        }
                      >
                        Accept quotation
                      </button>
                      <details>
                        <summary>Need a different quotation?</summary>
                        <label>Changes requested<textarea value={declineReason} onChange={e => setDeclineReason(e.target.value)} minLength={5} maxLength={1000} /></label>
                        <button disabled={busy || declineReason.trim().length < 5} onClick={() => run(() => commercial("decline-quote", {
                          id, receipt, quote_id: q.id, reason: declineReason.trim(),
                        }))}>Decline and request changes</button>
                        <p>This withdraws the unaccepted offer for review. It does not cancel a paid order or issue a refund.</p>
                      </details>
                    </>
                  )}
                {q.milestones?.map((m) => (
                  <div key={String(m.id)}>
                    <p>
                      {String(m.description)} · {money(m.amount_minor)} · due{" "}
                      {String(m.due_condition).replaceAll("_", " ")}
                    </p>
                    <p>
                      Test payment: {String(m.test_status)}. Live payment:{" "}
                      {String(m.live_status)}.
                    </p>
                    {!admin &&
                      q.status === "accepted" &&
                      m.test_status === "unpaid" && (
                        <button
                          disabled={busy}
                          onClick={() =>
                            run(async () => {
                              const order = await commercial<{ id: string }>(
                                "service-order",
                                { id, receipt, milestone_id: m.id },
                              );
                              const result = await operation<{
                                checkoutUrl?: string;
                                received?: boolean;
                              }>({
                                action: "payment",
                                id: order.id,
                                kind: "order",
                                receipt,
                              });
                              if (result.checkoutUrl)
                                setLinks((x) => ({
                                  ...x,
                                  [String(m.id)]: result.checkoutUrl!,
                                }));
                            })
                          }
                        >
                          {links[String(m.id)]
                            ? "Check test payment"
                            : "Create Test Mode payment link"}
                        </button>
                      )}
                    {links[String(m.id)] && (
                      <a
                        className="inline-link"
                        href={links[String(m.id)]}
                        target="_blank"
                        rel="noopener noreferrer"
                      >
                        Open Razorpay test checkout ↗
                      </a>
                    )}
                  </div>
                ))}
              </article>
            ))}
          {admin && (
            <details>
              <summary>Issue a reviewed quotation</summary>
              {!tax.some(rule => rule.approved) && <p className="request-guidance">A service tax rule still needs approval in Operations & settings. A payable quotation cannot be issued until the required cost, tax, shipping and terms approvals are complete.</p>}
              <CommercialForm
                title="Prepare quotation"
                groups={[
                  { title: "1. Manufacturing estimate", open: true, keys: ["quantity", "plate_count", "mass_includes_waste", "hours", "material_g", "evidence"] },
                  { title: "2. Package & delivery", keys: ["package_weight_g", "package_longest_mm", "delivery_required", "shipping_reviewed"] },
                  { title: "3. Price, tax & terms", keys: ["amount_minor", "tax_rule_id", "valid_until", "terms", "reviewed"] },
                  { title: "Optional adjustments & special shipping", keys: ["repair_minor", "manual_pretax_minor", "override_reason", "outside_band_approved", "manual_shipping_quote", "shipping_amount_minor", "shipping_price_inclusive", "shipping_evidence", "bulk", "milestones_text"] },
                ]}
                fields={[
                  ...(target.kind === "print" ? [
                    f("quantity", "Reviewed quantity (must match the request)", "number"),
                    f("plate_count", "Total plates for the entire quantity (sequential occupancy)", "number"),
                    f("mass_includes_waste", "Sliced grams already include supports / purge / waste", "checkbox"),
                    f("repair_minor", "Separately approved repair / setup allocation (₹)", "money"),
                    f("manual_pretax_minor", "Optional approved pre-tax override (₹)", "money"),
                    f("override_reason", "Repair / price override reason", "textarea"),
                    f("outside_band_approved", "Explicitly approve override outside 80–100% markup", "checkbox"),
                  ] : [f("amount_minor", "Approved design / project amount (₹)", "money")]),
                  {
                    key: "tax_rule_id",
                    label: "Approved service tax rule",
                    options: tax
                      .filter(
                        (t) =>
                          t.approved &&
                          t.category ===
                            (target.kind === "print" ? "printing" : "design"),
                      )
                      .map((t) => ({
                        value: String(t.id),
                        label: String(t.code),
                      })),
                  },
                  f("valid_until", "Quotation expiry", "datetime-local"),
                  f(
                    "terms",
                    "Agreed scope, cancellation and milestone terms",
                    "textarea",
                  ),
                  f("hours", "Verified machine hours for the whole job", "number"),
                  f("material_g", "Verified material for the whole job (g)", "number"),
                  f("evidence", "Printability / estimate evidence", "textarea"),
                  f("package_weight_g", "Packed weight (g)", "number"),
                  f(
                    "package_longest_mm",
                    "Longest package dimension (mm)",
                    "number",
                  ),
                  f(
                    "delivery_required",
                    "Physical delivery required (always for print requests)",
                    "checkbox",
                  ),
                  f("shipping_reviewed", "Shipping reviewed", "checkbox"),
                  f(
                    "manual_shipping_quote",
                    "Use special reviewed shipping charge",
                    "checkbox",
                  ),
                  f(
                    "shipping_amount_minor",
                    "Special shipping amount (₹)",
                    "money",
                  ),
                  f(
                    "shipping_price_inclusive",
                    "Special shipping includes GST",
                    "checkbox",
                  ),
                  f(
                    "shipping_evidence",
                    "Special courier evidence",
                    "textarea",
                  ),
                  f("bulk", "Bulk / negotiated milestone schedule", "checkbox"),
                  f(
                    "milestones_text",
                    "Optional milestone JSON: description, amount_minor, due_condition (advance / before_delivery / agreed)",
                    "textarea",
                  ),
                  f(
                    "reviewed",
                    "Manufacturing and commercial scope approved",
                    "checkbox",
                  ),
                ]}
                initial={{ delivery_required: true, plate_count: 1, mass_includes_waste: true, quantity: specification.quantity }}
                preview={target.kind === "print" ? async v => {
                  const result = await commercial("cost-preview", { data: { category: "customer_print", request_id: id,
                    production: production(v), repair_minor: v.repair_minor } });
                  return `Engineering cost ${money(result.allocated_cost_minor)} · recommended pre-tax price ${money(result.target_pretax_minor)} · markup ${(Number(result.effective_markup_bps)/100).toFixed(2)}% · gross margin ${(Number(result.gross_margin_bps)/100).toFixed(2)}%. ${result.provisional ? "Provisional: review slicing before issuing." : "Based on the reviewed manufacturing estimate."}`;
                } : undefined}
                save={(v) =>
                  commercial("issue-quote", {
                    id,
                    data: {
                      ...v,
                      production: production(v),
                      milestones: v.milestones_text
                        ? JSON.parse(String(v.milestones_text))
                        : undefined,
                    },
                  }).then(refresh)
                }
                submit="Issue quotation"
              >
                {target.kind === "print" && <details><summary>How this quotation is calculated</summary><p>Requested material: <strong>{material || "Not specified"}</strong> · Quantity: <strong>{String(specification.quantity ?? "Not specified")}</strong>. Grams, hours and plates must cover the entire quantity, including supports and plate overhead. Preparation is per plate; post-processing, finishing, packaging and allocated unit costs scale with quantity. Repair/setup is allocated once per job. An approved material rate is required.</p></details>}
                <p>
                  Print requests: full payment. Studio projects: 50% advance,
                  50% before final delivery. Bulk exceptions must total the
                  approved tax-inclusive quotation.
                </p>
                {target.kind === "print" && <p>Print quotations use the approved manufacturing costs and premium markup. Original sculpt development, artistic value and licensing allocations are excluded. The backend derives the payable amount from reviewed estimates and tax treatment.</p>}
                <p>
                  {policies.length
                    ? "Policy versions are managed under Operations → Policies."
                    : "Approve customer terms before issuing a quotation."}
                </p>
              </CommercialForm>
            </details>
          )}
          {data.production.map((j) => (
            <p key={String(j.id)}>
              {String(j.mode) === "test" ? "Simulation" : "Production"}:{" "}
              {String(j.status).replaceAll("_", " ")} · QC {String(j.qc_status)}
              {!!j.fulfilment && (
                <>
                  {" "}
                  · {String((j.fulfilment as Row).courier)} · tracking{" "}
                  {String((j.fulfilment as Row).tracking)}
                </>
              )}
            </p>
          ))}
          <p>
            {data.final_files_released
              ? "Final private deliverables are available after verified payment and quality control."
              : "Final private deliverables stay protected until verified live milestones and quality control are complete. Test payments do not release them."}
          </p>
          <button onClick={refresh}>Refresh quotation / payment status</button>
        </>
      )}
    </section>
  );
}
