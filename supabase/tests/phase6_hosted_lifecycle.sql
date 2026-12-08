-- Development acceptance against deployed functions, not an email/Edge acceptance test.
-- Synthetic identities/verifiers and all audit/notification/rate rows roll back.
-- Never commit this transaction or run it against the official production system.
begin;
do $lifecycle$
declare
  rid uuid := gen_random_uuid();
  actor uuid;
  cid uuid;
  initial_hash text := encode(extensions.gen_random_bytes(32),'hex');
  next_hash text := encode(extensions.gen_random_bytes(32),'hex');
  proof text := encode(extensions.gen_random_bytes(32),'hex');
  wrong_proof text := encode(extensions.gen_random_bytes(32),'hex');
  network text := encode(extensions.gen_random_bytes(32),'hex');
  sealed jsonb := jsonb_build_object('v',1,'iv',repeat('a',24),'data',repeat('b',48));
  result jsonb;
  i integer;
begin
  if (public.commercial_readiness()->>'live_disabled') <> 'true' then raise exception 'Test Mode baseline required'; end if;
  select user_id into strict actor from private.admin_members;
  perform public.submit_work(rid,initial_hash,wrong_proof,null,
    '{"kind":"print","name":"PHASE6 ROLLBACK ONLY","email":"chromazen.zen+customer1@gmail.com","title":"PHASE6 ROLLBACK receipt test; do not manufacture","specification":{"material":"PLA","quantity":2}}',jsonb_build_array(jsonb_build_object('path',rid::text||'/rollback-only.stl','filename','rollback-only.stl','bytes',284)));
  if not public.receipt_matches(rid,initial_hash) or not exists(select 1 from private.receipts where id=rid and expires_at-issued_at=interval '2160 hours')
    then raise exception 'Issuance or ninety-day lifetime failed'; end if;
  -- One server timestamp maintains the exact lifetime constraint.
  update private.receipts set issued_at=t.value-interval '2160 hours',expires_at=t.value from (select private.receipt_clock() as value) t where id=rid;
  if public.receipt_matches(rid,initial_hash) or not exists(select 1 from public.requests where id=rid)
    then raise exception 'Expiry did not fail closed or removed the request'; end if;
  perform public.guest_receipt_admin(rid,actor,'verify_identity','Rollback-only verification of previously confirmed controlled QA mailbox',true);
  cid := gen_random_uuid();
  if not public.guest_receipt_begin(cid,rid::text,'chromazen.zen+customer1@gmail.com',proof,sealed,network,actor)
    then raise exception 'Controlled challenge was not created; inspect development quotas before rerunning'; end if;
  if not exists(select 1 from private.receipt_challenges where id=cid and expires_at-issued_at=interval '10 minutes' and max_attempts=5)
    then raise exception 'Challenge duration or attempt policy changed'; end if;
  for i in 1..5 loop
    result := public.guest_receipt_verify(cid,wrong_proof,next_hash,network);
    if (result->>'ok')::boolean then raise exception 'Incorrect proof accepted'; end if;
  end loop;
  if (public.guest_receipt_verify(cid,proof,next_hash,network)->>'ok')::boolean
    or not exists(select 1 from private.receipt_challenges where id=cid and attempts=5 and invalidated_at is not null)
    then raise exception 'Five-attempt lockout failed'; end if;
  cid := gen_random_uuid();
  if not public.guest_receipt_begin(cid,rid::text,'chromazen.zen+customer1@gmail.com',proof,sealed,network,actor) then raise exception 'Second challenge unavailable'; end if;
  update private.receipt_challenges set issued_at=private.receipt_clock()-interval '10 minutes',expires_at=private.receipt_clock()-interval '1 second' where id=cid;
  if (public.guest_receipt_verify(cid,proof,next_hash,network)->>'ok')::boolean then raise exception 'Expired challenge accepted'; end if;
  cid := gen_random_uuid();
  if not public.guest_receipt_begin(cid,rid::text,'chromazen.zen+customer1@gmail.com',proof,sealed,network,actor) then raise exception 'Third challenge unavailable'; end if;
  result := public.guest_receipt_verify(cid,proof,next_hash,network);
  if not (result->>'ok')::boolean or not public.receipt_matches(rid,next_hash) or public.receipt_matches(rid,initial_hash)
    then raise exception 'Verified replacement or previous-generation denial failed'; end if;
  if (public.guest_receipt_verify(cid,proof,wrong_proof,network)->>'ok')::boolean
    then raise exception 'Consumed challenge replay accepted'; end if;
  if not exists(select 1 from private.receipts where id=rid and generation=2 and expires_at-issued_at=interval '2160 hours')
    then raise exception 'Renewal generation or ninety-day lifetime failed'; end if;
  perform public.guest_receipt_admin(rid,actor,'revoke','Rollback-only immediate revocation verification',false);
  if public.receipt_matches(rid,next_hash) or not exists(select 1 from private.receipts where id=rid and recovery_blocked)
    then raise exception 'Committed-state revocation semantics failed'; end if;
  perform public.guest_receipt_admin(rid,actor,'restore','Rollback-only explicit restoration of controlled QA eligibility',true);
  if public.receipt_matches(rid,next_hash) or not exists(select 1 from private.receipts where id=rid and not recovery_blocked and revoked_at is not null)
    then raise exception 'Restoration reactivated an old receipt'; end if;
end $lifecycle$;
select 'PASS: deployed 90-day expiry, 10-minute challenges, five attempts, expired/used challenge denial, rotation, revocation and restoration; rollback only, no email delivery' as result;
rollback;
