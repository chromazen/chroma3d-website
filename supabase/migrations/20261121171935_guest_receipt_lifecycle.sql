-- Local only. Existing request/order rows, pricing, payments and entitlements are preserved.
create function private.receipt_clock() returns timestamptz language sql volatile set search_path='' as $$ select clock_timestamp() $$;
create table private.receipt_policy (
 singleton boolean primary key default true check(singleton),
 challenge_seconds integer not null default 600 check(challenge_seconds between 60 and 1800),
 max_attempts integer not null default 5 check(max_attempts between 1 and 10),
 request_hour_limit integer not null default 3 check(request_hour_limit between 1 and 10),
 identity_hour_limit integer not null default 5 check(identity_hour_limit between 1 and 20),
 network_hour_limit integer not null default 10 check(network_hour_limit between 1 and 60)
);
insert into private.receipt_policy(singleton) values(true);
alter table private.receipts
 add column issued_at timestamptz,
 add column expires_at timestamptz,
 add column revoked_at timestamptz,
 add column replaced_at timestamptz,
 add column generation bigint not null default 1 check(generation>0),
 add column last_access_at timestamptz,
 add column expiry_logged_generation bigint,
 add column recovery_verified_at timestamptz,
 add column recovery_email_hash text,
 add column recovery_blocked boolean not null default false;
-- Reliable row-creation times backdate legacy receipts; unknown origins fail closed.
update private.receipts c set issued_at=coalesce((select r.created_at from public.requests r where r.id=c.id),
 (select o.created_at from public.orders o where o.id=c.id));
update private.receipts set expires_at=issued_at+interval '2160 hours';
alter table private.receipts add constraint receipt_ninety_days check
 ((issued_at is null and expires_at is null) or (issued_at is not null and expires_at=issued_at+interval '2160 hours'));
create table private.receipt_challenges (
 id uuid primary key, request_id uuid not null references public.requests,
 generation bigint not null, proof_hash text not null check(proof_hash ~ '^[a-f0-9]{64}$'),
 email_hash text not null, issued_at timestamptz not null, expires_at timestamptz not null,
 attempts integer not null default 0, max_attempts integer not null check(max_attempts between 1 and 10),
 consumed_at timestamptz, invalidated_at timestamptz,
 check(expires_at>issued_at),check(attempts between 0 and 10)
);
create index receipt_challenge_request on private.receipt_challenges(request_id);
create unique index one_pending_receipt_challenge on private.receipt_challenges(request_id) where consumed_at is null and invalidated_at is null;
alter table private.receipt_policy enable row level security;
alter table private.receipt_challenges enable row level security;
revoke all on private.receipt_policy,private.receipt_challenges from public,anon,authenticated;

create index receipt_security_history on private.commercial_audit(record_id,id desc) where area='guest_receipt';
create function private.receipt_event(p_id uuid,p_event text,p_generation bigint,p_actor uuid default null,p_category text default 'system',p_reason text default '',p_correlation uuid default null)
returns void language sql volatile security definer set search_path='' as $$
 insert into private.commercial_audit(actor_id,area,record_id,after_data,reason)
 values(p_actor,'guest_receipt',p_id::text,jsonb_build_object('event',p_event,'generation',p_generation,'actor_category',p_category,
 'correlation_id',p_correlation,'at',private.receipt_clock()),p_reason)
$$;
create function private.receipt_audit_immutable() returns trigger language plpgsql set search_path='' as $$
begin
 if old.area='guest_receipt' then raise exception 'Receipt security audit is append-only';end if;
 if tg_op='DELETE' then return old;end if;return new;
end $$;
create trigger receipt_audit_append_only before update or delete on private.commercial_audit for each row execute function private.receipt_audit_immutable();
create function private.receipt_issued() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_when='BEFORE' then
  new.issued_at:=private.receipt_clock();new.expires_at:=new.issued_at+interval '2160 hours';new.generation:=1;
  new.revoked_at:=null;new.replaced_at:=null;new.recovery_verified_at:=null;new.recovery_email_hash:=null;new.recovery_blocked:=false;
 else perform private.receipt_event(new.id,'receipt_issued',new.generation,null,'system','Server issuance');end if;
 return new;
