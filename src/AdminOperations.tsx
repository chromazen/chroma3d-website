import { useEffect, useState } from "react";
import { commercial, money, type Row } from "./commercial";
import { CommercialForm, field as f, type Field } from "./CommercialForm";
import "./commercial.css";
import FinancialDocument from "./FinancialDocument";
import PricingOperations from "./PricingOperations";
import CommercialPlanning from "./CommercialPlanning";

type Settings = {
  business: Row;
  costs: Row;
  tax_rules: Row[];
  zones: Row[];
  pins: Row[];
  policies: Row[];
  variants: Row[];
  catalogue: Row[];
  planning_defaults?: Row;
};
type Operations = {
  jobs: Row[];
  enquiries: Row[];
  documents: Row[];
  email_issues: Row[];
  financial_reviews: Row[];
};
const choice = (key: string, label: string, values: string[]): Field => ({
  key,
  label,
  options: values.map((value) => ({
    value,
    label: value.replaceAll("_", " "),
  })),
});
const options = (
  key: string,
  label: string,
  rows: Row[],
  text = "code",
): Field => ({
  key,
  label,
  options: rows.map((r) => ({ value: String(r.id), label: String(r[text]) })),
});
const reason = f("reason", "Approval / change reason");
const label = (r: Row) =>
  String(r.product_name) +
  " · " +
  (r.format === "print" ? "Printed" : "Digital STL");

