# Chroma3D development backend

[Development dashboard](https://supabase.com/dashboard/project/mbilemzzpoxdwujyswfk) · [Chroma3D organization](https://supabase.com/dashboard/org/pufuvmorvrnpwhrkdaqn)

| Setting | Development value |
| --- | --- |
| Organization | Chroma3D’s Org, `pufuvmorvrnpwhrkdaqn` |
| Project | `chroma3d-dev`, ref `mbilemzzpoxdwujyswfk` |
| Region and plan | Mumbai, `ap-south-1`, Free |
| Public API | `https://mbilemzzpoxdwujyswfk.supabase.co` |
| Connector for management | Chroma3D’s Supabase, `link_6af9bbdb39988191894d36e6d26cca3a` |

## Run the connected frontend

Install locked dependencies with `npm ci`. Copy `.env.example` to the ignored `.env.local` and fill `VITE_SUPABASE_PUBLISHABLE_KEY` from this project's API keys. Only the project URL and publishable key belong in Vite. Run `npm run dev`, or `npm run build` to generate the static pages. The hosted development project supplies the data in both cases.

The existing Vercel testing site has its own build environment. To connect it, scope the two public variables above to the approved test deployment, verify the target branch and domain assignments, then rebuild. The official-domain canonical and test-host noindex rules still come from the existing SEO configuration.

## Owner access

1. The authorized owner is `chromazen.zen@gmail.com`. A single invitation was issued through **Authentication → Users**. Check the existing identity and confirmation before sending any further email. The development invitation opens `http://localhost:5209/admin` on the computer running the site. The owner sets their own password.
2. After confirmation, verify the Auth UUID independently. In this project's SQL Editor, grant only the verified identity. Replace the UUID placeholder before running this statement.

```sql
insert into private.admin_members(user_id)
select id from auth.users
where id = '<verified-owner-user-uuid>'::uuid
  and lower(email) = 'chromazen.zen@gmail.com'
  and email_confirmed_at is not null
  and not exists (select 1 from private.admin_members where user_id <> auth.users.id)
on conflict do nothing;
```

3. Open `/admin`, sign in, enroll an authenticator, and enter the six-digit code. The database checks membership and an AAL2 session. A regular signup has customer permissions. Remove the exact membership to revoke administrative access.
4. **Authentication → URL Configuration** uses `http://localhost:5209/admin` as the default. Admin callbacks allow localhost and 127.0.0.1 on port 5209 and the Vercel testing origin. Customer confirmation and password recovery use the exact `/account` path on localhost and 127.0.0.1 on ports 5173 and 5209, and on `https://chroma3d-website.vercel.app`. Use a local callback until the account page is deployed. Public customer emails require a verified custom SMTP sender. Supabase’s built-in sender is restricted to organization team addresses.
5. To recover a password, enter the account email at `/admin`, choose **Reset password**, and open the latest recovery email. Use the authenticator when required. A password reset preserves MFA. For a lost authenticator, a trusted administrator of the Supabase project must independently verify the owner, review and revoke existing sessions, and remove only the lost factor through Supabase Auth administration. Keep the business membership gated by AAL2 and enroll a replacement factor privately. Never share recovery links or authenticator secrets.

## Data and operations

The hosted baseline includes migrations through `20261120181651_explicit_reference_price_approval.sql`. The new `20261121163417_reviewed_print_material_quantity.sql` is local only and has not been applied to hosted Supabase. Release it with the matching request and pricing UI only after authorization. The subsequent `20261121171935_guest_receipt_lifecycle.sql` is also local-only. No rates, cost approvals, shipping/tax approvals or catalogue prices have been changed on the hosted project. The only public catalog write interface is for authorized administrators. Status publication, file handling, price snapshots and state transitions have separate server-side checks.

| Area | Operation |
| --- | --- |
| Catalog | The store and prerender read genuine published products. All four initial sculptures are published. Their printed and digital editions have pricing pending. Set each price and enable **Available** in **Studio desk → Catalogue → Editions** when ready to sell. |
| Printing | Geometry inspection is local. Explicit submission sends the selected file, contact information, measured bounds and manufacturing preferences to the studio. An operator can enter the reviewed total material mass and an indicative amount, then send a dated quotation. The database calculates the PLA material component at 100,000 paise/kg (₹1,000/kg or ₹1/g). After the pending migration is released, other materials require an approved rate in **Operations → Pricing → Customer-print material rates**. Estimates explicitly cover the whole requested quantity: sliced mass, machine hours and plate count are job totals; configured per-unit post-processing, finishing, packaging, overhead and other costs scale with quantity. Setup/repair is allocated once per job. The server derives material and quantity from the stored request and rejects mismatches or a changed material approval before acceptance. The quote and material cost are separate. No automatic slicing or calculated print time is provided. |
| Studio | Submit a reviewed brief and references. The owner reviews, discusses, uploads revisions and identifies the exact revision for customer approval. Manufacturing, shipping, final files and completion are recorded with request history. |
| Orders | Genuine available variants create unpaid orders and immutable item-price snapshots in paise. The database reads catalog prices, validates quantities, physical shipping details and fixed variant dimensions, and handles repeated submissions atomically. Custom sizes require a quote. |
| Customer access | Customers sign up, sign in, and recover passwords at `/account`. Orders, purchased downloads, print requests and studio projects are scoped to the signed-in customer. Guest submissions can still be reopened at `/requests` using their per-record receipt stored in the browser tab. The bag persists in IndexedDB. Signing in merges guest items into that customer's bag on the same browser and origin. |
| Payments and files | The Razorpay verifier checks raw-body HMAC signatures and independently fetches provider captures and refunds. Settlement routines are service-only. Verified order, currency and amount permit entitlements to specific file versions. Partial refunds preserve downloads; full refunds revoke them. Authorized downloads receive audited 60-second signed URLs; an already-issued link can remain valid until that expiry. Test captures have a separate ledger and grant no fulfilment or download rights. |
| Live changes and messages | Realtime publishes authorized inserts and updates on orders and requests. The admin desk refreshes its list on changes. Business events enter a private transactional email outbox. The authenticated `chroma-notifications` worker delivers through Gmail, immediately after commit and on a one-minute retry schedule. |

### Testing email and checkout

In Supabase Auth email settings use sender **Chroma3D** and `chromazen.zen@gmail.com` as both sender address and SMTP username. Gmail uses `smtp.gmail.com` on port 465 (SSL/TLS). Enter the Chroma3D Google App Password directly into the SMTP password field. Customer signup and recovery return to `/account`. The dashboard’s default invitation callback also routes customers there after checking membership.

For Razorpay Test Mode, set `CHROMA_RAZORPAY_TEST_KEY_ID`, `CHROMA_RAZORPAY_TEST_KEY_SECRET`, and `CHROMA_RAZORPAY_TEST_WEBHOOK_SECRET` in the development project's Edge Function secrets. Subscribe the existing **Test Mode** webhook to `payment_link.paid`, `refund.processed`, and `payment.failed` at `https://mbilemzzpoxdwujyswfk.supabase.co/functions/v1/chroma-api/razorpay-webhook`. Keep the same secret in both dashboards. The customer opens the hosted test link from the saved order and can reconcile its status there. Retries reuse the order reference. Duplicate captures and refund events do not duplicate ledger entries or notifications. Refunds arriving before captures are applied transactionally when the capture arrives. Failed attempts never confirm an order.

`CHROMA_PAYMENT_MODE` defaults to `test`. Live processing additionally requires owner approval, `CHROMA_PAYMENT_MODE=live`, `CHROMA_ALLOW_LIVE_PAYMENTS=true`, separate matching `CHROMA_RAZORPAY_LIVE_*` secrets, and `private.commerce_settings.live_enabled=true`. These live gates remain disabled. No bank settlement can be verified in Test Mode. Do not enable them as part of testing.

### Transactional email worker

Save `CHROMA_SMTP_PASSWORD` privately in Edge Function secrets. This is separate from the Supabase Auth SMTP password. The worker uses Chroma3D's Gmail sender on port 465 with TLS and never exposes credentials. Deploy `chroma-notifications` with its own authentication: owner membership plus AAL2 for setup/status, or a hashed worker token for scheduled delivery. Its gateway JWT check is off only because these requests are authenticated inside the handler. Other `chroma-api` routes retain their existing individual authorization.

After SMTP setup, an authorized owner can POST `{"action":"setup"}` to the worker to verify SMTP and provision its schedule. Project administrators can also run the service-only `configure_notification_worker()` using the dedicated project connection. That function generates the worker token inside PostgreSQL, stores it in Vault, and installs `chroma-notification-delivery`; never copy the token into logs or a client. The worker is currently enabled with `email_test_mode=true`. Only the owner and the two approved `+customer1`/`+customer2` test mailboxes can receive messages, always labeled **[TEST]**. Pre-existing outbox records are skipped instead of being backfilled.

The outbox snapshots order/project data without private download URLs or guest receipts. It covers order receipt, verified payment, processed refunds, fulfilment changes, and print/studio stages. Three-row leases prevent concurrent workers from sending the same queued row. Temporary SMTP rejections retry at most four times. Authentication failure pauses delivery. An uncertain DATA acknowledgement or interrupted send is retained for manual review, not automatically resent: SMTP cannot guarantee exactly-once inbox delivery. `delivered_at` means Gmail accepted the message, not that the recipient opened or received it in Inbox. Review restricted, failed, and unknown rows through the dedicated project's private notifications table before any explicit retry.

Development acceptance on 16 November 2026: the approved ₹599 sandbox order received one capture, a ₹200 partial refund, and a ₹399 remaining-balance refund. Both `refund.processed` webhooks returned HTTP 200; the test ledger reached ₹599 refunded with exactly two refund records. Each refund notification was sent in one SMTP attempt, and the owner confirmed both emails arrived. Test-payment emails display **Paid (Test Mode)**; refund messages distinguish partial from full refunds without presenting the real-money ledger's deliberately unpaid state as a failed sandbox payment. The actual test order exposed no STL downloads before or after refunds. Rollback-only verified-purchase fixtures separately confirmed that partial refunds retain access and full refunds revoke it. No live payments or permanent test entitlements were enabled.

### Storage and Edge

Only `product-media` is public. It holds approved display assets. `draft-media`, `digital-products`, `print-uploads` and `studio-files` are private. Keep paid originals out of the website's static directory. Withdrawing a listing removes its managed public origin copies. Previously distributed display images can remain in browser or CDN caches.

The hosted `chroma-api` function accepts guest submissions and verifies supplied session tokens through Auth. Privileged operations additionally require MFA membership. Server-side checks cover data shape, file signatures and package structure, upload sizes, quotas, ownership and workflow states. Customers can upload one model up to 25 MiB, or up to three studio references totaling 10 MiB. Private object keys are generated server-side. The desk's cleanup action removes abandoned uploads older than two hours through the Storage API. File inspection checks format and limits. Manufacturing review remains a separate step.

### Publishing and SEO

The build reads published listings from Supabase, produces product-specific HTML and metadata, and embeds the same catalog snapshot for hydration. Only genuine published products enter the sitemap. Drafts are absent, and samples carry noindex. For automatic rebuilding, configure the test branch's Vercel deployment hook as the Edge secret `CHROMA_VERCEL_DEPLOY_HOOK`. Publishing and changes to already-published product or variant details request a rebuild when that hook is present. The desk also provides a retry. Until a rebuild completes, static HTML and the sitemap reflect the preceding build.

## Verification and boundaries

- Run `npm run build` and `node supabase/tests/prerender.mjs` for HTML, canonical, metadata, private routes and sitemap checks. The genuine-listing SEO fixture exists only in memory.
- Run `node --experimental-transform-types --test supabase/tests/razorpay.test.mjs supabase/tests/notifications.test.mjs` for gateway verification and email rendering/error classification. `supabase/tests/settlement.sql` runs transaction-only capture/refund/outbox security fixtures and rolls everything back; its simulated live rows never contact Razorpay or enable committed live payments.
- `supabase/tests/hosted_workflows.py` exercises actual Auth, MFA, PostgREST, the Edge Function, Storage, Realtime and expiring downloads. It creates disposable sample data and identities, then removes them. A positive order fixture uses transaction-local catalog changes and a synthetic trusted payment record. Live payment processing is outside the test.
- The suite is pinned to this project and organization. It can run using the explicitly selected connector as its SQL adapter. For a standalone run, use Python with `bcrypt` and `requests`, the repo's Node dependencies and `.env.local`. Supply `CHROMA_TEST_PROJECT=mbilemzzpoxdwujyswfk` and a development-scoped `SUPABASE_ACCESS_TOKEN` through the environment, then run `python supabase/tests/hosted_workflows.py`. Never put that token in a Vite variable or repository file.
- Browser verification used the local production build against the hosted backend. It covered the rotating sculpture, zoom/reset, digital product selection, sample checkout, STL review, bulk contact link, guest studio submission and reopening the private receipt, admin login screen and mobile navigation.
- Security Advisor reported eight intentionally closed server-only tables with RLS and no client policies. Leaked-password detection is disabled on the Free plan. Administrative privileges require MFA. [Supabase password security](https://supabase.com/docs/guides/auth/password-security)
- Mahalakshmi's printed and digital editions have owner-set prices; other editions remain subject to owner pricing. Live merchant acceptance and general-customer transactional delivery remain launch gates. Testing stays on the existing Vercel hostname; the official website is unchanged.

Local request-flow verification: run `node --experimental-strip-types --test supabase/tests/request_receipt.test.mjs`. For isolated SQL verification, install `@electric-sql/pglite@0.3.14` outside this repository, set `CHROMA_PGLITE_MODULE` to its `dist/index.js`, then run `node supabase/tests/print_pricing.test.mjs`. This replays migrations in disposable PostgreSQL/WASM with inert Supabase Auth, Storage, Vault, Cron and HTTP scaffolding; it does not contact hosted services or prove live payment/email delivery. Guest request receipts are downloadable private bearer files, verified by the existing server authorization before restoration. Never put them in URLs or commit them.

Phase 5 checkpoint security review: the pending migration binds print quotation acceptance to the request specification, input-file identities and reviewed production basis. Changed dimensions/files/plate layouts invalidate an issued estimate; a changed arrangement requires updated slicer review evidence before a replacement quotation. Whole-job grams/hours are not scaled again by quantity. This is a manual slicer-review gate, not automatic slicing or proof of physical printability.

Guest receipts contain 256 crypto-random bits and are stored server-side only as hashes. The Edge API accepts them only for the matching guest-owned record; they do not override customer ownership, final-file payment gates or RLS. **At the Phase 5 checkpoint**, receipts had no automatic expiry or operator revocation workflow. The local Phase 5B implementation below adds the approved 90-day lifecycle and audited recovery/revocation. Local tests cover authorization logic and simulated database roles, not hosted Auth/Storage acceptance.

## Phase 5B guest receipt lifecycle (local, not deployed)

The new migration enforces 90 UTC days (2160 hours) from server issuance/rotation, one current generation and live revocation checks. Reads never extend validity. Legacy issuance derives from the original request/order creation timestamp; missing origins fail closed. Service-payment orders resolve their parent request credential, so revocation and rotation cannot be bypassed through a child order. Authenticated customer UUID ownership remains independent of guest expiry.

Renewal uses a 10-minute, single-use eight-digit email challenge (five attempts by default). Request, identity and network quotas are configurable in the existing protected request interface. **Unverified guest email addresses are not automatically trusted**, including legacy addresses. The administrator must independently establish ownership of the original contact channel and record an attestation; no replacement address can be entered through recovery. Revoked requests require explicit restoration of renewal eligibility, then a new email challenge. Restoration never reactivates a revoked credential.

Set `CHROMA_RECEIPT_RECOVERY_KEY` privately to the same independent 32-byte cryptographically random key, encoded as 64 hexadecimal characters, for `chroma-api` and `chroma-notifications` only after an authorized release. It is required to issue/verify recovery challenges and decrypt their queued emails; ordinary receipt reads and revocation do not require it. No real key is supplied or committed here. HMAC proof keys and AES-GCM outbox keys derive separately through HKDF. The queue stores encrypted verification codes and hashed proofs; replacement bearer secrets are returned once in an uncached response, never stored raw in database rows. Existing SMTP, recipient restrictions, notification leases and delivery/retry reporting remain in force. A lost replacement response requires a new verified recovery, not OTP replay.

Receipt lifecycle events reuse the private commercial audit with append-only protection. Successful access is logged at most once per 24 hours per generation; expiry is recorded on detection. Event timestamps, generation and correlation IDs contain no credentials. Policy/attestation text must exclude credentials and private documents. No audit purge is added; retention/deletion decisions remain subject to the business's approved data-retention policy and privileged database governance.

Guest receipts stay in session storage and explicit downloadable JSON files. Exported files are plaintext bearer credentials and must be protected; XSS or a stolen file can expose its specific guest record until expiry/revocation. Every protected API request rechecks authoritative lifecycle state. No new guest JWT/session grant is created. Newly issued guest file URLs last 30 seconds; older URLs may last their original 60 seconds. Already issued signed URLs and already downloaded data cannot be retroactively revoked. No credentials/codes are placed in URLs or logs.

Local checks: set `CHROMA_PGLITE_MODULE` as described above and run `node --test supabase/tests/receipt_lifecycle.test.mjs`, followed by the existing pricing/access/payment/email regressions. SMTP is intercepted in memory; no real customer messages, hosted records or payments are created. These simultaneous-call tests use one isolated SQL engine; they do not verify independent PostgreSQL connections. The initial implementation did not include a Git commit; the separately authorized final checkpoint remains local, without hosted migrations, Edge deployment, Vercel release or DNS changes.

### Final checkpoint verification limits

At the Phase 5B checkpoint, independent-connection concurrency was unverified because no local PostgreSQL environment was available. The separately authorized Phase 5C verification below resolves that database-concurrency blocker; the earlier single-engine tests remain labelled accurately. Hosted Auth/Storage/SMTP acceptance still requires separate authorization.

Two older SQL fixtures remain unverified and are not counted as passing:

- `supabase/tests/commercial_operations.sql`: its older print quotation fixture is rejected by the Phase 5 whole-job material/quantity review guard. This same rejection was observed before and after Phase 5B; no approval gate was weakened to make it pass.
- `supabase/tests/premium_pricing.sql`: its isolated fixture lacks the hashed original model assets required to bind a calibration (`Upload hashed original model files before binding a calibration`). Synthetic catalogue rows alone do not establish that prerequisite.

These fixtures are preserved unchanged. The focused Phase 5 pricing/quantity/quotation suite, commercial configuration and settlement/refund checks are run separately; passing them does not establish that either older fixture passed. The temporary `.codex/phase5b-review/` UI fixture is absent; unrelated existing editor/tooling metadata is excluded from the checkpoint.

### Phase 5C independent PostgreSQL verification — 22 November 2026

`supabase/tests/receipt_concurrency.py` replayed all 28 migrations against portable Windows PostgreSQL **17.12**. The committed lifecycle migration SHA-256 remained `080dfde7ff9cdb06fd072614b73eb484b70cf07906de6cc93f5f04618a5daa10`. Three distinct PostgreSQL backends were used: one fixture/observer connection and two actors executing as `service_role`. Nine actual overlapping lock waits were observed through `pg_blocking_pids`; these were not sequential calls on one connection. Structured, non-secret results are preserved in `supabase/tests/phase5c-results.json`.

All 11 scenarios passed: concurrent renewal issuance; duplicate challenge consumption/replay; replacement versus access in both commit orders; revocation versus renewal in both commit orders; access preceding revocation; rolled-back rotation and retry; rolled-back revocation; lock timeout/rollback/retry; and repeatable-read serialization failure followed by a whole-transaction retry. Committed rotations left exactly one usable generation; committed revocation left none. Rolled-back credentials and audit writes did not persist. No application or migration correction was required.

The archive came from EDB's binary-distribution link on PostgreSQL's official Windows downloads page. Its HTTP multipart ETag checksum matched; EDB supplied no published SHA-256, so the recorded SHA-256 is a locally computed traceability digest. Windows reported valid EnterpriseDB Authenticode signatures on `postgres.exe`, `pg_ctl.exe`, `initdb.exe` and `psql.exe` before execution. The database listened only on `127.0.0.1:50581`, with only loopback SCRAM-SHA-256 authentication. No Windows service, additional runtime, PATH/firewall change, elevation or hosted connection was used. The existing psycopg 3 installation provided independent connections.

Reproduction requires a dedicated disposable PostgreSQL cluster and a fresh database named `phase5c_receipts`, owned by `phase5c_owner`, on a nonstandard loopback port. Bootstrap creates cluster-wide test roles; never use an existing business cluster. Supply an owner-private temporary JSON connection file with `host`, `port`, `dbname`, `user` and a strong temporary `password`, then run `python supabase/tests/receipt_concurrency.py --connection-file <private-temporary-file> --result-file <temporary-results-file>`. Never commit that connection file. The script rejects undocumented connection options, explicitly pins both libpq host and host address to loopback, and refuses Python `-O/-OO` so safety assertions cannot be disabled. The script reuses inert local Auth/Storage/Vault/Cron/HTTP platform doubles; it verifies native PostgreSQL transactions and service-role RPC execution, not hosted Supabase Auth, MFA, Storage signing, scheduler or SMTP equivalence. No verification emails are transmitted.

An operation whose authorization check completed before a revocation/replacement commit may finish afterward. Later checks reject the old credential. Already issued signed file URLs retain their expiry (30 seconds for new guest links; potentially 60 seconds for legacy links); downloaded data cannot be retracted. The SQL concurrency result does not establish instant cancellation of an in-flight Edge/Storage operation.

All 33 affected lifecycle/access/pricing regressions, TypeScript and the offline production build passed. PostgreSQL was stopped cleanly after confirming no other client used the cluster; no distribution process or test-port listener remained. The temporary plaintext connection-credential file was removed. Recursive cleanup was initially rejected by automatic approval review with `blocked by policy`. The subsequent local checkpoint review confirmed that the temporary directory is now absent, so no cleanup action remains. That review also checked the connection-option and optimized-Python safety guards offline; the previously executed concurrency scenarios and database functions were unchanged. No hosted changes or external communications occurred. The separately authorized checkpoint is a local Git commit only.
