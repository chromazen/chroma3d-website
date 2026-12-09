import { useEffect, useState } from "react";
import { CommercialForm, field as f, type Field } from "./CommercialForm";
import { commercial, money, type Row } from "./commercial";

type Settings = { costs: Row; products: Row[]; profiles: (Row & { anchors: Row[] })[]; material_rates?: Row[] };
const reason = f("reason", "Approval / change reason (at least 10 characters)");
const choice = (key: string, label: string, values: [string, string][]): Field => ({ key, label, options: values.map(([value,label]) => ({ value, label })) });

export default function PricingOperations({ ownerOrderAllocation = false }: { ownerOrderAllocation?: boolean }) {
  const [settings, setSettings] = useState<Settings>();
  const [version, setVersion] = useState(0);
  const [variantId, setVariant] = useState("");
  const [json, setJson] = useState("");
  const [message, setMessage] = useState("");
  const [importing, setImporting] = useState(false);
  const [error, setError] = useState("");
  useEffect(() => {
    let active = true;
    commercial<Settings>("pricing-settings").then(data => { if (active) { setSettings(data); setError(""); } })
      .catch(e => { if (active) setError(e.message); });
    return () => { active = false; };
  }, [version]);
  async function configure(area: string, data: Row) {
    await commercial("configure", { area, data, reason: data.reason });
    setVersion(v => v + 1);
  }
  if (!settings) return <p role="status">{error || "Loading manufacturing pricing…"}</p>;
  const product = settings.products.find(p => p.variant_id === variantId) || settings.products[0];
  const profiles = settings.profiles.filter(p => p.variant_id === product?.variant_id);
  function template() {
    if (!product) return;
    setMessage("");
    setJson(JSON.stringify({
      variant_id: product.variant_id, source_manifest: product.sources, model_revision: "", material: "PLA",
      reference_height_mm: null, min_height_mm: null, max_height_mm: null,
      infill: 10, slicer_version: "", printer_profile: "Bambu Lab X1 Carbon", nozzle_mm: null, layer_mm: null, walls: null,
      orientation: "", supports: "", build_x_mm: 250, build_y_mm: 250, build_z_mm: 250,
      reference_parts: (product.sources as Row[] || []).map(a => ({ name: a.name, width_mm: null, depth_mm: null, height_mm: null })),
      anchors: [{ height_mm: null, material_g: null, hours: null, segment: "",
        plate_count: 1, quantity: 1, includes_supports_and_plate_overhead: true, mass_includes_waste: true,
        package_weight_g: null, package_longest_mm: null, evidence: "", sliced_at: "", source_digest: "",
        verified: false, layout: (product.sources as Row[] || []).map(a => ({ part: a.name, plate: 1, x: null, y: null, z: 0, w: null, d: null, h: null })) }],
    }, null, 2));
  }
  return <>
    <section aria-label="Printing material rates">
      <h3>Customer-print material rates</h3>
      <p>PLA remains ₹1,000/kg. Other materials require an owner-reviewed cost and approval before a quotation can be issued. These are material costs, not selling prices.</p>
      {settings.material_rates ? <>
        {settings.material_rates.map(rate => <p key={String(rate.material)}>{String(rate.material)} · {money(rate.cost_minor_per_kg)}/kg · {rate.approved ? "Approved" : "Awaiting approval"} · revision {String(rate.revision)}</p>)}
        <CommercialForm key={`material-${version}`} title="Review a material rate" submit="Save material rate" save={v => configure("material_rate", v)} fields={[
          { ...f("material", "Material name (for example PETG or ABS)"), required: true },
          { ...f("cost_minor_per_kg", "Verified material cost / kg (₹)", "money"), required: true },
          f("approved", "Approve this material rate for quotations", "checkbox"), reason,
        ]} />
      </> : <p role="status">Material-rate controls await the local database migration. No new rates have been approved.</p>}
    </section>
    <p>Original sculptures use 80–100% markup on fully allocated pre-tax cost; default 100%. At 100% markup, gross margin is 50% before tax. This is a planning target, not guaranteed net profit. Existing edition prices change only with explicit reference-price approval.</p>
    <CommercialForm key={`cost-${version}`} title="Manufacturing cost assumptions" initial={settings.costs} save={v => configure("costs", v)} fields={[
      f("equipment_basis_minor", "Printer + plate basis incl. GST (₹)", "money"), f("productive_life_hours", "Productive life assumption (hours)", "number"),
      f("maintenance_minor_per_hour", "Maintenance / hour (₹)", "money"), f("consumables_minor_per_hour", "Consumables / hour (₹)", "money"),
      f("labour_minor_per_hour", "Labour / hour (₹)", "money"), f("preparation_minutes", "Preparation / plate (minutes)", "number"), f("postprocess_minutes", "Post-processing / unit (minutes)", "number"),
      f("finishing_minor", "Finishing / unit (₹)", "money"), f("packaging_minor", "Packaging / unit (₹)", "money"), f("overhead_minor", ownerOrderAllocation ? "Overhead / whole job (₹)" : "Allocated overhead / unit (₹)", "money"), f("other_minor", "Other approved cost / unit (₹)", "money"),
      f("waste_bps", "Waste not already sliced (%)", "percent"), f("failure_bps", ownerOrderAllocation ? "Material and machine contingency (%)" : "Failure allowance instead of waste (%)", "percent"), f("allowance_note", "Allowance method; avoid duplicated sliced waste", "textarea"),
      f("markup_bps", "Premium markup (80–100%)", "percent"), choice("rounding_minor", "Round pre-tax price upward", [["1","Nearest paisa"],["5000","₹50"],["10000","₹100"]]),
      choice("payment_fee_policy", "Payment fee allocation", [["pending","Pending decision"],["excluded","Explicitly excluded"],["pretax_percentage","Approved fee on pre-tax product receipt only"]]),
      f("payment_fee_bps", "Approved processing fee (%)", "percent"), f("payment_fee_fixed_minor", "Approved fixed processing fee (₹)", "money"),
      f("allocation_note", "Cost allocation / exclusions and approval basis", "textarea"), f("approved", "Owner approves these explicit cost assumptions", "checkbox"), reason,
    ]}>
      <p>PLA ₹1/g. Provisional depreciation {money(settings.costs.machine_minor_per_hour)}/hour, derived from the equipment basis and productive life. Electricity is excluded by owner decision, not measured at zero. Enter zero only for a reviewed exclusion. Fee allocation here does not cover GST or shipping receipts.</p>
    </CommercialForm>
    {error && <p role="alert">{error}</p>}
    <label className="form-stack">Physical product<select value={String(product?.variant_id || "")} onChange={e => { setVariant(e.target.value); setJson(""); setMessage(""); }}>
      {settings.products.map(p => <option value={String(p.variant_id)} key={String(p.variant_id)}>{String(p.name)} · {String(p.state).replaceAll("_", " ")}</option>)}
    </select></label>
    {product && <>
      <p><strong>{String(product.state).replaceAll("_", " ")}</strong> · Existing price {money(product.price_minor)} · {product.available ? "Edition enabled" : "Edition unavailable"}</p>
      {!!product.historical_reference && <p>Ram Darbar’s historical 220 mm / 451 g / 41 h entire-set slice has unverified infill. Material plus depreciation alone is ₹1,508.39. It is neither a complete cost nor an approved price/calibration.</p>}
      <details><summary>Import model-specific Bambu Studio estimates</summary>
        <p>Import normalized JSON from reviewed slices of one complete unit/set. Include actual original-file SHA-256 hashes, dimensions, 10% or 15% infill, process/orientation settings, support envelopes and total plate overhead. Verify the reference and both height boundaries. Interpolation requires the same segment and plate count. Each profile is an immutable new revision.</p>
        <button type="button" onClick={template}>Prepare JSON template for this model</button>
        <label className="form-stack">Load estimate JSON<input type="file" accept=".json,application/json" onChange={async e => {
          const file = e.target.files?.[0]; if (!file) return;
          try { if (file.size > 1_000_000) throw Error("Use an estimate JSON smaller than 1 MB.");
            const text = await file.text(); JSON.parse(text); setJson(text); setMessage("");
          } catch (e) { setMessage((e as Error).message); }
        }} /></label>
        <form className="form-stack" onSubmit={async e => {
          e.preventDefault(); const data = new FormData(e.currentTarget); setImporting(true); setMessage("");
          try { const parsed = JSON.parse(json);
            if (parsed.variant_id !== product.variant_id) throw Error("This file belongs to a different product. Prepare the matching model template.");
            const digest = [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(json)))].map(n => n.toString(16).padStart(2,"0")).join("");
            const anchors = (parsed.anchors as Row[]).map(a => ({ ...a, source_digest: a.source_digest || digest }));
            await configure("pricing_profile", { ...parsed, anchors, approved: data.has("approved"), reason: data.get("reason") });
            setMessage("Calibration revision saved. Select it below and approve allocations before enabling size pricing.");
          } catch (e) { setMessage((e as Error).message); } finally { setImporting(false); }
        }}>
          <label>Normalized slicing data<textarea rows={15} value={json} onChange={e => setJson(e.target.value)} spellCheck={false} required /></label>
          <label><input type="checkbox" name="approved" /> I verified the source hashes, every slice, process settings and full-set layout</label>
          <label>Import / approval reason<input name="reason" minLength={10} required /></label>
          <button className="primary" disabled={importing || !json}>Save calibration revision</button>
          <p role="status">{message}</p>
        </form>
      </details>
      <CommercialForm key={`art-${version}-${product.variant_id}`} title="Artwork and model pricing" initial={product} save={v => configure("pricing_product", v)} fields={[
        choice("active_profile_id", "Reviewed manufacturing profile", profiles.map(p => [String(p.id),`Revision ${p.revision} · ${p.infill}% · ${p.model_revision} · ${p.approved ? "verified" : "draft"}`])),
        f("development_minor", "Original sculpt / development total allocation (₹)", "money"), f("expected_sales", "Approved allocation across expected units", "number"),
        f("artistic_minor", "Artistic value / unit (₹)", "money"), f("rights_minor", "Approved licence / rights / unit (₹)", "money"), f("customization_minor", "Customization / unit (₹)", "money"),
        f("artwork_note", "Artistic / rights allocation and evidence", "textarea"), f("artwork_approved", "Owner approves these product-specific allocations", "checkbox"),
        f("retail_markup_bps", "Product markup override (80–100%, blank uses default)", "percent"),
        f("override_height_mm", "Optional curated-price height (mm)", "number"), f("override_pretax_minor", "Optional curated pre-tax price (₹)", "money"),
        f("override_reason", "Curated-price approval reason", "textarea"), f("override_outside_band_approved", "Explicitly approve curated price outside 80–100% markup", "checkbox"), reason,
      ]}><p>Development is allocated across expected units. A saved change pauses size pricing until re-approved. Curated prices apply only to their approved exact height and require revalidation after cost or profile changes.</p></CommercialForm>
      <CommercialForm key={`preview-${version}-${product.variant_id}`} title="Review and activate height pricing" initial={{ variant_id: product.variant_id }} save={v => configure("pricing_activate", v)}
        preview={async v => { const r = await commercial<{ cost: Row; estimate: Row }>("pricing-preview", { variant_id: product.variant_id, height_mm: String(v.height_mm || "") });
          return `Cost ${money(r.cost.allocated_cost_minor)} · pre-tax ${money(r.cost.target_pretax_minor)} · markup ${(Number(r.cost.effective_markup_bps)/100).toFixed(2)}% · gross margin ${(Number(r.cost.gross_margin_bps)/100).toFixed(2)}%. Slicer-calibrated estimate: ${r.estimate.material_g} g / ${r.estimate.machine_hours} h. Components (paise): ${JSON.stringify(r.cost.components)}. Electricity excluded; depreciation provisional.`; }}
        fields={[f("height_mm", "Height for recommendation preview (mm)", "number"), f("apply_reference_price", "Replace the catalogue reference price with the approved recommendation", "checkbox"), f("make_available", "Also make the edition available if priced", "checkbox"), reason]}>
        <p>Activation uses the saved profile and allocations. GST classification must be accountant-approved. If the new reference price differs, explicitly approve its replacement or save a reviewed curated price first. Availability changes only when checked. Shipping, policy and checkout gates remain independent.</p>
      </CommercialForm>
      {profiles.length > 0 && <details><summary>Calibration history ({profiles.length})</summary>{profiles.map(p => <p key={String(p.id)}>Revision {String(p.revision)} · {String(p.model_revision)} · {String(p.infill)}% infill · {(p.anchors || []).map(a => `${a.height_mm} mm: ${a.material_g} g / ${a.hours} h / ${a.plate_count} plate(s)`).join("; ")}</p>)}</details>}
    </>}
  </>;
}
