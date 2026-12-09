import { useState } from "react";
import { commercial, money, type Row } from "./commercial";
import { CommercialForm, field as f } from "./CommercialForm";

const reason = { ...f("reason", "Reason for this change"), required: true };
type Props = { defaults: Row; variants: Row[]; zones: Row[]; refresh: () => void };

export default function CommercialPlanning({ defaults, variants, zones, refresh }: Props) {
  const [result, setResult] = useState<Row>();
  const packaging = (defaults.packaging_minor || {}) as Row;
  const launchEvidence = (defaults.launch_evidence || {}) as Row;
  const grievance = typeof defaults.grievance_officer === "object" && defaults.grievance_officer
    ? defaults.grievance_officer as Row : {};
  const save = async (area: string, data: Row) => {
    await commercial("configure", { area, data, reason: data.reason });
    refresh();
  };
  return <details className="commercial-card">
    <summary>Launch settings · decisions and evidence</summary>
    <p>{defaults.owner_proposal_approved ? "Owner decisions are approved. Remaining verification and publication controls are separate." : "Operating decisions await owner review."} Saving these records does not change store prices, approve GST or licensing, enable a PIN code, or activate payments.</p>
    <details>
      <summary>Manufacturing assumptions and contribution review</summary>
      <p>Premium pricing retains its approved 80–100% markup. The separate 40% contribution threshold reviews revenue after variable expenses; it never replaces premium pricing or changes an edition price. Machine hours are not active labour hours.</p>
      <details><summary>Review or edit operating assumptions</summary>
      <CommercialForm title="Operating assumptions" initial={{ ...defaults,
        standard: packaging.standard, large: packaging.large, set: packaging.set }}
        submit="Save proposed rates" save={data => save("planning_defaults", { ...data,
          packaging_minor: { standard: data.standard, large: data.large, set: data.set } })}
        fields={[
          f("machine_depreciation_minor_per_hour", "Machine depreciation / hour (₹)", "money"),
          f("machine_maintenance_minor_per_hour", "Maintenance and consumables / hour (₹)", "money"),
          f("labour_minor_per_hour", "Active labour / hour (₹)", "money"),
          f("finishing_minor_per_hour", "Manual finishing / hour (₹)", "money"),
          f("standard", "Single-statue packaging (₹)", "money"), f("large", "Large-statue packaging (₹)", "money"),
          f("set", "Complete-set packaging (₹)", "money"), f("overhead_minor_per_order", "Overhead / order (₹)", "money"),
          f("contingency_bps", "Material and machine contingency (%)", "percent"),
          f("gateway_fee_bps", "Provisional gateway fee (%)", "percent"),
          f("gateway_fee_gst_bps", "Provisional GST on gateway fee (%)", "percent"), reason,
        ]}>
        <p>PLA ₹1/g. Electricity excluded by owner decision. Combined machine cost is depreciation plus maintenance; no additional machine charge is added. Owner-approved assumptions remain distinct from measured labour and account-verified gateway charges.</p>
      </CommercialForm>
      </details>
      <CommercialForm title="Compare a complete job" submit="Calculate planning estimate"
        busyText="Calculating…" successText="Planning comparison ready. No settings were saved."
        initial={{ packages: 1, packaging: "standard", output_gst_bps: 1800 }}
        fields={[
          { ...f("material_g", "Whole-job sliced filament (g)", "number"), required: true },
          { ...f("machine_hours", "Whole-job print duration (hours)", "number"), required: true },
          { ...f("active_minutes", "Active human labour (minutes)", "number"), required: true },
          { ...f("finishing_minutes", "Manual finishing (minutes)", "number"), required: true },
          { ...f("packaging", "Packaging type"), options: [
            { value: "standard", label: "Single statue" }, { value: "large", label: "Large statue" }, { value: "set", label: "Complete set" }], required: true },
          { ...f("packages", "Packages for this whole job", "number"), required: true },
          f("sliced_contingency_included", "Slice already includes the full waste/reprint contingency", "checkbox"),
          f("include_gateway_fee", "Include provisional gateway expenses in the comparison", "checkbox"),
          f("output_gst_bps", "Working output GST (%)", "percent"),
          f("reference_price_minor", "Optional GST-inclusive revenue for this whole job (₹)", "money"),
          f("fee_gst_recoverable", "Accountant permits recovery of GST on the gateway fee", "checkbox"),
        ]} save={async data => { setResult(undefined); setResult(await commercial("planning-preview", { data })); }} />
      {result && <div role="status">
        <p><strong>Provisional · cannot be paid</strong></p>
        <dl className="readiness-list">
          {Object.entries(result.components as Row).map(([key, value]) => <div key={key}><dt>{key}</dt><dd>{money(value)}</dd></div>)}
          <div><dt>Gateway fee allocation</dt><dd>{money(result.gateway_fee_minor)}</dd></div>
          <div><dt>Allocated-cost reference before GST</dt><dd>{money(result.target_pretax_minor)}</dd></div>
          <div><dt>Proposed variable expenses</dt><dd>{money(result.contribution_variable_cost_minor)}</dd></div>
          <div><dt>40% contribution review reference before GST</dt><dd>{money(result.contribution_reference_pretax_minor)}</dd></div>
        </dl>
        <p>Contribution uses revenue excluding output GST. Proposed variable expenses exclude depreciation and general overhead; those remain in the allocated-cost reference. Actual expense classification and merchant fees need review. {result.gateway_expenses_included ? "Provisional gateway expenses are included." : "Gateway expenses are excluded, so this is an incomplete contribution comparison."}</p>
        {result.reference_contribution_margin_bps != null && <p><strong>{result.contribution_review_required ? "Below the 40% contribution threshold — review required." : "Provisional contribution comparison meets the 40% threshold."}</strong> Contribution at the comparison price: {(Number(result.reference_contribution_margin_bps) / 100).toFixed(2)}%. This is not commercial approval. No price was changed.</p>}
      </div>}
    </details>
    <details>
      <summary>Edition decisions, packing and rights evidence</summary>
      {variants.filter(v => Object.keys((v.release_review || {}) as Row).length > 0).map(v => {
        const review = v.release_review as Row;
        return <details key={String(v.variant_id)}>
          <summary>{String(v.product_name)} · {v.format === "print" ? "Printed" : "STL"} · {money(review.proposed_price_minor)} · {String(review.price_status).replaceAll("_", " ")}</summary>
          {v.format === "print" && <p>Physical validation: {String(review.physical_validation).replaceAll("_", " ")}. Slicer: {String(review.slicer_status).replaceAll("_", " ")}. Target height: {review.target_height_mm ? `${review.target_height_mm} mm (${String(review.height_status).replaceAll("_", " ")})` : "No verified height found; unchanged"}.</p>}
          {!!review.manufacturing_evidence && <p>Saved manufacturing evidence: {String((review.manufacturing_evidence as Row).summary)}. This is separate from physical measurements and commercial release.</p>}
          {!!review.rights_evidence_note && <p>{String(review.rights_evidence_note)}</p>}
          {Array.isArray((review.packaging_proposal as Row | undefined)?.envelopes) && <p>Unverified protective-envelope proposal: {((review.packaging_proposal as Row).envelopes as Row[]).map(p => `${p.length_cm} × ${p.width_cm} × ${p.height_cm} cm`).join("; ")}. Actual packed weights and the outer parcel still need measurement.</p>}
          {!!review.slicer_evidence_note && <p>{String(review.slicer_evidence_note)}</p>}
          <CommercialForm title="Record proposed edition details" initial={{ ...review, variant_id: v.variant_id }} submit="Save review inputs"
            save={data => save("release_review", { ...data, variant_id: v.variant_id })}
            fields={[
              f("proposed_price_minor", "Proposed GST-inclusive edition price (₹)", "money"),
              ...(v.format === "print" ? [f("target_height_mm", "Target tallest height (mm)", "number"),
                f("product_weight_g", "Measured product weight (g)", "number"), f("packaging_weight_g", "Measured packaging weight (g)", "number"),
                f("packed_length_cm", "Packed length (cm)", "number"), f("packed_width_cm", "Packed width (cm)", "number"), f("packed_height_cm", "Packed height (cm)", "number")] : []),
              f("reference_provenance", "Original reference-image provenance", "textarea"),
              f("generation_platform", "Generation platform"), f("subscription_tier", "Subscription tier at generation"),
              f("generation_date", "Generation date", "date"), f("terms_evidence", "Applicable terms and supporting rights evidence", "textarea"),
              f("attribution", "Attribution requirements", "textarea"), f("third_party_restrictions", "Third-party / upstream licence restrictions", "textarea"), reason,
            ]}>
            <p>Physical-sale permission and STL redistribution permission require separate evidence. No rights approval is granted here. Actual owner-approved prices are managed separately in Catalogue → Editions.</p>
          </CommercialForm>
        </details>;
      })}
    </details>
    <details>
      <summary>Shipping charges · courier evidence and PIN coverage</summary>
      <p>Owner-approved charges are Chroma3D's customer tariffs. Courier verification and destination coverage remain separate. Unknown PIN codes and unreviewed multi-item parcels need a manual quotation. Digital files have no shipping.</p>
      {!!launchEvidence.courier_tariff_source_verified && <p>Published retail base tariffs have been recorded from <a href="https://www.indiapost.gov.in/mail%26Parcel/mailproducts/domesticservices/speedpostparceldomestic" target="_blank" rel="noreferrer">India Post</a>. {launchEvidence.volumetric_divisor_verified ? "The official calculator supports divisor 5000 and local service for PIN 600033; neither shipping nor wider coverage is activated. Package measurements and weight rounding remain unverified." : "Package measurements, divisor/rounding confirmation and exact PIN coverage remain separate."}</p>}
      {zones.filter(z => Array.isArray(z.parcel_bands)).map(z => {
        const bands = z.parcel_bands as Row[], limits = z.parcel_limits as Row;
        return <details key={String(z.id)}><summary>{String(z.name)}</summary><CommercialForm title={String(z.name)} submit="Save proposed bands"
          initial={{ rate1: bands[0]?.rate_minor, rate2: bands[1]?.rate_minor, rate3: bands[2]?.rate_minor, ...limits }}
          fields={[f("rate1", "Up to 1 kg, GST-inclusive (₹)", "money"), f("rate2", "Above 1 to 2 kg (₹)", "money"),
            f("rate3", "Above 2 to 3 kg (₹)", "money"), f("length_cm", "Maximum length (cm)", "number"),
            f("width_cm", "Maximum width (cm)", "number"), f("height_cm", "Maximum height (cm)", "number"),
            f("volumetric_divisor", "Provisional volumetric divisor", "number"), reason]}
          save={data => save("parcel_bands", { ...data, id: z.id,
            parcel_bands: [1000, 2000, 3000].map((up_to_g, i) => ({ up_to_g, rate_minor: data[`rate${i + 1}`] })),
            parcel_limits: { ...limits, length_cm: data.length_cm, width_cm: data.width_cm, height_cm: data.height_cm, volumetric_divisor: data.volumetric_divisor } })} /></details>;
      })}
    </details>
    <details>
      <summary>Grievance officer · {grievance.status === "designated" ? "designation recorded" : "formal designation needed"}</summary>
      <p>Business ownership does not automatically designate a grievance officer. Record the person's approved business contact and the explicit designation here. Saving does not publish policies or open purchasing.</p>
      <CommercialForm title="Grievance designation" submit="Save designation record" initial={grievance}
        fields={[f("name", "Designated person's name"), f("email", "Grievance contact email"),
          f("phone", "Grievance business phone (optional)"), f("designation_reference", "Explicit owner designation / evidence", "textarea"),
          { ...f("status", "Designation status"), options: [{value:"pending_designation",label:"Pending formal designation"},{value:"designated",label:"Explicitly designated"}] }, reason]}
        save={data => save("planning_defaults", { grievance_officer: { name:data.name, email:data.email, phone:data.phone,
          designation_reference:data.designation_reference, status:data.status }, reason:data.reason })} />
    </details>
  </details>;
}