end $$;
create trigger receipt_issue_time before insert on private.receipts for each row execute function private.receipt_issued();
create trigger receipt_issue_audit after insert on private.receipts for each row execute function private.receipt_issued();
select private.receipt_event(id,'receipt_issued',generation,null,'system',case when issued_at is null then 'Legacy issuance unknown; verified recovery required' else 'Legacy lifetime derived from original record creation' end) from private.receipts;
-- Service payment orders inherit the request credential and lifecycle, never an independent bypass.
create function private.receipt_root(p_id uuid) returns uuid language sql stable security definer set search_path='' as $$
 select coalesce((select request_id from public.orders where id=p_id),p_id)
$$;
create or replace function public.receipt_matches(p_id uuid,p_hash text) returns boolean language plpgsql volatile security definer set search_path='' as $$
declare r private.receipts;t timestamptz:=private.receipt_clock();root uuid:=private.receipt_root(p_id);
begin
 select * into r from private.receipts where id=root for update;
 t:=private.receipt_clock();
 if not found or p_hash is null or r.secret_hash<>p_hash or r.revoked_at is not null or r.issued_at is null then return false;end if;
 if t>=r.expires_at then
  if r.expiry_logged_generation is distinct from r.generation then
   update private.receipts set expiry_logged_generation=r.generation where id=root;
   perform private.receipt_event(root,'receipt_expired',r.generation,null,'system','Credential expired');end if;
  return false;
 end if;
 if r.last_access_at is null or r.last_access_at<t-interval '24 hours' then
  update private.receipts set last_access_at=t where id=root;
  perform private.receipt_event(root,'receipt_accessed',r.generation,null,'guest','First successful access in this 24-hour period');end if;
 return true;
end $$;
create function public.guest_receipt_status(p_id uuid,p_hash text) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare r private.receipts;root uuid:=private.receipt_root(p_id);
begin
 if public.receipt_matches(p_id,p_hash) then
  select * into r from private.receipts where id=root;
  return jsonb_build_object('status','active','issued_at',r.issued_at,'expires_at',r.expires_at,'generation',r.generation);
 end if;
 select * into r from private.receipts where id=root;
 if found and r.secret_hash=p_hash and r.revoked_at is null and r.expires_at<=private.receipt_clock() then
  return jsonb_build_object('status','expired','expires_at',r.expires_at);end if;
 return '{"status":"unavailable"}'::jsonb;
end $$;