export default function AdminOperations() {
  const [settings, setSettings] = useState<Settings>(),
    [ops, setOps] = useState<Operations>(),
    [readiness, setReadiness] = useState<Row>();
  const [error, setError] = useState(""),
    [tab, setTab] = useState("Readiness"),
    [version, setVersion] = useState(0);
  const [document, setDocument] = useState<Row>();
  useEffect(() => {
    let active = true;
    Promise.all([
      commercial<Settings>("settings"),
      commercial<Operations>("operations"),
      commercial("readiness"),
    ])
      .then(([s, o, r]) => {
        if (active) {
          setSettings(s);
          setOps(o);
          setReadiness(r);
          setError("");
        }
      })
      .catch((e) => {
        if (active) setError(e.message);
      });
    return () => {
      active = false;
    };
  }, [version]);
  const refresh = () => setVersion((v) => v + 1);
  async function configure(area: string, value: Row) {
    await commercial("configure", { area, data: value, reason: value.reason });
    refresh();
  }
  if (!settings || !ops || !readiness)
    return (
      <section>
        <h2>Commercial operations</h2>
        <p role="status">{error || "Loading protected settings…"}</p>
        <button onClick={refresh}>Retry</button>
      </section>
    );
  const s = settings;
  return (
    <section className="commercial-admin">
      <header className="desk-heading">
        <div>
          <p className="eyebrow">OWNER / OPERATIONS</p>
          <h2>Operations & settings</h2>
          <p>
            Manage production and business settings here. Incomplete approvals stay locked; live payments are disabled.
          </p>
        </div>
        <button onClick={refresh}>Refresh</button>
      </header>
      <nav className="commercial-tabs" aria-label="Operations views">
        {[
          "Readiness",
          "Business & GST",
          "Costing",
          "Shipping",
          "Policies",
          "Production",
          "Finance & enquiries",
        ].map((name) => (
          <button
            key={name}
            onClick={() => setTab(name)}
            aria-current={tab === name ? "page" : undefined}
          >
            {name}
          </button>
        ))}
      </nav>
      {error && <p role="alert">{error}</p>}
      {tab === "Readiness" && (
        <>
          {settings.planning_defaults && Object.keys(settings.planning_defaults).length > 0 && <CommercialPlanning
            defaults={settings.planning_defaults} variants={settings.variants} zones={settings.zones} refresh={refresh} />}
          <dl className="readiness-list">
            {[
              "business_identity",
              "tax_approved",
              "invoice_approved",
              "costs_approved",
              "shipping_ready",
              "policies_approved",
              "emails_test_only",
              "live_disabled",
            ].map((key) => (
              <div key={key}>
                <dt>{{ business_identity: "Business identity", tax_approved: "GST treatment", invoice_approved: "Invoicing", costs_approved: "Manufacturing costs", shipping_ready: "Shipping rates & PIN codes", policies_approved: "Customer policies", emails_test_only: "Restricted test emails", live_disabled: "Live payments disabled" }[key]}</dt>
                <dd>{readiness[key] === true ? "Confirmed" : ({ tax_approved: "Accountant confirmation pending", invoice_approved: "Invoice review pending", costs_approved: "Manufacturing inputs incomplete", shipping_ready: "Courier / PIN evidence pending", policies_approved: "Publication held" }[key] || "Pending")}</dd>
              </div>
            ))}
          </dl>
          <p>
            Reviewed catalogue: {settings.variants.filter(c => Object.keys((c.release_review || {}) as Row).length > 0 && Number(c.price_minor) <= 0).length} unpriced editions · {settings.variants.filter(c => Object.keys((c.release_review || {}) as Row).length > 0 && !c.available).length} unavailable editions · {String(readiness.unreviewed_licences)} digital editions
            awaiting rights/licence review.
          </p>
          {(readiness.notes as string[]).map((n) => (
            <p key={n}>{n}</p>
          ))}
          <details><summary>Catalogue publishing & release tools</summary>
          <h3>Catalogue publishing</h3>
          <p>
            State: {String((readiness.publishing as Row)?.state)}. A queued hook
            is not proof of a completed deployment.
          </p>
          <CommercialForm
            title="Testing-site rebuild hook"
            fields={[
              f("url", "Vercel testing-project deploy hook"),
              f("branch", "Released source branch"),
              f(
                "release_verified",
                "I verified the hook’s project, branch and released source",
                "checkbox",
              ),
            ]}
            save={(v) => commercial("publishing-hook", v).then(refresh)}
            submit="Enable verified testing hook"
          >
            <p>
              Deploy hooks are secrets. Enter privately. Release the same source
              to the selected branch before enabling automatic rebuilds.
            </p>
          </CommercialForm>
          </details>
          <details><summary>Record or review launch evidence</summary>
          <CommercialForm
            title="Record verified launch evidence"
            fields={[
              choice("kind", "Evidence category", [
                "backup",
                "restore",
                "accountant",
                "legal",
              ]),
              f(
                "evidence",
                "What was verified, by whom and where the evidence is stored",
                "textarea",
              ),
            ]}
            save={(v) => commercial("evidence", v).then(refresh)}
          />
          <ul>
            {(readiness.owner_evidence as Row[]).map((e) => (
              <li key={String(e.kind)}>
                {String(e.kind)}: {String(e.evidence)}
              </li>
            ))}
          </ul>
          </details>
        </>
      )}
      {tab === "Business & GST" && (
        <>
          <p>
            The registered address stays private. NIC classification is not an
            HSN/SAC. Approved tax versions cannot be edited.
          </p>
          <CommercialForm
            key={version}
            title="Protected business & invoice approvals"
            initial={{
              ...s.business,
              address_text: JSON.stringify(s.business.address, null, 2),
            }}
            fields={[
              f("legal_name", "Legal name"),
              f("constitution", "Constitution"),
              f("gstin", "GSTIN"),
              f("state_code", "Seller GST state code"),
              f(
                "address_text",
                "Registered address (structured JSON)",
                "textarea",
              ),
              choice("price_display", "Price display preference", [
                "inclusive",
                "exclusive",
              ]),
              choice(
                "shipping_tax_treatment",
                "Accountant-approved shipping tax treatment",
                ["allocate", "separate"],
              ),
              options(
                "shipping_tax_rule",
                "Separate shipping tax rule",
                s.tax_rules,
              ),
              f(
                "tax_approved",
                "Accountant verified tax configuration",
                "checkbox",
              ),
              f(
                "fiscal_requirements_reviewed",
                "Accountant reviewed invoice and advance-tax obligations",
                "checkbox",
              ),
              f(
                "invoice_approved",
                "Approve live invoice issuance foundation",
                "checkbox",
              ),
              reason,
            ]}
            save={(v) =>
              configure("business", {
                ...v,
                address: JSON.parse(String(v.address_text)),
              })
            }
          />
          <h3>Tax classifications</h3>
          <ul>
            {s.tax_rules.map((r) => (
              <li key={String(r.id)}>
                {String(r.code)} · {String(r.category)} · HSN/SAC{" "}
                {String(r.hsn_sac)} · {Number(r.rate_bps) / 100}% ·{" "}
                {r.approved ? "Approved" : "Draft"}
              </li>
            ))}
          </ul>
          <CommercialForm
            title="New tax version"
            fields={[
              f("code", "Unique classification/version name"),
              choice("category", "Category", [
                "physical",
                "digital",
                "printing",
                "design",
                "shipping",
              ]),
              f("hsn_sac", "Verified HSN / SAC"),
              f("rate_bps", "GST rate (%)", "percent"),
              f("price_inclusive", "Price includes GST", "checkbox"),
              choice("place_basis", "Place-of-supply basis", [
                "goods_delivery",
                "recipient_address",
              ]),
              f("effective_from", "Effective from", "date"),
              f("effective_until", "Effective until (optional)", "date"),
              f(
                "notes",
                "Accountant verification / treatment notes",
                "textarea",
              ),
              f("approved", "Accountant approved this version", "checkbox"),
              reason,
            ]}
            save={(v) => configure("tax", v)}
          />
        </>
      )}
      {tab === "Costing" && (
        <>
          <PricingOperations ownerOrderAllocation={settings.planning_defaults?.manufacturing_allocation === "owner_order_v1"} />
          {s.catalogue.map((c) => {
            const v = s.variants.find((v) => v.variant_id === c.id) || {};
            return (
              <details key={String(c.id)}>
                <summary>
                  {label(c)} · {money(c.price_minor)} ·{" "}
                  {String(v.price_approval || "pending")}
                </summary>
                <CommercialForm
                  key={version}
                  title="Edition readiness"
                  initial={{ ...v, variant_id: c.id }}
                  fields={[
                    options(
                      "tax_rule_id",
                      "Approved tax classification",
                      s.tax_rules.filter(
                        (t) =>
                          t.category ===
                            (c.format === "print" ? "physical" : "digital") &&
                          t.approved,
                      ),
                    ),
                    choice("price_approval", "Price basis", [
                      "pending",
                      "owner_approved",
                      "cost_verified",
                    ]),
                    f(
                      "approval_note",
                      "Fixed-price approval basis",
                      "textarea",
                    ),
                    ...(c.format === "print"
                      ? [
                          f(
                            "reference_height_mm",
                            "Reference height (mm)",
                            "number",
                          ),
                          f("material_g", "Slicer material (g)", "number"),
                          f("rights_verified", "Physical print-sale rights verified", "checkbox"),
                          f("rights_basis", "Physical print rights evidence", "textarea"),
                          f("machine_hours", "Slicer time (hours)", "number"),
                          f("labour_minutes", "Labour (minutes)", "number"),
                          f(
                            "estimate_source",
                            "Slicer evidence / revision",
                            "textarea",
                          ),
                          f(
                            "estimate_verified",
                            "Estimates verified for this size",
                            "checkbox",
                          ),
                          f("package_weight_g", "Packed weight (g)", "number"),
                          f(
                            "package_longest_mm",
                            "Longest packed dimension (mm)",
                            "number",
                          ),
                          f(
                            "manual_shipping",
                            "Require manual shipping quotation",
                            "checkbox",
                          ),
                        ]
                      : [
                          f(
                            "rights_verified",
                            "Underlying distribution rights verified",
                            "checkbox",
                          ),
                          f(
                            "rights_basis",
                            "Product-specific rights basis",
                            "textarea",
                          ),
                          options(
                            "licence_id",
                            "Approved licence version",
                            s.policies.filter(
                              (p) => p.approved && p.slug === "licence",
                            ),
                            "title",
                          ),
                          f(
                            "licence_notes",
                            "Product-specific licence notes",
                            "textarea",
                          ),
                        ]),
                    reason,
                  ]}
                  save={(v) => configure("variant", v)}
                >
                  <p>
                    Edition price and availability are managed in Catalogue →
                    Editions. Use Manufacturing cost assumptions and Artwork and model pricing above for calibrated height pricing.
                  </p>
                </CommercialForm>
              </details>
            );
          })}
        </>
      )}
      {tab === "Shipping" && (
        <>
          <p>
            One approved zone fee per order. Exact verified PIN coverage only.
            Oversized / fragile orders require review. Free and international
            shipping are disabled.
          </p>
          {s.zones.map((z) => (
            <details key={String(z.id)}>
              <summary>
                {String(z.name)} ·{" "}
                {z.approved ? money(z.rate_minor) : "Pending rate & limits"}
              </summary>
              <CommercialForm
                key={version}
                title="Zone rate & package limits"
                initial={{ ...z, courier_verified: (z.parcel_limits as Row)?.courier_verified,
                  courier_rounding: (z.parcel_limits as Row)?.rounding, courier_rounding_step_g: (z.parcel_limits as Row)?.rounding_step_g }}
                fields={[
                  f("name", "Zone name"),
                  f("rate_minor", "Flat order shipping charge (₹)", "money"),
                  f(
                    "price_inclusive",
                    "Shipping charge includes GST",
                    "checkbox",
                  ),
                  f(
                    "max_weight_g",
                    "Maximum packed order weight (g)",
                    "number",
                  ),
                  f(
                    "max_longest_mm",
                    "Maximum longest dimension (mm)",
                    "number",
                  ),
                  f("max_quantity", "Maximum standard quantity", "number"),
                  f(
                    "transit_min_days",
                    "Verified minimum transit days (optional)",
                    "number",
                  ),
                  f(
                    "transit_max_days",
                    "Verified maximum transit days (optional)",
                    "number",
                  ),
                  f("evidence", "Courier rate / service evidence", "textarea"),
                  ...(z.parcel_bands ? [f("courier_verified", "Courier divisor, weight bands and parcel limits verified", "checkbox"),
                    { ...f("courier_rounding_step_g", "Verified weight rounding"), options: [
                      { value: "1", label: "Round up to 1 g" }, { value: "500", label: "Round up to 500 g" }, { value: "1000", label: "Round up to 1 kg" }] },
                    f("courier_rounding", "Verified courier rounding rule", "textarea")] : []),
                  f("approved", "Owner approves rate and limits", "checkbox"),
                  reason,
                ]}
                save={(v) => configure("zone", v)}
              />
            </details>
          ))}
          <CommercialForm
            title="Explicit PIN coverage"
            fields={[
              f(
                "pin_list",
                "PIN codes (comma or whitespace separated)",
                "textarea",
              ),
              f("state_code", "Verified GST state code"),
              options("zone_id", "Zone", s.zones, "name"),
              f("evidence", "Courier verification source", "textarea"),
              f("serviceable", "Courier confirms serviceable", "checkbox"),
              f("approved", "Owner approves these PIN records", "checkbox"),
              reason,
            ]}
            save={(v) =>
              configure("pin", {
                ...v,
                pins: String(v.pin_list)
                  .split(/[\s,]+/)
                  .filter(Boolean)
                  .map((pin) => ({
                    pin,
                    state_code: v.state_code,
                    zone_id: v.zone_id,
                    evidence: v.evidence,
                    serviceable: v.serviceable,
                    approved: v.approved,
                  })),
              })
            }
          />
          <ul>
            {s.pins.map((p) => (
              <li key={String(p.pin)}>
                {String(p.pin)} · state {String(p.state_code)} ·{" "}
                {p.approved && p.serviceable
                  ? "Approved serviceable"
                  : "Blocked"}
              </li>
            ))}
          </ul>
        </>
      )}
      {tab === "Policies" && (
        <>
          <p>
            Drafts are private. Approval publishes a new immutable version.
            Review legal wording and underlying STL rights first; this is not
            professional legal advice.
          </p>
          {["privacy-policy", "terms", "shipping", "returns", "licence"].map(
            (slug) => {
              const p = s.policies.find((p) => p.slug === slug) || {};
              return (
                <details key={slug}>
                  <summary>
                    {slug} · version {String(p.version || 0)} ·{" "}
                    {p.approved ? "Approved" : "Draft"}
                  </summary>
                  <CommercialForm
                    key={version}
                    title="Review policy version"
                    initial={{ ...p, approved: false }}
                    fields={[
                      f("title", "Title"),
                      f("body", "Policy text", "textarea"),
                      f(
                        "approved",
                        "Owner / legal reviewer approves publication of this text",
                        "checkbox",
                      ),
                      reason,
                    ]}
                    save={(v) => configure("policy", { ...v, slug })}
                    submit="Save new version"
                  />
                </details>
              );
            },
          )}
        </>
      )}
      {tab === "Production" && (
        <>
          <p>
            Payment, production and fulfilment remain separate. Test jobs
            simulate operations and never release final paid deliverables.
          </p>
          {!ops.jobs.length && <p>No verified paid production jobs yet.</p>}
          {ops.jobs.map((j) => (
            <details key={String(j.id)}>
              <summary>
                {String(j.title)} · {String(j.mode)} ·{" "}
                {String(j.status).replaceAll("_", " ")}
              </summary>
              <CommercialForm
                key={version}
                title="Production schedule / status"
                initial={j}
                fields={[
                  choice("status", "Production state", [
                    "awaiting_payment",
                    "paid",
                    "queued",
                    "printing",
                    "post_processing",
                    "quality_check",
                    "ready_dispatch",
                    "delayed",
                    "failed",
                    "rework",
                    "cancelled",
                  ]),
                  f("material", "Material"),
                  f("priority", "Priority (lower first)", "number"),
                  f("estimated_hours", "Reviewed print hours", "number"),
                  f("estimated_material_g", "Reviewed filament (g)", "number"),
                  f("setup_minutes", "Setup allowance (minutes)", "number"),
                  f("estimates_verified", "Estimates verified", "checkbox"),
                  f("planned_start", "Planned start", "datetime-local"),
                  f(
                    "planned_completion",
                    "Planned completion",
                    "datetime-local",
                  ),
                  choice("qc_status", "Quality control", [
                    "pending",
                    "passed",
                    "failed",
                  ]),
                  reason,
                ]}
                save={(v) =>
                  commercial("production", { data: v }).then(refresh)
                }
              />
              {j.status === "ready_dispatch" && (
                <CommercialForm
                  title="Record actual dispatch"
                  fields={[
                    f("courier", "Courier name"),
                    f("tracking", "Tracking number"),
                    f("weight_g", "Packed weight (g)", "number"),
                    f("dimensions", "Package dimensions"),
                    f(
                      "dispatched_at",
                      "Actual dispatch date / time",
                      "datetime-local",
                    ),
                  ]}
                  save={(v) =>
                    commercial("dispatch", {
                      data: {
                        ...v,
                        job_id: j.id,
                        package_details: {
                          weight_g: v.weight_g,
                          dimensions: v.dimensions,
                        },
                      },
                    }).then(refresh)
                  }
                />
              )}
              {j.status === "dispatched" && (
                <CommercialForm
                  title="Confirm delivery"
                  fields={[
                    f(
                      "delivery_evidence",
                      "Verified delivery evidence",
                      "textarea",
                    ),
                  ]}
                  save={(v) =>
                    commercial("dispatch", {
                      data: { ...v, job_id: j.id, delivered: true },
                    }).then(refresh)
                  }
                />
              )}
              {!!j.fulfilment && (
                <p>
                  Courier: {String((j.fulfilment as Row).courier)} · Tracking:{" "}
                  {String((j.fulfilment as Row).tracking)}
                </p>
              )}
            </details>
          ))}
        </>
      )}
      {tab === "Finance & enquiries" && (
        <>
          <CommercialForm
            title="Issue test financial document"
            fields={[
              f("order_id", "Order UUID"),
              f("refund_id", "Processed refund reference (credit note only)"),
              f(
                "allocations_text",
                "Credit allocations JSON: index (zero-based), amount_minor (credit note only)",
                "textarea",
              ),
            ]}
            save={async (v) => {
              const result = await commercial("invoice", {
                ...v,
                allocations: v.allocations_text
                  ? JSON.parse(String(v.allocations_text))
                  : null,
              });
              setDocument(
                await commercial("document", {
                  order_id: v.order_id,
                  document_id: result.id,
                }),
              );
              refresh();
            }}
            submit="Issue / retrieve immutable document"
          >
            <p>
              Test documents are labelled NOT A TAX INVOICE. Live issuance
              requires accountant approval. Refund allocations must reconcile to
              the original invoice.
            </p>
          </CommercialForm>
          {document && <FinancialDocument document={document} />}
          <h3>Issued records</h3>
          <ul>
            {ops.documents.map((d) => (
              <li key={String(d.id)}>
                <button
                  onClick={async () => {
                    try {
                      setDocument(
                        await commercial("document", {
                          order_id: d.order_id,
                          document_id: d.id,
                        }),
                      );
                    } catch (e) {
                      setError((e as Error).message);
                    }
                  }}
                >
                  {String(d.number)} · {String(d.mode)} {String(d.kind)}
                </button>
              </li>
            ))}
          </ul>
          <h3>Payment review</h3>
          <ul>
            {ops.financial_reviews.map((r, i) => (
              <li key={i}>
                {String(r.order_id).slice(0, 8)} · {String(r.reason)}
              </li>
            ))}
          </ul>
          <h3>Notification issues</h3>
          <p>
            Safe connection failures retry through the existing worker.
            Uncertain SMTP delivery requires manual investigation; do not resend
            blindly.
          </p>
          <ul>
            {ops.email_issues.map((e) => (
              <li key={String(e.id)}>
                {String(e.event)} · {String(e.status)} · {String(e.error)}
              </li>
            ))}
          </ul>
          <h3>Contact enquiries</h3>
          {ops.enquiries.map((e) => (
            <details key={String(e.id)}>
              <summary>
                {String(e.name)} · {String(e.status)}
              </summary>
              <p>{String(e.email)}</p>
              <p className="policy-body">{String(e.message)}</p>
              <CommercialForm
                title="Enquiry triage"
                initial={e}
                fields={[
                  choice("status", "Status", ["new", "reviewed", "closed"]),
                ]}
                save={(v) => commercial("enquiry-status", v).then(refresh)}
              />
            </details>
          ))}
        </>
      )}
    </section>
  );
}
