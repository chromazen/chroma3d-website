# Commercial operations — development handoff

Environment: `mbilemzzpoxdwujyswfk` (Chroma3D), Razorpay **Test Mode**, testing website `https://chroma3d-website.vercel.app`. No official-domain changes. Source branch: `codex/phase3-commercial-operations`.

## Protected owner controls

Sign in at `/admin`, complete MFA, then open **Operations**. Catalogue → Editions continues to manage fixed prices and availability.

- **Readiness:** commercial gates, release-hook status, recorded accountant/legal/backup evidence.
- **Business & GST:** verified registered identity is stored privately. Registered address is not a public pickup location. Tax classifications and invoice approvals remain unset. NIC is not HSN/SAC. The older Udyam GST entry needs owner review.
- **Costing:** PLA ₹1/g and 40% target margin. Missing allocation values stay blank. Price = allocated cost / 0.60 before applicable tax. Applying the target is an explicit separate choice requiring approved costs, a verified reference-size slicer estimate and approved tax treatment. Existing Mahalakshmi fixed prices are preserved.
- **Shipping:** documented rates and order package limits, then exact serviceable PINs. One shipping charge per order. No free/international shipping. Height changes, unverified packages and unsupported destinations require review.
- **Policies:** private review drafts. Save a new approved version only after owner/legal approval. Approved versions are immutable. Public pending pages show no draft legal text.
- **Production:** payment-gated schedules; one actual manufacturing resource, no overlapping reservations or simultaneous printing jobs. QC, full milestone balance and separate dispatch evidence are required. Test jobs are simulations.
- **Finance & enquiries:** immutable sequential test documents, original-line refund allocations, notification errors and private contact enquiries. No genuine tax invoices for sandbox payments.

## Customer service workflows

Customers save billing details in their print/project record. Admin issues a reviewed, expiring, versioned quotation with approved tax and serviceability. Standard print payment is 100%; studio defaults to 50/50. Negotiated milestones must sum exactly to the quotation total. A customer accepts the quoted terms, then requests a server-priced Razorpay link. Browser success alone never verifies payment.

Private final deliverables require verified **live** milestone payments and QC. Test payments never release purchased files. Store digital licences require individually verified underlying rights and a specific approved licence version. Full processed refunds revoke future download entitlement for the affected purchase; partial refunds retain access and flag review. Existing signed links last at most their short expiry.

## Financial gates

Accountant decisions still required: category-specific HSN/SAC and rates; inclusive pricing treatment; shipping/bundled-supply treatment; place of supply for exceptions; advance receipt/time-of-supply requirements; applicable invoice/e-invoice requirements. The invoice foundation does not substitute for these approvals. Studio final invoices require all milestones; advance-tax documentation must be agreed before launch.

Test documents use a separate numbered series and conspicuous **NOT A TAX INVOICE** label. Issued bodies cannot be edited. Credit notes allocate the actual provider-processed refund to original invoice lines, reject duplicate/over-credited lines and reconcile rounding. Corrections require an audited financial workflow rather than editing an issued record.

## Notifications and publishing

Existing Gmail worker/outbox is reused. Safe failures retry; ambiguous SMTP DATA acknowledgement is marked unknown for investigation, not blindly resent. Recipient restrictions remain owner and customer1/customer2. “Delivered” in the queue means SMTP accepted, not proof the recipient read the message. The QA contact enquiry was accepted by Gmail once.

Published product/media/edition and approved-policy changes increment a rebuild revision. A cron worker can call a Vault-stored hook restricted to this Vercel testing project. **The hook is deliberately disabled until the same source is released to a verified Git branch.** Enabling a main-branch hook before releasing this implementation could redeploy older code. “Build requested” is not “deployment verified.” After release, configure the branch-specific Vercel hook privately under Readiness, publish a safe draft fixture, verify raw HTML/metadata/sitemap, unpublish it and verify removal. No source edits per new product are needed.

## Backup and recovery

