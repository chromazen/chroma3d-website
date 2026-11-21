# Phase 4 pricing — development implementation

Branch: `codex/phase4-premium-pricing`. Development project: `mbilemzzpoxdwujyswfk` only.
No Git push, merge, Vercel release, live payment activation or official-domain change.

## Owner workflow

1. Studio desk → Operations → Costing → Manufacturing cost assumptions.
2. Enter and document missing costs, allowance method and fee treatment. Explicit zero means an approved exclusion. Save approval only after review.
3. Choose a physical product. Prepare its JSON template and fill it from reviewed Bambu Studio slices. Native 3MF/G-code parsing and automatic slicing are not implemented.
4. Import the normalized estimate JSON. It must match the actual original STL hashes. Supply the reference geometry, controlled 10% or 15% infill, nozzle/layer/walls, orientation/support settings, and verified reference and range-boundary slices.
5. Each anchor covers one entire unit/set, every figure exactly once, all plate envelopes, total filament/time including supports and plate overhead, package limits, source evidence/date and verification. Keep orientation/support/plate regimes in distinct segments. No extrapolation is allowed.
6. Select the immutable profile revision. Approve development allocation across expected units, artistic value, rights and customization. Review the recommendation at a height.
7. Approve GST treatment separately. Enable height pricing explicitly. Reference catalogue price and availability change only when their respective checkboxes are selected. Existing fixed prices are otherwise preserved.

## Financial contract

- PLA: ₹1/g. Equipment basis: ₹154,719.99 inclusive of GST. Planning life: 6,000 productive hours. Provisional depreciation: ₹25.79/hour.
- Electricity is excluded by owner instruction, not measured at zero.
- Newly generated physical prices use 80–100% markup, default 100%, on fully allocated pre-tax cost. A 100% markup is a 50% gross margin; neither guarantees net profit.
- Postgres NUMERIC arithmetic; upward rounding to paise, ₹50 or ₹100. One documented waste/failure allowance; sliced waste cannot be counted again.
- Optional payment fees apply only to the explicitly approved pre-tax product receipt scope: `P = (C + fixed) × (1 + markup) / (1 − fee_rate × (1 + markup))`. This does not claim to allocate fees on GST/shipping receipts. Exclude fees or approve this limited allocation deliberately.
- Original sculptures include approved development, artistic, rights and customization allocations. Customer printing excludes original sculpt development/artistic/rights charges; separately approved repair/setup allocation is supported. Studio project design quotations and 50/50 milestones remain manual.
- Curated prices apply to an exact height. Show effective markup/margin to administrators; outside-band overrides require approval and a reason. Cost/profile changes require revalidation.
- Height quotes expire after 15 minutes. Model hashes, configuration revisions, tax settings and profile changes invalidate unaccepted prices. Accepted order lines, quotations and milestone monetary terms are immutable. Customer responses never contain internal cost components or markup.
- Physical height is the tallest figure; all figures scale together. Separate heights remain separate cart lines. Digital editions retain fixed prices and existing private-download authorization.
- Print hours sum across sequential plates/units. No queue dates are promised; existing one-printer scheduling and QC remain independently reviewed.

## Current readiness and exact inputs still needed

No actual calibration, artistic allocation or missing cost was invented or approved. Existing Mahalakshmi prices remain ₹2,199 printed / ₹599 STL; the other products remain unpriced.

- Verified model revisions/dimensions and complete-unit slices at reference and range boundaries, for 10%/15% profiles as applicable; trusted source files/estimates and layout/support/orientation evidence.
- Maintenance, consumables, labour rate and preparation/postprocessing minutes, finishing, packaging, overhead, other costs; documented waste/reprint policy and payment-fee allocation.
- Per-sculpture development cost, expected allocation units, artistic value, rights/licensing and customization allocations, with approval notes.
- Accountant-approved physical/printing classifications, effective GST rates and treatment. Existing shipping/serviceability, policy, rights and live-launch approvals remain separate gates.

Ram Darbar’s historical 220 mm / 451 g / 41 h / 0.12 mm entire-set estimate has unknown infill. ₹1,508.39 is material plus depreciation only. It is stored solely as an unverified historical reference.

## Verification

- Six development migrations; local versions match hosted history. All 26 new/final function bodies match their version-controlled definitions.
- Rolled-back premium-pricing tests cover arithmetic, calibrated interpolation, full-set scaling, controlled infill, source identity, layout limits, discontinuities, expiry/cache/staleness, price tampering, immutable checkout and privilege isolation. Fixtures leave no calibration/quote rows behind.
- Commercial regression covers engineering print quotations, stale-offer refusal, accepted-quote/milestone immutability, existing studio milestones, queue/fulfilment, invoices/refunds and shipping/tax gates. No provider payments are made.
- Existing 28 payment/email/backup unit tests, hosted commercial/pricing denial checks, prerender/SEO tests, TypeScript, Deno checking and production build pass.
- Owner completed private MFA; protected pricing controls rendered. Browser checks cover 375px mobile, intermediate layout and 1440px desktop, complete-set 3D controls and mm/cm conversion. Positive live catalogue height pricing remains gated pending real calibration/cost/tax approval; positive pricing/checkout paths were verified with rollback-only SQL fixtures.
- Security advisor: private tables intentionally deny client access through RLS with no policies; approved-only public commerce reader remains intentional. Existing leaked-password protection warning remains: https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection .
