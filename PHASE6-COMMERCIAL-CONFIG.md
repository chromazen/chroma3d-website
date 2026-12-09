# Phase 6 commercial configuration — 9 December 2026

Implementation of the owner's decision sheet dated 8 December 2026 and subsequent premium-pricing clarification. Proposed inputs are not production approvals. The matching frontend and Edge Functions have now been released **only to testing**; authorized QA emails and simulated Razorpay payments are distinct from real customer transactions. The official domain and production approvals are unchanged. Current release/test evidence: [PHASE6-PREFLIGHT.md](PHASE6-PREFLIGHT.md#current-technical-release).

## Owner price approval applied — 9 December 2026

The owner subsequently approved all recorded proposals and specifically instructed applying the four remaining price pairs, retaining Mahalakshmi, 18% GST, closed approval gates and Test Mode. `scripts/phase6-owner-approved-prices.sql` applied the following fixed GST-inclusive edition prices in the dedicated development database:

| Product | Printed | STL | Status |
|---|---:|---:|---|
| Mahalakshmi | ₹2,199 | ₹599 | Existing price and all settings unchanged |
| Bhuvaneshwari | ₹2,499 | ₹699 | Applied; owner-approved fixed price |
| Ram Darbar complete set | ₹4,999 | ₹1,299 | Applied; owner-approved fixed price |
| Lakshmi Narasimha | ₹2,999 | ₹899 | Applied; owner-approved fixed price |
| Venkateshwara | ₹2,799 | ₹799 | Applied; owner-approved fixed price |

Eight price-audit records capture the before/after values. The four products' existing Available=false settings remain unchanged. They are **priced but unavailable**, not unpriced. Tax, invoice, manufacturing-cost, shipping/PIN, rights/licence and policy-publication gates remain closed. The existing two working tax versions remain **18%, inclusive and unapproved**; owner acceptance of the numerical rate does not assert accountant verification of HSN/SAC, shipping or supply treatment.

Owner approval of the cost/shipping/policy/personal-use proposal batch is recorded independently of external evidence and release activation. The confirmed 80–100% premium engine and separate 40% contribution review remain unchanged. Proposed heights are accepted planning targets, not fabricated physical measurements or slicer verification. No new price calculation or automatic repricing was used.

Completed backup and native restore evidence is now recorded in Studio Desk's existing launch-evidence records without overwriting any owner-entered evidence. Focused tests cover all eight prices, unchanged Mahalakshmi/availability/business configuration, 18% GST, idempotency and complete rollback on an unexpected later price. The same transaction passed a hosted rollback rehearsal before commit. Price approval itself needed no schema migration or Edge Function change.

The subsequent catalogue correction uses migration `20261209110353_catalogue_worker_wakeup_without_mail.sql`: product changes must wake the existing authenticated worker independently of pending emails. All **37** migrations replay; **49/49** affected checks pass. Hosted revision 15 received HTTP 201 and exactly one READY testing-project hook build with zero pending emails. Browser and raw-HTML checks show the approved printed/STL prices, preserved unavailable editions, Product metadata, official-domain canonicals and testing-host noindex. Edge Function code, email restrictions, approvals and payment mode are unchanged. Details and exact deployment references are in the preflight.

## Historical configuration before subsequent owner price approval

- Mahalakshmi retains **₹2,199 printed / ₹599 STL**, unchanged availability and unchanged effective manufacturing settings. No actual edition price was changed.
- The four printed/STL price pairs above are now applied and owner-approved. Eight priced editions remain unavailable while the other release gates stay closed.
- Ram Darbar's **220 mm tallest height** is owner confirmed. Bhuvaneshwari/Narasimha **180 mm** and Venkateshwara **220 mm** remain proposed targets. No verified Mahalakshmi height was found; no geometry, manufacturing profile or active height pricing was overwritten.
- Narasimha and Venkateshwara mesh/physical validation are recorded as **owner confirmed complete**. Slicer, rights, shipping and commercial approval remain independent. No new physical/mesh validation was undertaken.
- Proposed rates: **₹25.79 + ₹4.21 per machine hour**, ₹150/hour active labour and finishing separately; **₹75/100/150** packaging; **₹50/order** overhead; **10%** material/machine contingency. PLA ₹1/g and electricity exclusion are preserved. Missing duration/weights/slices are not invented.
- **Pricing policy confirmed by the owner:** retain Phase 4's **80–100% premium markup**. The **40% minimum contribution-margin threshold** is a separate planning/review measure after applicable variable expenses, not a replacement pricing engine. Depreciation/general overhead remain in the allocated-cost reference and are excluded from the proposed contribution-expense classification. Merchant fees, actual variable-expense classification and commercial cost approval remain pending. No automatic repricing occurs.
- Planning counts whole-job mass/time once, separates active labour and finishing, applies one order overhead and explicit packaging. Declared sliced contingency is not added twice. Provisional gateway fees are solved against the GST-inclusive receipt with explicit fee-GST recoverability; integer-paisa rounding must still meet the target. Existing-price comparisons exclude output GST and flag insufficient margins without repricing. Merchant fees/input credits remain unverified.
- Four GST-inclusive 1/2/3 kg matrices: Chennai **89/129/169**, Tamil Nadu **149/239/319**, verified regional/metro **199/329/459**, rest of serviceable India **209/419/579** INR. No PIN approval was created. Remote/unknown destinations remain manual.
- Server parcel bands use measured packed versus volumetric weight, configurable divisor and verified upward rounding. Proposed limits: **3 kg / 40 × 30 × 30 cm**. Multi-item packing requires a manual order quotation; no combined box layout or per-item shipping fee is invented. Digital files have no physical shipping. [India Post's calculator](https://www.indiapost.gov.in/calculate-postage) did not establish an actual tariff/serviceability quotation in this task.
- Two **unapproved** tax versions: physical PLA **392640 / 18%**, candidate STL **998439 / 18%**, inclusive. Printing remains product-dependent. No job-work classification is inferred from an STL and no CAD/design-consulting offering was added. Registered identity/address/GSTIN are unchanged and the private address is not advertised as a pickup location.
- Ten private edition-review records separate intended physical/STL sales, owner-reported creation, validation and rights evidence. Platform, tier, source-image provenance, generation date, terms and attribution remain unset. Physical sale rights are checked separately from digital redistribution. Proposal editing never grants approval.
- Four **private, unapproved** draft versions: terms, shipping, returns and personal-use STL licence. They cover owner-supplied dispatch estimates, zero-charge cancellation before manufacture, fair defects/damage remedies, optional unboxing evidence, statutory rights, refund/access handling and support targets. Upstream licences take precedence. Grievance designation is pending. Existing factual privacy/contact drafts are preserved; no deletion/retention guarantee or legal review is invented.

## Evidence and limitations

Ram Darbar's **451.04 g / 41 h 7 m**, four figures/one plate, remains **owner-reported/unverified**. Existing `Pattabhisheka Ramar Full Set.3mf` SHA-256 `6eb3a38543e180991ea0e75e685c08fb6b37905494aaf8786c89792b4d35255d` has header-only slice-info, two plate previews and Anjaneya on plate 2. It does not substantiate the exact one-plate totals. The matching sliced export/process settings are needed.

Existing `Goddess Mahalakshmi 3MF.3mf` SHA-256 `5b7cd4265d16663ef5d56b4183a7a0a791df91b5fc0778a95ce64482c4641f0c` also has header-only slice-info. No authoritative mass/time or approved hosted profile was found. Other missing slices remain pending.

The two older manufacturing-review and premium-calibration regression fixtures now pass locally using the previously repaired inputs and source-bound, explicitly synthetic calibration data. This is not production slicer or physical validation.

## Historical configuration/backup record before the later technical release

- Verified dedicated `chroma3d-dev` / `mbilemzzpoxdwujyswfk`, Chroma3D's Org, Mumbai.
- Encrypted backup **2026-12-09T08-55-19-224Z** verified authenticated decryption/SHA-256: **2,001,882 database bytes, 41 Storage objects, 933 archive entries**. Backup and credentials remain outside Git. **Full database restore was not performed.**
- Applied `20261209084614_phase6_commercial_proposals.sql` and forward correction `20261209090511_phase6_parcel_height_and_review_guards.sql`: hosted/local ledger **31/31**. Applied both repeatable, audit-recorded proposal/draft scripts. Ten review records, four proposed-band zones, two pending tax rules and four additional pending policy versions exist. No customer/order/payment records were created.
- Forward review correction: dynamic height quotes lack reviewed three-dimensional packing, so new parcel bands require manual packing review rather than reusing base-size dimensions. Changed price/height proposals cannot inherit an earlier confirmed label. The already-applied first migration was not rewritten.
- After-state: original prices/availability unchanged; tax, invoice, cost, shipping and policy approvals false; live disabled; restricted test emails retained; **zero approved PINs** and **zero anonymous/customer execute grants** on planning/configuration RPCs. No secrets changed.
- Security Advisor retains intentional [deny-by-default RLS notices](https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy), public-content RPC [anonymous](https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable)/[authenticated](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable) warnings and [disabled leaked-password protection](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection). No new public configuration access was granted.

## Executed verification

**Latest technical verification:** 37 local/hosted migrations; frontend `bd042126dbfbc4c30923840fdd1b5aff4adf9380`, API v32, notification worker v8, stable testing deployment `dpl_2iFDnjA7E37bPn8WC93LqaJDmX8T`. The owner-price/scheduler follow-up passed 49 affected checks and all five rendered product-page checks. The preceding unchanged-runtime baseline passed all 83 focused regressions, both formerly incomplete SQL groups, TypeScript, Edge checks and build. Hosted rollback-only physical checkout/GST/shipping/print/studio/queue assertions preserve genuine prices and approvals. An actual ₹100 sandbox capture granted only a registered 284-byte synthetic STL; authorized download matched its SHA-256. Its ₹20/₹80 refunds preserved then revoked eligibility without duplicate records or emails. A separate ₹10 withheld-webhook/API-reconciliation/late-callback drill passed and was fully refunded; Test delivery was restored. Owner MFA, protected pricing/catalogue controls, customer login, persistent mixed-format cart and guest digital-item deduplication were verified. Genuine STL access remains locked in Test Mode. Detailed fresh versus historical browser/provider results and restore/remaining commercial acceptance boundaries are recorded in the preflight. The earlier execution record below is retained for provenance.

- **14/14** new proposal tests: 31-migration clean replay, margin/fee rounding, whole-job allocations, bands/volumetrics, authoritative cart totals, rights/approval gates, proposal status revision, price preservation, idempotency and private policy/configuration access. The premium regression also checks dynamic-height parcel denial.
- **52/52** lifecycle/access, payment signature/exception, email and backup regressions. Delivery/provider APIs are mocked; no new SMTP delivery or Razorpay transaction is claimed.
- `print_pricing.test.mjs`: material/quantity, changed/expired quotations, payment gates and isolation passed. `release_regressions.test.mjs`: both commercial/manufacturing-review and premium-calibration groups passed with rollback preservation.
- Catalogue/print/studio flows, accepted quotes, Test capture/refund, test invoices and fulfilment ran in isolated SQL using rollback-only approvals. Those synthetic rights/taxes/approvals were **not applied to hosted records**. No genuine purchased-file entitlement or tax invoice was issued.
- TypeScript, Edge Function checks and production build passed: **15 public pages / 10 sitemap entries**. Existing large Three.js chunk warning remains.
- Browser: **1440 × 1000** and **375 × 850**, no horizontal overflow; required-input blocking and planning-only result rendering passed. Temporary UI fixture used mocked delivery; hosted SQL independently verified the same **₹426 cost / ₹710 pre-tax** result. This is not hosted admin/browser acceptance. Temporary UI source was removed; screenshots are outside Git.
- Lifecycle functions were unchanged; no new independent-session concurrency claim is made. Prior Phase 5C evidence is retained.

## Release status and next actions

The original thirteen intended files were reviewed and committed as `b46e11c6b13e1bba6f3d2c5b4bde19e203d5328a`; premium/contribution clarification as `6d4fbd444989b0bb0a6ddd8615206b5a696d9bda`; technical acceptance/restore/security fixes as `5f785a0e9c69baebad10b1c9128af2749d7e142a`. All three were pushed to the feature branch. Pre-existing `.codex/`, `.cursor/` and `.gemini/` content is excluded and preserved.

New frontend controls and the matching planning command are now deployed to **https://chroma3d-website.vercel.app/** and the dedicated development Supabase project. No merge, live payment activation, official-domain or production Auth-setting change occurred. Production pricing/tax/shipping/licensing/policy approvals remain closed; they do not prevent isolated Test acceptance.

1. The four remaining price pairs and proposal batch now have owner approval. Do not request the same price, 18% working GST or premium-pricing decision again. Keep the other gates closed until explicitly activated with their required evidence.
2. Supply matching sliced exports/verified heights and actual product/packaging weights/boxes. Narasimha/Venkateshwara do not require another physical-validation cycle.
3. Verify courier tariffs, PIN coverage, divisor/rounding, merchant fee agreement and accountant GST/place-of-supply/shipping/invoice treatment.
4. Supply model-specific rights evidence; formally approve policies and designate the grievance officer. Production email expansion remains separate.
5. After the specific commercial inputs are approved, run the final normal physical checkout and print/studio quotation/payment/dispatch browser rehearsal. Isolated hosted SQL and shared gateway/SMTP/download acceptance already pass; do not describe them as a single completed commercial service-order execution. Native application-data/Storage-file restore passed; hosted platform reconstruction is not claimed. Follow the documented manufacturing/dispatch runbook without shipping test fixtures.

**Not production-ready.** Live Razorpay and official-domain/DNS cutover still require separate approval.