Supabase Free does not provide automatic platform backups/PITR. Database backups do not contain Storage object bytes. See [Supabase backups](https://supabase.com/docs/guides/platform/backups).

`scripts/backup.mjs` exports a PostgreSQL custom dump and every Storage object separately, with an encrypted manifest, SHA-256 hashes and AES-256-GCM authentication. Secrets are supplied privately through process environment; never commit them. Use an encrypted/offline private destination outside this repository, retain multiple generations and keep the recovery passphrase separately. Run an export before schema changes and after material catalogue/file changes; record an owner-approved recurring schedule before launch.

Required private environment: `CHROMA_BACKUP_DATABASE_URL` (exact project), `CHROMA_BACKUP_SERVICE_KEY`, `CHROMA_BACKUP_PASSPHRASE` (20+ characters). Install compatible PostgreSQL 17 client tools. Do not put values in shell history.

```powershell
node scripts/backup.mjs export PRIVATE_NEW_BACKUP_DIRECTORY
node scripts/backup.mjs restore-files BACKUP_DIRECTORY NEW_PRIVATE_RESTORE_DIRECTORY
```

Restore-files decrypts and verifies hashes; it does **not** import into a database or overwrite cloud files. Inspect the encrypted manifest after private restoration. Restore the dump using `pg_restore` only into an isolated empty, compatible Supabase/local test environment. Restore Storage bytes into matching private/public bucket configurations using the supported Storage API; a database dump of Storage metadata alone is insufficient. Verify object counts/hashes, RLS, owner MFA, customer isolation and a signed download before declaring recovery proven. Never restore into the active development/official database as a test.

The encryption/file-restore roundtrip, tamper rejection and traversal protection are tested. **A full database export and test database restore are not verified:** `pg_dump`, `pg_restore` and `psql` are unavailable here. No paid backup service was created. Record real backup/restore evidence only after performing it.

## Verification and release gates

Run:

```powershell
npm.cmd run build
node --test supabase/tests/razorpay.test.mjs supabase/tests/notifications.test.mjs supabase/tests/commercial_emails.test.mjs supabase/tests/backup.test.mjs
node supabase/tests/prerender.mjs
node supabase/tests/commercial_http.mjs
```

Database tests: run `commercial_configuration.sql` and append `commercial_operations.sql` **before** the final rollback. `settlement.sql` is independently rollback-only. They use clearly synthetic classifications, rates and live-ledger simulations without live provider calls; none are production approvals.

Verified: authoritative totals, GST split/rounding, one shipping fee, unsupported destinations, policy/licence/price gates, frozen orders/items, quote acceptance/expiry, full print payment and 50/50 studio milestones, Test Mode isolation, production capacity/QC/balance, dispatch/delivery distinction, invoices/credits, settlement/refund isolation and service-only RPC grants. The offer acceptance deadline does not invalidate subsequent accepted milestones. Legacy progress endpoints cannot bypass production/QC. Security Advisor flags the [intentionally public approved-content RPC](https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable), deny-by-default private tables and [existing disabled leaked-password protection](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection). No RLS weakening was used.

Owner MFA-protected Operations access was verified, including an authorized status update that closed only the QA contact enquiry. Protected views were checked at desktop and 375px mobile; the added rail button was adjusted to prevent overflow. Customer contact, draft-policy placeholders, digital edition/cart, checkout approval gates and the homepage sculpture controls were browser-checked. Consent controls and state selection were corrected after actual rendering. The contact notification was accepted once; no extra real-money transactions were created.

Still required before public launch: accountant configuration; actual shipping rates/PIN evidence; allocation costs and remaining product prices; underlying model rights/licences; legal approval; secure tested database+Storage backup; release/source and automated rebuild acceptance; production email expansion approval; and separate explicit approval for live payments/domain migration. Test-mode provider delivery was previously verified; new operational email templates have render tests, with one actual restricted contact-email acceptance test. Do not describe every new workflow as provider/browser end-to-end verified.

## Main changed files

- Admin: `src/Admin.tsx`, `src/AdminOperations.tsx`, `src/CommercialForm.tsx`, `src/commercial.css`.
- Customer flows: `src/Shop.tsx`, `src/Workspace.tsx`, `src/ServiceCommerce.tsx`, `src/FinancialDocument.tsx`, `src/Product.tsx`.
- Public information / publishing: `src/App.tsx`, `src/CommercialPages.tsx`, `src/commercial.ts`, `src/seo.ts`, `src/prerender.tsx`, `scripts/prerender.mjs`.
- Backend: `supabase/functions/chroma-api/index.ts`, `commercial.ts`, and `supabase/functions/chroma-notifications/messages.ts`.
- Eight incremental migrations under `supabase/migrations/`: commercial configuration, orders/operations, launch controls, credit allocation, customer financial tracking, single active production, accepted-quotation milestones, protected fulfilment transitions. Local versions match hosted history.
- Backup: `scripts/backup.mjs`; targeted commercial SQL, HTTP, deployment, email, backup and Razorpay tests under `supabase/tests/`.

The accepted baseline is checkpointed locally on `codex/phase3-commercial-operations`. The Vercel test deployment was uploaded before this checkpoint review. Automatic Git-branch rebuild activation remains a release gate until source release is separately authorized.

Final testing deployment: `dpl_3k5TXZhzezvqoAPwdG1GP5NLpfLM` at `https://chroma3d-website.vercel.app` (immutable URL `https://chroma3d-website-7lk3z38cd-chromazen.vercel.app`). Build, prerender, hosted API and deployed route/noindex checks passed. The 28 Node tests passed; database configuration/operations/settlement tests passed with rollback-only fixtures. Desktop/mobile review images are in `.codex/phase3-review/`.

Checkpoint review covered the 35 current project files. Local agent directories, screenshots, environment files, build outputs and the earlier temporary deployment copy are excluded from Git. Private registration/address literals were removed from a negative test, and the disabled legacy quote form was removed; the guarded quotation workflow is unchanged. This review does not push, merge or redeploy anything. Existing approval gates, recipient restrictions and Razorpay Test Mode remain in place.