create function public.guest_receipt_begin(p_challenge uuid,p_reference text,p_email text,p_proof text,p_sealed jsonb,p_network text,p_actor uuid default null)
returns boolean language plpgsql security definer set search_path='' as $$
declare policy private.receipt_policy;r public.requests;c private.receipts;t timestamptz:=private.receipt_clock();contact_email text:=lower(trim(coalesce(p_email,'')));n integer;allowed boolean;
begin
 select * into strict policy from private.receipt_policy;
 -- All attempted identities consume the same network/identity quotas, including nonexistent records.
 allowed:=public.workflow_rate('receipt:network:'||p_network,policy.network_hour_limit);
 allowed:=public.workflow_rate('receipt:identity:'||encode(extensions.digest(contact_email,'sha256'),'hex'),policy.identity_hour_limit) and allowed;
 if not allowed or p_reference is null or p_challenge is null or p_proof is null or p_sealed is null or p_network is null or p_network !~ '^[a-f0-9]{64}$' or jsonb_typeof(p_sealed)<>'object' or not (p_sealed ?& array['v','iv','data']) or length(contact_email)>254 or contact_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
 or (p_reference !~ '^[a-f0-9]{8}$' and p_reference !~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$')
 or p_proof !~ '^[a-f0-9]{64}$' or p_sealed->>'v'<>'1' or p_sealed->>'iv' !~ '^[a-f0-9]{24}$' or p_sealed->>'data' !~ '^[a-f0-9]{48}$' then return false;end if;
 select count(*) into n from public.requests where owner_id is null and lower(trim(requests.email))=contact_email and id::text like p_reference||'%';
 if n<>1 then return false;end if;
 select * into strict r from public.requests where owner_id is null and lower(trim(requests.email))=contact_email and id::text like p_reference||'%' for update;
 select * into c from private.receipts where id=r.id for update;
 t:=private.receipt_clock();
 if not found then return false;end if;
 if not public.workflow_rate('receipt:request:'||r.id::text,policy.request_hour_limit) then return false;end if;
 if p_actor is not null and not exists(select 1 from private.admin_members where user_id=p_actor) then return false;end if;
 perform private.receipt_event(r.id,'receipt_renewal_requested',c.generation,p_actor,case when p_actor is null then 'guest' else 'admin' end,'Independent email verification requested',p_challenge);
 if c.recovery_blocked or c.recovery_verified_at is null or c.recovery_email_hash is distinct from encode(extensions.digest(contact_email,'sha256'),'hex') then
  perform private.receipt_event(r.id,'receipt_recovery_denied',c.generation,null,'system','Trusted recovery channel or administrator restoration required',p_challenge);return false;end if;
 -- Respect the existing recipient restrictions before creating a deliverable challenge.
 if (select email_test_mode from private.commerce_settings where singleton) and contact_email not in ('chromazen.zen@gmail.com','chromazen.zen+customer1@gmail.com','chromazen.zen+customer2@gmail.com') then return false;end if;
 update private.receipt_challenges set invalidated_at=t where request_id=r.id and consumed_at is null and invalidated_at is null;
 insert into private.receipt_challenges(id,request_id,generation,proof_hash,email_hash,issued_at,expires_at,max_attempts)
 values(p_challenge,r.id,c.generation,p_proof,c.recovery_email_hash,t,t+make_interval(secs=>policy.challenge_seconds),policy.max_attempts);
 insert into private.notifications(entity_id,event,dedupe_key,payload) values(r.id,'receipt.verification','receipt:challenge:'||p_challenge::text,
 jsonb_build_object('challenge_id',p_challenge,'challenge_expires_at',t+make_interval(secs=>policy.challenge_seconds),'sealed_challenge',p_sealed));
 return true;
end $$;
create function public.guest_receipt_verify(p_challenge uuid,p_proof text,p_new_hash text,p_network text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare challenge private.receipt_challenges;r private.receipts;rid uuid;t timestamptz:=private.receipt_clock();kind text;
begin
 if not public.workflow_rate('receipt:verify:'||p_network,60) then return '{"ok":false}'::jsonb;end if;
 select request_id into rid from private.receipt_challenges where id=p_challenge;
 if not found then return '{"ok":false}'::jsonb;end if;
 -- The same lock order is used for issuance, revocation and rotation.
 perform 1 from public.requests where id=rid for update;
 select * into r from private.receipts where id=rid for update;
 select * into challenge from private.receipt_challenges where id=p_challenge for update;
 t:=private.receipt_clock();
 if challenge.consumed_at is not null or challenge.invalidated_at is not null or challenge.attempts>=challenge.max_attempts then return '{"ok":false}'::jsonb;end if;
 if r.recovery_blocked or challenge.generation<>r.generation or r.recovery_verified_at is null
 or challenge.email_hash is distinct from r.recovery_email_hash
 or not exists(select 1 from public.requests where id=rid and owner_id is null and encode(extensions.digest(lower(trim(email)),'sha256'),'hex')=challenge.email_hash) then
  update private.receipt_challenges set invalidated_at=t where id=p_challenge;
  perform private.receipt_event(rid,'receipt_recovery_denied',r.generation,null,'system','Recovery eligibility changed',p_challenge);return '{"ok":false}'::jsonb;end if;
 if t>=challenge.expires_at or p_proof is distinct from challenge.proof_hash or p_new_hash is null or p_new_hash !~ '^[a-f0-9]{64}$' or p_new_hash=r.secret_hash then
  update private.receipt_challenges set attempts=attempts+1,invalidated_at=case when t>=challenge.expires_at or attempts+1>=max_attempts then t else null end where id=p_challenge;
  perform private.receipt_event(rid,'receipt_verification_failed',r.generation,null,'guest',case when t>=challenge.expires_at then 'Challenge expired' else 'Verification failed' end,p_challenge);
  return '{"ok":false}'::jsonb;end if;
 update private.receipt_challenges set consumed_at=t where id=p_challenge;
 update private.receipt_challenges set invalidated_at=t where request_id=rid and id<>p_challenge and consumed_at is null and invalidated_at is null;
 update private.receipts set secret_hash=p_new_hash,generation=generation+1,issued_at=t,expires_at=t+interval '2160 hours',
 revoked_at=null,replaced_at=t,last_access_at=null,expiry_logged_generation=null where id=rid returning * into r;
 select requests.kind into kind from public.requests where id=rid;
 perform private.receipt_event(rid,'receipt_verification_succeeded',r.generation,null,'verified_email','Single-use email verification',p_challenge);
 perform private.receipt_event(rid,'receipt_replaced',r.generation,null,'verified_email','Previous generations invalidated',p_challenge);
 perform private.receipt_event(rid,'receipt_renewed',r.generation,null,'verified_email','Ninety-day validity starts at server rotation',p_challenge);
 return jsonb_build_object('ok',true,'id',rid,'kind',kind,'generation',r.generation,'issued_at',r.issued_at,'expires_at',r.expires_at);
end $$;
create function public.guest_receipt_mail_current(p_id uuid,p_challenge uuid) returns boolean language sql volatile security definer set search_path='' as $$
 select exists(select 1 from private.receipt_challenges c join private.receipts r on r.id=c.request_id join public.requests q on q.id=r.id
 where c.id=p_challenge and c.request_id=p_id and c.consumed_at is null and c.invalidated_at is null and c.expires_at>private.receipt_clock()
 and c.generation=r.generation and not r.recovery_blocked and c.email_hash=r.recovery_email_hash
 and c.email_hash=encode(extensions.digest(lower(trim(q.email)),'sha256'),'hex') and q.owner_id is null)
$$;

create function public.guest_receipt_admin(p_id uuid,p_actor uuid,p_action text,p_reason text,p_verified boolean default false)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r public.requests;c private.receipts;t timestamptz:=private.receipt_clock();ev text;
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) then raise exception 'Owner required';end if;
 if length(trim(coalesce(p_reason,''))) not between 20 and 500 or p_reason ~ '(^|[^a-fA-F0-9])[a-fA-F0-9]{64}([^a-fA-F0-9]|$)' or p_reason ~ '(^|[^0-9])[0-9]{8}([^0-9]|$)' then raise exception 'Document the security decision without credentials or private document contents';end if;
 select * into strict r from public.requests where id=p_id for update;
 if r.owner_id is not null then raise exception 'Authenticated ownership remains controlled by the customer account';end if;
 select * into strict c from private.receipts where id=p_id for update;
 if p_action='revoke' then
  update private.receipts set revoked_at=t,recovery_blocked=true where id=p_id;ev:='receipt_revoked';
 elsif p_action in ('verify_identity','restore') then
  if not p_verified or r.email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' then raise exception 'Independently verify ownership of the original contact email';end if;
  if p_action='verify_identity' and c.recovery_blocked then raise exception 'Explicit administrator restoration is required';end if;
  update private.receipts set recovery_verified_at=t,recovery_email_hash=encode(extensions.digest(lower(trim(r.email)),'sha256'),'hex'),
   recovery_blocked=case when p_action='restore' then false else recovery_blocked end where id=p_id;
  ev:=case when p_action='restore' then 'receipt_admin_restored' else 'receipt_verification_succeeded' end;
 else raise exception 'Unknown receipt administration action';end if;
 update private.receipt_challenges set invalidated_at=t where request_id=p_id and consumed_at is null and invalidated_at is null;
 perform private.receipt_event(p_id,ev,c.generation,p_actor,'admin',p_reason,gen_random_uuid());
 return '{"saved":true}'::jsonb;
end $$;
create function public.guest_receipt_admin_read(p_id uuid,p_actor uuid,p_before bigint default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare r public.requests;c private.receipts;
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) then raise exception 'Owner required';end if;
 select * into strict r from public.requests where id=p_id;
 if r.owner_id is not null then return '{"account_owned":true}'::jsonb;end if;
 select * into strict c from private.receipts where id=p_id;
 return jsonb_build_object('status',case when c.revoked_at is not null then 'unavailable' when c.expires_at is null then 'review_required' when c.expires_at<=private.receipt_clock() then 'expired' else 'active' end,
 'issued_at',c.issued_at,'expires_at',c.expires_at,'revoked_at',c.revoked_at,'replaced_at',c.replaced_at,'generation',c.generation,'last_access_at',c.last_access_at,
 'recovery_verified',c.recovery_verified_at is not null and c.recovery_email_hash=encode(extensions.digest(lower(trim(r.email)),'sha256'),'hex'),
 'recovery_blocked',c.recovery_blocked,'policy',(select to_jsonb(p)-'singleton' from private.receipt_policy p),
 'mail',(select jsonb_build_object('status',status,'last_error',last_error) from private.notifications where entity_id=p_id and event='receipt.verification' order by id desc limit 1),
 'audit',(select coalesce(jsonb_agg(to_jsonb(a) order by a.id desc),'[]') from (select id,actor_id,after_data,reason,created_at from private.commercial_audit
 where area='guest_receipt' and record_id=p_id::text and (p_before is null or id<p_before) order by id desc limit 50) a));
end $$;
create function public.guest_receipt_policy(p_actor uuid,p_data jsonb,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) or length(trim(coalesce(p_reason,''))) not between 20 and 500 or p_reason ~ '(^|[^a-fA-F0-9])[a-fA-F0-9]{64}([^a-fA-F0-9]|$)' or p_reason ~ '(^|[^0-9])[0-9]{8}([^0-9]|$)' then raise exception 'Owner authorization and a documented policy reason are required';end if;
 update private.receipt_policy set challenge_seconds=(p_data->>'challenge_seconds')::integer,max_attempts=(p_data->>'max_attempts')::integer,
 request_hour_limit=(p_data->>'request_hour_limit')::integer,identity_hour_limit=(p_data->>'identity_hour_limit')::integer,network_hour_limit=(p_data->>'network_hour_limit')::integer;
 perform private.receipt_event(null,'receipt_policy_changed',null,p_actor,'admin',p_reason,gen_random_uuid());
 return '{"saved":true}'::jsonb;
end $$;
-- Guard retries as well as reads; authenticated ownership is never downgraded to a guest grant.
alter function public.submit_work(uuid,text,text,uuid,jsonb,jsonb) rename to submit_work_before_receipt_lifecycle;
create function public.submit_work(p_id uuid,p_secret text,p_digest text,p_owner uuid,p_data jsonb,p_files jsonb) returns uuid language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from private.receipts where id=p_id)
 and not exists(select 1 from public.requests where id=p_id and owner_id=p_owner and p_owner is not null)
 and not exists(select 1 from public.orders where id=p_id and owner_id=p_owner and p_owner is not null)
 and not public.receipt_matches(p_id,p_secret) then raise exception 'Request access unavailable';end if;
 return public.submit_work_before_receipt_lifecycle(p_id,p_secret,p_digest,p_owner,p_data,p_files);
end $$;

create or replace function private.prepare_notification() returns trigger language plpgsql security definer set search_path='' as $$
declare o public.orders; r public.requests; j private.production_jobs; f private.fulfilments; c private.contact_enquiries; test_delivery boolean;
begin
 select email_test_mode into test_delivery from private.commerce_settings where singleton;
 new.mode:=coalesce(new.mode,case when test_delivery then 'test' else 'live' end);
 if new.event='receipt.verification' then
  select * into r from public.requests where id=new.entity_id;
  if not found or not public.guest_receipt_mail_current(new.entity_id,(new.payload->>'challenge_id')::uuid) then
   new.status:='skipped';new.last_error:='RECOVERY_CHALLENGE_UNAVAILABLE';return new;end if;
  new.recipient:=r.email;
  new.payload:=jsonb_build_object('name','there','kind','receipt','status','verification','customer_account',false,
   'challenge_id',new.payload->'challenge_id','challenge_expires_at',new.payload->'challenge_expires_at','sealed_challenge',new.payload->'sealed_challenge');
 elsif new.event like 'production.%' or new.event like 'dispatch.%' then
  select * into j from private.production_jobs where id=new.entity_id;
  if not found then new.status:='skipped';new.last_error:='MISSING_JOB';return new;end if;
  if j.order_id is not null then select * into o from public.orders where id=j.order_id;new.recipient:=o.email;
  else select * into r from public.requests where id=j.request_id;new.recipient:=r.email;end if;
  select * into f from private.fulfilments where job_id=j.id;
  new.mode:=j.mode;
  new.payload:=jsonb_build_object('name',coalesce(o.name,r.name),'kind','production','title',j.title,'status',j.status,
   'courier',f.courier,'tracking',f.tracking,'customer_account',coalesce(o.owner_id,r.owner_id) is not null);
 elsif new.event='contact.received' then
  select * into c from private.contact_enquiries where id=new.entity_id;
  if not found then new.status:='skipped';new.last_error:='MISSING_ENQUIRY';return new;end if;
  new.recipient:='chromazen.zen@gmail.com';
  new.payload:=jsonb_build_object('name','Chroma3D studio','kind','contact','status','received','title','New website enquiry','enquiry_name',c.name,'enquiry_email',c.email,'enquiry_message',c.message,'customer_account',false);
 elsif new.event like 'order.%' or new.event like 'payment.%' then
  select * into o from public.orders where id=new.entity_id;
  if not found then new.status:='skipped';new.last_error:='MISSING_ORDER';return new;end if;
  new.recipient:=case when new.event='payment.review_required' then 'chromazen.zen@gmail.com' else o.email end;
  new.payload:=jsonb_build_object('name',o.name,'kind','order','status',o.status,'payment_status',o.payment_status,
   'amount_minor',o.total_minor,'currency',o.currency,'customer_account',o.owner_id is not null,
   'title',case when o.request_id is not null then (select title from public.requests where id=o.request_id) end,
   'refunded_minor',case when new.mode='test' then coalesce((select refunded_minor from private.test_payment_captures where order_id=o.id),0)
     else coalesce((select refunded_minor from private.payments where order_id=o.id),0) end,
   'items',coalesce((select jsonb_agg(jsonb_build_object('name',i.product_name,'quantity',i.quantity,'format',i.format)) from public.order_items i where i.order_id=o.id),'[]'::jsonb));
 elsif new.event like 'print.%' or new.event like 'studio.%' then
  select * into r from public.requests where id=new.entity_id;
  if not found then new.status:='skipped';new.last_error:='MISSING_REQUEST';return new;end if;
  new.recipient:=r.email;
  new.payload:=jsonb_build_object('name',r.name,'kind',r.kind,'title',r.title,'status',r.status,'amount_minor',r.quote_minor,'currency','INR','customer_account',r.owner_id is not null);
 else new.status:='skipped';new.last_error:='UNSUPPORTED_EVENT';return new;end if;
 if new.recipient is null or new.recipient !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then new.status:='skipped';new.last_error:='INVALID_RECIPIENT';
 elsif (test_delivery or new.mode='test') and lower(new.recipient) not in
 ('chromazen.zen@gmail.com','chromazen.zen+customer1@gmail.com','chromazen.zen+customer2@gmail.com') then new.status:='skipped';new.last_error:='TEST_RECIPIENT_RESTRICTED';end if;
 if test_delivery then new.mode:='test';end if;return new;
end $$;

-- Explicitly close every new privileged RPC/helper, including trigger entry points.
do $$ declare f record;begin
 for f in select p.oid::regprocedure signature from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where (n.nspname='private' and p.proname in ('receipt_clock','receipt_event','receipt_audit_immutable','receipt_issued','receipt_root'))
 or (n.nspname='public' and (p.proname like 'guest_receipt_%' or p.proname in ('receipt_matches','submit_work','submit_work_before_receipt_lifecycle'))) loop
 execute format('revoke all on function %s from public,anon,authenticated',f.signature);
 execute format('grant execute on function %s to service_role',f.signature);
 end loop;
end $$;
