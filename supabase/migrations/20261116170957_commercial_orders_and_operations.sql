alter table public.orders add column commercial_snapshot jsonb;
alter table public.orders add column billing jsonb;
alter table public.orders add column request_id uuid references public.requests;
alter table public.requests add column commercial_details jsonb;
alter table private.payment_reviews drop constraint payment_reviews_reason_check;
alter table private.payment_reviews add constraint payment_reviews_reason_check
 check(reason in ('cancelled_order','amount_mismatch','partial_refund_review','stale_service_quote'));
create table private.request_quotes (
 id uuid primary key default gen_random_uuid(), request_id uuid not null references public.requests, revision integer not null,
 status text not null check(status in ('issued','accepted','superseded','withdrawn')), snapshot jsonb not null,
 valid_until timestamptz not null, production jsonb not null, terms text not null, bulk boolean not null default false,
 accepted_at timestamptz, accepted_by uuid references auth.users, created_by uuid not null references auth.users,
 created_at timestamptz not null default now(), unique(request_id,revision)
);
create unique index current_request_quote on private.request_quotes(request_id) where status in ('issued','accepted');
create table private.payment_milestones (
 id uuid primary key default gen_random_uuid(), quote_id uuid not null references private.request_quotes, position integer not null,
 description text not null, amount_minor bigint not null check(amount_minor>0), due_condition text not null check(due_condition in ('advance','before_delivery','agreed')),
 order_id uuid unique references public.orders, live_status text not null default 'unpaid', test_status text not null default 'unpaid',
 unique(quote_id,position), check(live_status in ('unpaid','paid','partially_refunded','refunded','review')),check(test_status in ('unpaid','paid','partially_refunded','refunded','review'))
);
create table private.production_jobs (
 id uuid primary key default gen_random_uuid(), order_id uuid references public.orders, request_id uuid references public.requests,
 quote_id uuid references private.request_quotes, mode text not null check(mode in ('test','live')), title text not null,
 status text not null default 'paid' check(status in ('awaiting_payment','paid','queued','printing','post_processing','quality_check','ready_dispatch','dispatched','delivered','failed','delayed','rework','cancelled')),
 material text not null default 'Studio to confirm', quantity integer not null default 1 check(quantity>0),
 estimated_hours numeric(12,3) check(estimated_hours>0), estimated_material_g numeric(12,3) check(estimated_material_g>0),
 estimates_verified boolean not null default false, priority integer not null default 50 check(priority between 0 and 100),
 setup_minutes integer check(setup_minutes>=0), planned_start timestamptz, planned_completion timestamptz,
 actual_start timestamptz, actual_completion timestamptz, qc_status text not null default 'pending' check(qc_status in ('pending','passed','failed')),
 updated_at timestamptz not null default now(), check(order_id is not null or request_id is not null),
 check((planned_start is null and planned_completion is null) or (planned_start is not null and planned_completion>planned_start))
);
create unique index production_order_once on private.production_jobs(order_id,mode) where order_id is not null;
create unique index production_quote_once on private.production_jobs(quote_id,mode) where quote_id is not null;
-- One physical production resource. Test schedules do not reserve real manufacturing capacity.
alter table private.production_jobs add constraint one_production_resource exclude using gist
 (tstzrange(planned_start,planned_completion,'[)') with &&)
 where (mode='live' and status in ('queued','printing','rework') and planned_start is not null);
create table private.fulfilments (
 id uuid primary key default gen_random_uuid(), job_id uuid not null unique references private.production_jobs,
 package_details jsonb not null, courier text not null, tracking text not null, dispatched_at timestamptz not null,
 delivered_at timestamptz, delivery_evidence text, created_by uuid not null references auth.users, updated_at timestamptz not null default now()
);
create table private.invoice_counters (series text primary key, next_number bigint not null check(next_number>0));
create table private.financial_documents (
 id uuid primary key default gen_random_uuid(), order_id uuid not null references public.orders, quote_id uuid references private.request_quotes,
 mode text not null check(mode in ('test','live')), kind text not null check(kind in ('invoice','credit_note')),
 number text not null unique check(length(number)<=16), original_id uuid references private.financial_documents,
 refund_id text, body jsonb not null, created_at timestamptz not null default now(), created_by uuid not null references auth.users
);
create unique index invoice_order_once on private.financial_documents(order_id,mode) where kind='invoice';
create unique index invoice_quote_once on private.financial_documents(quote_id,mode) where kind='invoice' and quote_id is not null;
create unique index credit_refund_once on private.financial_documents(mode,refund_id) where kind='credit_note';
create table private.contact_enquiries (
 id uuid primary key, name text not null check(length(trim(name)) between 1 and 100), email text not null,
 message text not null check(length(trim(message)) between 10 and 3000), digest text not null,
 status text not null default 'new' check(status in ('new','reviewed','closed')), created_at timestamptz not null default now()
);
create function private.immutable_financial() returns trigger language plpgsql set search_path='' as $$
begin raise exception 'Issued financial documents are immutable; use a credit note or correction record';end $$;
create trigger financial_documents_immutable before update or delete on private.financial_documents for each row execute function private.immutable_financial();
create function private.freeze_order_financials() returns trigger language plpgsql set search_path='' as $$
begin
 if old.commercial_snapshot is not null and (old.total_minor is distinct from new.total_minor or old.billing is distinct from new.billing
 or old.shipping is distinct from new.shipping or old.commercial_snapshot is distinct from new.commercial_snapshot) then
 raise exception 'The accepted order financial snapshot is immutable';end if;
 return new;
end $$;
create trigger freeze_commercial_order before update on public.orders for each row execute function private.freeze_order_financials();
create function private.freeze_order_items() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from public.orders where id=case when tg_op='DELETE' then old.order_id else new.order_id end and commercial_snapshot is not null) then
  raise exception 'Accepted order items are immutable';end if;
 return case when tg_op='DELETE' then old else new end;
end $$;
create trigger freeze_commercial_items before insert or update or delete on public.order_items for each row execute function private.freeze_order_items();
alter function public.submit_work(uuid,text,text,uuid,jsonb,jsonb) rename to submit_work_before_commercial;
create function public.submit_work(p_id uuid,p_secret text,p_digest text,p_owner uuid,p_data jsonb,p_files jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare snapshot jsonb; id uuid; previous private.receipts; line jsonb;
begin
 if p_data->>'kind'='order' then
  select * into previous from private.receipts where receipts.id=p_id;
  if found then
   if previous.secret_hash<>p_secret or previous.payload_hash<>p_digest then raise exception 'Request identifier conflict';end if;return p_id;
  end if;
  perform 1 from private.business_profile where singleton for share;
  perform 1 from public.variants where variants.id in(select (value->>'variant_id')::uuid from jsonb_array_elements(p_data->'items')) order by variants.id for share;
  snapshot:=public.commercial_cart(p_data);
  if (p_data->>'terms_id')::uuid is distinct from (snapshot->>'terms_id')::uuid then raise exception 'Acknowledge the current terms before payment';end if;
  for line in select * from jsonb_array_elements(snapshot->'lines') where value->>'format'='stl' loop
   if not coalesce(p_data->'digital_ack','[]'::jsonb) @> jsonb_build_array(line->>'licence_id') then raise exception 'Acknowledge the product-specific STL licence';end if;
  end loop;
 end if;
 id:=public.submit_work_before_commercial(p_id,p_secret,p_digest,p_owner,p_data,p_files);
 if snapshot is not null then
  update public.orders set total_minor=(snapshot->>'total_minor')::bigint,billing=p_data->'billing',commercial_snapshot=snapshot where orders.id=p_id;
 end if;
 return id;
end $$;
-- Refresh the queued acknowledgement snapshot after the authoritative order totals are installed.
create function private.refresh_order_notice() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if old.commercial_snapshot is null and new.commercial_snapshot is not null then
  update private.notifications set payload=payload||jsonb_build_object('amount_minor',new.total_minor,
   'tax_minor',new.commercial_snapshot->'tax_minor','shipping_minor',new.commercial_snapshot->'shipping_total_minor')
   where entity_id=new.id and event='order.submitted' and status='pending';
 end if;return new;
end $$;
create trigger refresh_commercial_notice after update on public.orders for each row execute function private.refresh_order_notice();
create function public.commercial_quote_issue(p_id uuid,p_data jsonb,p_actor uuid) returns uuid language plpgsql security definer set search_path='' as $$
declare r public.requests; q uuid; snap jsonb; line jsonb; state text; amount bigint; first bigint; position integer:=0; total bigint:=0; m jsonb;
 b private.business_profile; pin private.shipping_pins; zone private.shipping_zones; shipping_line jsonb; shipping_amount bigint:=0; shipping_rule uuid; includes_tax boolean;
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) then raise exception 'Owner required';end if;
 select * into strict r from public.requests where id=p_id for update;
 if r.status in ('cancelled','rejected','completed','shipped') then raise exception 'Request is not eligible for a new quotation';end if;
 if exists(select 1 from private.request_quotes x join private.payment_milestones m on m.quote_id=x.id
  where x.request_id=p_id and (m.live_status<>'unpaid' or m.test_status<>'unpaid')) then raise exception 'Paid quotation revisions require a separately agreed adjustment/refund';end if;
 state:=private.billing_check(r.commercial_details->'billing');
 if not coalesce((p_data->>'reviewed')::boolean,false) or length(trim(coalesce(p_data->>'terms','')))<20
 or not coalesce((p_data#>>'{production,verified}')::boolean,false)
 or (p_data#>>'{production,material_g}')::numeric is null or (p_data#>>'{production,material_g}')::numeric<=0
 or (p_data#>>'{production,hours}')::numeric is null or (p_data#>>'{production,hours}')::numeric<=0
 or nullif(p_data#>>'{production,evidence}','') is null then raise exception 'Review printability, manufacturing estimates and quotation terms first';end if;
 if (p_data->>'valid_until')::timestamptz<=now() or p_data->>'valid_until' is null then raise exception 'A future quotation expiry is required';end if;
 if not exists(select 1 from private.policy_documents where slug='terms' and approved) then raise exception 'Terms await owner approval';end if;
 amount:=(p_data->>'amount_minor')::bigint;
 if amount is null or amount<=0 then raise exception 'A positive approved quotation is required';end if;
 if not exists(select 1 from private.tax_rules where id=(p_data->>'tax_rule_id')::uuid and category=case when r.kind='print' then 'printing' else 'design' end) then raise exception 'Service tax classification mismatch';end if;
 line:=private.tax_line(amount,(p_data->>'tax_rule_id')::uuid,state,r.title,1)||jsonb_build_object('format','service');
 snap:=jsonb_build_object('version',1,'currency','INR','lines',jsonb_build_array(line),'total_minor',(line->>'total_minor')::bigint,
  'tax_minor',(line->>'tax_minor')::bigint,'shipping_total_minor',0,'billing',r.commercial_details->'billing','place_of_supply',state,
  'terms_id',(select id from private.policy_documents where slug='terms' and approved order by version desc limit 1));
 if r.kind='print' or coalesce((p_data->>'delivery_required')::boolean,true) then
  if not coalesce((p_data->>'shipping_reviewed')::boolean,false) then raise exception 'Review shipping before issuing a physical-delivery quotation';end if;
  select sp.* into pin from private.shipping_pins sp where sp.pin=r.commercial_details#>>'{billing,pin}' and sp.approved and sp.serviceable and sp.state_code=state;
  if not found then raise exception 'Quotation destination needs approved courier serviceability';end if;
  select * into zone from private.shipping_zones where id=pin.zone_id and approved;
  if coalesce((p_data->>'manual_shipping_quote')::boolean,false) then
   shipping_amount:=(p_data->>'shipping_amount_minor')::bigint;includes_tax:=(p_data->>'shipping_price_inclusive')::boolean;
   if shipping_amount is null or shipping_amount<=0 or includes_tax is null or length(trim(coalesce(p_data->>'shipping_evidence','')))<10 then raise exception 'Approve the special shipping charge and courier evidence';end if;
  else
   if zone.rate_minor is null or zone.price_inclusive is null or zone.max_weight_g is null or zone.max_longest_mm is null
   or (p_data#>>'{production,package_weight_g}')::numeric is null or (p_data#>>'{production,package_longest_mm}')::numeric is null
   or (p_data#>>'{production,package_weight_g}')::numeric>zone.max_weight_g or (p_data#>>'{production,package_longest_mm}')::numeric>zone.max_longest_mm then
    raise exception 'Use a reviewed special shipping quotation for this package';end if;
   shipping_amount:=zone.rate_minor;includes_tax:=zone.price_inclusive;
  end if;
  select * into b from private.business_profile where singleton;
  shipping_rule:=case when b.shipping_tax_treatment='allocate' then (p_data->>'tax_rule_id')::uuid when b.shipping_tax_treatment='separate' then b.shipping_tax_rule end;
  if not exists(select 1 from private.tax_rules where id=shipping_rule and price_inclusive=includes_tax) then raise exception 'Shipping tax treatment needs accountant approval';end if;
  shipping_line:=private.tax_line(shipping_amount,shipping_rule,state,'Shipping',1)||jsonb_build_object('format','shipping');
  snap:=snap||jsonb_build_object('lines',jsonb_build_array(line,shipping_line),'total_minor',(line->>'total_minor')::bigint+(shipping_line->>'total_minor')::bigint,
   'tax_minor',(line->>'tax_minor')::bigint+(shipping_line->>'tax_minor')::bigint,'shipping_total_minor',(shipping_line->>'total_minor')::bigint);
 end if;
 update private.request_quotes set status='superseded' where request_id=p_id and status in ('issued','accepted');
 insert into private.request_quotes(request_id,revision,status,snapshot,valid_until,production,terms,bulk,created_by)
 values(p_id,coalesce((select max(revision)+1 from private.request_quotes where request_id=p_id),1),'issued',snap,
  (p_data->>'valid_until')::timestamptz,p_data->'production',p_data->>'terms',coalesce((p_data->>'bulk')::boolean,false),p_actor) returning id into q;
 amount:=(snap->>'total_minor')::bigint;
 if coalesce((p_data->>'bulk')::boolean,false) or jsonb_typeof(p_data->'milestones')='array' then
  if jsonb_array_length(p_data->'milestones') not between 1 and 12 then raise exception 'Approve a complete milestone schedule';end if;
  for m in select * from jsonb_array_elements(p_data->'milestones') loop
   position:=position+1;
   insert into private.payment_milestones(quote_id,position,description,amount_minor,due_condition)
   values(q,position,m->>'description',(m->>'amount_minor')::bigint,m->>'due_condition');total:=total+(m->>'amount_minor')::bigint;
  end loop;
  if total<>amount then raise exception 'Milestones must exactly equal the approved quotation total';end if;
 elsif r.kind='print' then
  insert into private.payment_milestones(quote_id,position,description,amount_minor,due_condition) values(q,1,'Full payment after quotation acceptance',amount,'advance');
 else
  first:=amount/2;
  if first<=0 then raise exception 'Quotation is too small for two milestones';end if;
  insert into private.payment_milestones(quote_id,position,description,amount_minor,due_condition)
  values(q,1,'50% advance',first,'advance'),(q,2,'Balance before final delivery',amount-first,'before_delivery');
 end if;
 update public.requests set quote_minor=amount,valid_until=(p_data->>'valid_until')::timestamptz,status=case when kind='print' then 'quoted' else status end where id=p_id;
 insert into public.request_history(request_id,status,note,actor_id) values(p_id,r.status,'Commercial quotation revision issued',p_actor);
 insert into private.notifications(entity_id,event,mode,dedupe_key) values(p_id,r.kind||'.quotation_issued',null,'quote:issued:'||q);
 return q;
end $$;
create function public.commercial_quote_accept(p_id uuid,p_quote uuid,p_actor uuid,p_terms uuid)
returns void language plpgsql security definer set search_path='' as $$
declare q private.request_quotes; r public.requests;
begin
 select * into strict r from public.requests where id=p_id for update;
 select * into strict q from private.request_quotes where id=p_quote and request_id=p_id for update;
 if q.status not in ('issued','accepted') or q.valid_until<=now() then raise exception 'Quotation expired or superseded';end if;
 if p_terms is distinct from (q.snapshot->>'terms_id')::uuid then raise exception 'Acknowledge the quoted terms';end if;
 if q.status='accepted' then return;end if;
 update private.request_quotes set status='accepted',accepted_at=now(),accepted_by=p_actor where id=q.id;
 if r.kind='print' then update public.requests set status='accepted' where id=p_id;end if;
 insert into public.request_history(request_id,status,note,actor_id) values(p_id,'accepted','Commercial quotation accepted',p_actor);
 insert into private.notifications(entity_id,event,mode,dedupe_key) values(p_id,r.kind||'.quotation_accepted',null,'quote:accepted:'||q.id);
end $$;
create function public.commercial_request_billing(p_id uuid,p_billing jsonb,p_actor uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 perform private.billing_check(p_billing);
 if exists(select 1 from private.request_quotes where request_id=p_id and status='accepted') then raise exception 'Accepted billing is frozen; request a reviewed revision';end if;
 update public.requests set commercial_details=jsonb_build_object('billing',p_billing) where id=p_id;
 insert into public.request_history(request_id,status,note,actor_id) select id,status,'Billing details provided',p_actor from public.requests where id=p_id;
end $$;
create function public.commercial_service_order(p_id uuid,p_milestone uuid,p_mode text) returns uuid language plpgsql security definer set search_path='' as $$
declare q private.request_quotes; r public.requests; m private.payment_milestones; created_order uuid; receipt private.receipts;
begin
 perform private.check_gateway_mode(p_mode);
 select * into strict r from public.requests where requests.id=p_id for update;
 select x.* into strict q from private.request_quotes x join private.payment_milestones pm on pm.quote_id=x.id where pm.id=p_milestone and x.request_id=p_id for update of x;
 select * into strict m from private.payment_milestones where payment_milestones.id=p_milestone for update;
 if q.status<>'accepted' or q.valid_until<=now() then raise exception 'A current accepted quotation is required';end if;
 if m.due_condition='before_delivery' and exists(select 1 from private.payment_milestones p where p.quote_id=q.id and p.position<m.position
  and case when p_mode='test' then p.test_status else p.live_status end not in ('paid','partially_refunded')) then raise exception 'Complete earlier milestones first';end if;
 if m.order_id is not null then
  if (select commercial_snapshot->>'mode' from public.orders where orders.id=m.order_id) is distinct from p_mode then raise exception 'Use a new quotation when changing payment environment';end if;
  return m.order_id;
 end if;
 created_order:=gen_random_uuid();select * into strict receipt from private.receipts where receipts.id=p_id;
 insert into private.receipts(id,secret_hash,payload_hash) values(created_order,receipt.secret_hash,encode(extensions.digest(q.id::text||m.id::text,'sha256'),'hex'));
 insert into public.orders(id,owner_id,name,email,total_minor,billing,request_id,commercial_snapshot)
 values(created_order,r.owner_id,r.name,r.email,m.amount_minor,q.snapshot->'billing',p_id,q.snapshot||jsonb_build_object('quote_id',q.id,'milestone_id',m.id,'milestone_amount_minor',m.amount_minor,'mode',p_mode));
 update private.payment_milestones set order_id=created_order where payment_milestones.id=m.id;
 return created_order;
end $$;
create function public.commercial_payable(p_order uuid,p_mode text) returns boolean language plpgsql stable security definer set search_path='' as $$
declare o public.orders; q private.request_quotes;
begin
 perform private.check_gateway_mode(p_mode);select * into strict o from public.orders where id=p_order;
 if o.commercial_snapshot is null then raise exception 'This legacy order needs a fresh commercially reviewed checkout';end if;
 if o.request_id is not null then
  select * into strict q from private.request_quotes where id=(o.commercial_snapshot->>'quote_id')::uuid;
  if q.status<>'accepted' or q.valid_until<=now() or o.commercial_snapshot->>'mode' is distinct from p_mode then raise exception 'Quotation expired, changed or payment mode mismatched';end if;
 end if;
 return true;
end $$;
create function private.sync_commercial_payment() returns trigger language plpgsql security definer set search_path='' as $$
declare o public.orders; q private.request_quotes; m private.payment_milestones; v_mode text; refunded bigint; paid_id text; paid_status text; initial_due boolean;
begin
 v_mode:=case when tg_table_name='test_payment_captures' then 'test' else 'live' end;
 select * into strict o from public.orders where id=new.order_id;
 refunded:=new.refunded_minor;paid_id:=case when v_mode='test' then to_jsonb(new)->>'capture_id' else to_jsonb(new)->>'id' end;
 if refunded>0 and refunded<new.amount_minor then
  insert into private.payment_reviews(order_id,mode,payment_id,amount_minor,currency,reason)
  values(o.id,v_mode,paid_id,new.amount_minor,'INR','partial_refund_review') on conflict(mode,payment_id) do nothing;
 end if;
 paid_status:=case when refunded>=new.amount_minor then 'refunded' when refunded>0 then 'partially_refunded' else 'paid' end;
 if o.request_id is not null then
  select * into strict m from private.payment_milestones where order_id=o.id for update;
  select * into strict q from private.request_quotes where id=m.quote_id;
  if q.status<>'accepted' or o.commercial_snapshot->>'mode' is distinct from v_mode or (q.valid_until<now() and tg_op='INSERT') then
   insert into private.payment_reviews(order_id,mode,payment_id,amount_minor,currency,reason)
   values(o.id,v_mode,paid_id,new.amount_minor,'INR','stale_service_quote') on conflict(mode,payment_id) do nothing;paid_status:='review';
  end if;
  if v_mode='test' then update private.payment_milestones set test_status=paid_status where id=m.id;
  else update private.payment_milestones set live_status=paid_status where id=m.id;end if;
  select not exists(select 1 from private.payment_milestones pm where pm.quote_id=q.id and pm.due_condition in ('advance','agreed')
    and case when v_mode='test' then pm.test_status else pm.live_status end not in ('paid','partially_refunded')) into initial_due;
  if initial_due and paid_status in ('paid','partially_refunded') then
   insert into private.production_jobs(request_id,quote_id,mode,title,material,estimated_hours,estimated_material_g,estimates_verified)
   values(o.request_id,q.id,v_mode,(select title from public.requests where id=o.request_id),coalesce(q.production->>'material','Studio confirmed'),
    (q.production->>'hours')::numeric,(q.production->>'material_g')::numeric,true) on conflict(quote_id,mode) where quote_id is not null do nothing;
  end if;
  insert into private.commercial_audit(area,record_id,before_data,after_data,reason)
  select 'milestone',m.id::text,to_jsonb(m),to_jsonb(pm),'Provider-verified '||v_mode||' payment/refund' from private.payment_milestones pm where pm.id=m.id;
  if paid_status in ('refunded','review') then update private.production_jobs set status='delayed',updated_at=now() where quote_id=q.id and production_jobs.mode=v_mode and status not in ('cancelled','delivered');end if;
 elsif exists(select 1 from public.order_items where order_id=o.id and format='print') then
  if paid_status in ('paid','partially_refunded') then
   insert into private.production_jobs(order_id,mode,title,quantity)
   values(o.id,v_mode,'Printed order '||left(o.id::text,8),(select sum(quantity)::integer from public.order_items where order_id=o.id and format='print'))
   on conflict(order_id,mode) where order_id is not null do nothing;
  else update private.production_jobs set status='delayed',updated_at=now() where order_id=o.id and production_jobs.mode=v_mode and status not in ('cancelled','delivered');end if;
 end if;
 return new;
end $$;
create trigger sync_test_service_payment after insert or update of refunded_minor on private.test_payment_captures for each row execute function private.sync_commercial_payment();
create trigger sync_live_service_payment after insert or update of refunded_minor on private.payments for each row execute function private.sync_commercial_payment();
create function private.final_delivery_ready(p_request uuid) returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from private.request_quotes q where q.request_id=p_request and q.status='accepted'
  and exists(select 1 from private.payment_milestones where quote_id=q.id)
  and not exists(select 1 from private.payment_milestones where quote_id=q.id and live_status not in ('paid','partially_refunded'))
  and exists(select 1 from private.production_jobs j where j.quote_id=q.id and j.mode='live' and j.qc_status='passed'))
$$;
create function public.commercial_final_access(p_id uuid) returns boolean language sql stable security definer set search_path='' as $$ select private.final_delivery_ready(p_id) $$;
alter function public.advance_work(uuid,uuid,boolean,text,text,bigint,timestamptz,uuid,boolean) rename to advance_work_before_commercial;
create function public.advance_work(p_id uuid,p_actor uuid,p_admin boolean,p_status text,p_note text,p_amount bigint default null,p_until timestamptz default null,p_file uuid default null,p_internal boolean default false)
returns void language plpgsql security definer set search_path='' as $$
begin
 if p_status in ('manufacturing','shipped','completed') then raise exception 'Use the payment-gated production and fulfilment queue';end if;
 if p_status in ('quoted','accepted') then raise exception 'Use versioned commercial quotations and their acceptance terms';end if;
 perform public.advance_work_before_commercial(p_id,p_actor,p_admin,p_status,p_note,p_amount,p_until,p_file,p_internal);
end $$;
create function private.final_file_visible(p_id uuid) returns boolean language sql stable security definer set search_path='' as $$
 select (select private.is_admin()) or (exists(select 1 from public.requests where id=p_id and owner_id=(select auth.uid())) and private.final_delivery_ready(p_id))
$$;
drop policy owned_files on public.request_files;
create policy owned_files on public.request_files for select to authenticated using
 (exists(select 1 from public.requests r where r.id=request_id) and (purpose<>'final' or private.final_file_visible(request_id)));
create function public.commercial_production(p_data jsonb,p_actor uuid) returns uuid language plpgsql security definer set search_path='' as $$
declare j private.production_jobs; next text:=p_data->>'status'; paid boolean; balance boolean; f private.fulfilments; old jsonb;
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) or length(trim(coalesce(p_data->>'reason','')))<5 then raise exception 'Owner and audit reason are required';end if;
 select * into strict j from private.production_jobs where id=(p_data->>'id')::uuid for update;old:=to_jsonb(j);
 if j.quote_id is not null then
  select not exists(select 1 from private.payment_milestones where quote_id=j.quote_id and due_condition in ('advance','agreed')
   and case when j.mode='test' then test_status else live_status end not in ('paid','partially_refunded')),
   not exists(select 1 from private.payment_milestones where quote_id=j.quote_id and case when j.mode='test' then test_status else live_status end not in ('paid','partially_refunded')) into paid,balance;
 else
  if j.mode='test' then select exists(select 1 from private.test_payment_captures where order_id=j.order_id and refunded_minor<amount_minor) into paid;
  else select exists(select 1 from private.payments where order_id=j.order_id and refunded_minor<amount_minor) into paid;end if;balance:=paid;
 end if;
 if next not in ('awaiting_payment','cancelled','delayed','failed') and not coalesce(paid,false) then raise exception 'Verified payment is required before manufacturing';end if;
 if next in ('ready_dispatch','dispatched','delivered') and (not coalesce(balance,false) or p_data->>'qc_status'<>'passed') then raise exception 'All milestones and quality control must be complete';end if;
 if next in ('dispatched','delivered') then raise exception 'Use audited fulfilment actions for dispatch or delivery';end if;
 if next in ('queued','printing','rework') and (not coalesce((p_data->>'estimates_verified')::boolean,false)
 or (p_data->>'estimated_hours')::numeric is null or (p_data->>'estimated_hours')::numeric<=0
 or (p_data->>'estimated_material_g')::numeric is null or (p_data->>'estimated_material_g')::numeric<=0
 or (p_data->>'setup_minutes')::integer is null or p_data->>'planned_start' is null or p_data->>'planned_completion' is null) then raise exception 'Reviewed estimates, setup allowance and a non-overlapping schedule are required';end if;
 if next in ('queued','printing','rework') and extract(epoch from ((p_data->>'planned_completion')::timestamptz-(p_data->>'planned_start')::timestamptz))
  <(p_data->>'estimated_hours')::numeric*3600+(p_data->>'setup_minutes')::integer*60 then raise exception 'Schedule is shorter than the reviewed machine/setup estimate';end if;
 update private.production_jobs set status=next,material=coalesce(p_data->>'material',j.material),priority=coalesce((p_data->>'priority')::integer,j.priority),
  estimated_hours=(p_data->>'estimated_hours')::numeric,estimated_material_g=(p_data->>'estimated_material_g')::numeric,
  estimates_verified=coalesce((p_data->>'estimates_verified')::boolean,false),setup_minutes=(p_data->>'setup_minutes')::integer,
  planned_start=(p_data->>'planned_start')::timestamptz,planned_completion=(p_data->>'planned_completion')::timestamptz,
  actual_start=case when next='printing' then coalesce(j.actual_start,now()) else j.actual_start end,
  actual_completion=case when next in ('post_processing','quality_check','ready_dispatch') then coalesce(j.actual_completion,now()) else j.actual_completion end,
  qc_status=coalesce(p_data->>'qc_status',j.qc_status),updated_at=now() where id=j.id;
 insert into private.commercial_audit(actor_id,area,record_id,before_data,after_data,reason)
 select p_actor,'production',id::text,old,to_jsonb(x),p_data->>'reason' from private.production_jobs x where id=j.id;
 insert into private.notifications(entity_id,event,mode,dedupe_key) values(j.id,'production.changed',j.mode,'production:'||j.id||':'||gen_random_uuid());
 return j.id;
end $$;
create function public.commercial_dispatch(p_data jsonb,p_actor uuid) returns uuid language plpgsql security definer set search_path='' as $$
declare j private.production_jobs; result_id uuid; paid boolean; previous jsonb;
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) then raise exception 'Owner required';end if;
 select * into strict j from private.production_jobs where production_jobs.id=(p_data->>'job_id')::uuid for update;
 if j.quote_id is not null then select not exists(select 1 from private.payment_milestones where quote_id=j.quote_id and case when j.mode='test' then test_status else live_status end not in ('paid','partially_refunded')) into paid;
 elsif j.mode='test' then select exists(select 1 from private.test_payment_captures where order_id=j.order_id and refunded_minor<amount_minor) into paid;
 else select exists(select 1 from private.payments where order_id=j.order_id and refunded_minor<amount_minor) into paid;end if;
 if not coalesce(paid,false) or j.qc_status<>'passed' then raise exception 'Payment and quality control are required for dispatch';end if;
 if coalesce((p_data->>'delivered')::boolean,false) then
  if j.status<>'dispatched' or length(trim(coalesce(p_data->>'delivery_evidence','')))<8 then raise exception 'Explicit delivery evidence is required';end if;
  update private.fulfilments set delivered_at=now(),delivery_evidence=p_data->>'delivery_evidence',updated_at=now() where job_id=j.id returning fulfilments.id into result_id;
  if not found then raise exception 'No dispatch record';end if;update private.production_jobs set status='delivered' where production_jobs.id=j.id;
 else
  if j.status<>'ready_dispatch' or length(trim(coalesce(p_data->>'courier','')))<2 or length(trim(coalesce(p_data->>'tracking','')))<3
  or (p_data#>>'{package_details,weight_g}')::numeric is null or (p_data#>>'{package_details,weight_g}')::numeric<=0
  or p_data->>'dispatched_at' is null or (p_data->>'dispatched_at')::timestamptz>now()+interval '5 minutes' then raise exception 'Ready package, courier, tracking and actual dispatch date are required';end if;
  insert into private.fulfilments(job_id,package_details,courier,tracking,dispatched_at,created_by)
  values(j.id,p_data->'package_details',p_data->>'courier',p_data->>'tracking',(p_data->>'dispatched_at')::timestamptz,p_actor) returning fulfilments.id into result_id;
  update private.production_jobs set status='dispatched' where production_jobs.id=j.id;
 end if;
 insert into private.commercial_audit(actor_id,area,record_id,after_data,reason)
 select p_actor,'fulfilment',result_id::text,to_jsonb(f),case when (p_data->>'delivered')::boolean then 'Delivery confirmed with evidence' else 'Manual courier dispatch recorded' end from private.fulfilments f where f.id=result_id;
 insert into private.notifications(entity_id,event,mode,dedupe_key) values(j.id,case when (p_data->>'delivered')::boolean then 'dispatch.delivered' else 'dispatch.sent' end,j.mode,
  'fulfilment:'||result_id||':'||coalesce(p_data->>'delivered','false')) on conflict(dedupe_key) do nothing;
 return result_id;
end $$;
create function public.commercial_request_read(p_id uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('billing',(select commercial_details->'billing' from public.requests where id=p_id),
 'quotes',coalesce((select jsonb_agg(to_jsonb(q)||jsonb_build_object('milestones',(select jsonb_agg(to_jsonb(m) order by position) from private.payment_milestones m where m.quote_id=q.id))) from private.request_quotes q where q.request_id=p_id),'[]'::jsonb),
 'production',coalesce((select jsonb_agg(to_jsonb(j)||jsonb_build_object('fulfilment',(select to_jsonb(f)-'created_by' from private.fulfilments f where f.job_id=j.id))) from private.production_jobs j where request_id=p_id),'[]'::jsonb),
 'final_files_released',private.final_delivery_ready(p_id))
$$;
create function public.commercial_operations() returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('jobs',coalesce((select jsonb_agg(to_jsonb(j)||jsonb_build_object('fulfilment',(select to_jsonb(f) from private.fulfilments f where f.job_id=j.id)) order by priority,planned_start) from private.production_jobs j),'[]'::jsonb),
 'enquiries',coalesce((select jsonb_agg(to_jsonb(e) order by created_at desc) from private.contact_enquiries e),'[]'::jsonb),
 'documents',coalesce((select jsonb_agg(jsonb_build_object('id',id,'number',number,'order_id',order_id,'mode',mode,'kind',kind,'created_at',created_at)) from private.financial_documents),'[]'::jsonb),
 'email_issues',coalesce((select jsonb_agg(jsonb_build_object('id',id,'event',event,'status',status,'error',last_error,'attempts',attempts)) from private.notifications where status in ('failed','unknown','retry')),'[]'::jsonb),
 'financial_reviews',coalesce((select jsonb_agg(to_jsonb(p)) from private.payment_reviews p),'[]'::jsonb))
$$;
create function public.commercial_contact(p_id uuid,p_name text,p_email text,p_message text) returns uuid language plpgsql security definer set search_path='' as $$
declare fingerprint text;
begin
 if p_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' or length(p_email)>254 then raise exception 'Valid email required';end if;
 fingerprint:=encode(extensions.digest(p_name||p_email||p_message,'sha256'),'hex');
 if exists(select 1 from private.contact_enquiries where id=p_id and digest<>fingerprint) then raise exception 'Enquiry identifier conflict';end if;
 insert into private.contact_enquiries(id,name,email,message,digest) values(p_id,p_name,p_email,p_message,fingerprint) on conflict(id) do nothing;
 if found then insert into private.notifications(entity_id,event,mode,dedupe_key) values(p_id,'contact.received',null,'contact:'||p_id);end if;
 return p_id;
end $$;
create function public.commercial_invoice(p_order uuid,p_mode text,p_actor uuid,p_refund text default null,p_allocations jsonb default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare b private.business_profile; o public.orders; invoice private.financial_documents; refund private.gateway_refunds; snap jsonb; lines jsonb; line jsonb;
 id uuid; fy integer; series text; sequence bigint; number text; payrefs jsonb; amount bigint; sum_credit bigint:=0; a jsonb; idx integer; credited bigint;
taxable bigint; tax bigint; cgst bigint; sgst bigint; igst bigint; old_taxable bigint; old_cgst bigint; old_sgst bigint; old_igst bigint;
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) then raise exception 'Owner required';end if;
 perform private.check_gateway_mode(p_mode);select * into strict b from private.business_profile where singleton for share;
 select * into strict o from public.orders where orders.id=p_order for update;snap:=o.commercial_snapshot;
 if snap is null or not b.tax_approved or b.legal_name is null or b.gstin is null or b.address is null then raise exception 'Complete reviewed legal/tax and order snapshots first';end if;
 if p_mode='live' and (not b.invoice_approved or not b.fiscal_requirements_reviewed) then raise exception 'Live invoicing requires owner/accountant approval';end if;
 if p_refund is null and o.request_id is not null and exists(select 1 from private.payment_milestones where quote_id=(snap->>'quote_id')::uuid
  and case when p_mode='test' then test_status else live_status end not in ('paid','partially_refunded')) then raise exception 'Service final invoice requires all milestones; advance receipt/tax timing remains an accountant launch gate';end if;
 if p_mode='test' then select jsonb_agg(capture_id) into payrefs from private.test_payment_captures where order_id=o.id or order_id in(select order_id from private.payment_milestones where quote_id=nullif(snap->>'quote_id','')::uuid);
 else select jsonb_agg(payments.id) into payrefs from private.payments where order_id=o.id or order_id in(select order_id from private.payment_milestones where quote_id=nullif(snap->>'quote_id','')::uuid);end if;
 if payrefs is null then raise exception 'Verified provider payment required';end if;
 perform pg_advisory_xact_lock(hashtextextended('invoice:'||coalesce(snap->>'quote_id',o.id::text)||p_mode,0));
 if p_refund is null then
  select financial_documents.id into id from private.financial_documents where mode=p_mode and kind='invoice' and (order_id=o.id or (quote_id is not null and quote_id=(snap->>'quote_id')::uuid));
  if found then return id;end if;
  lines:=snap->'lines';amount:=(snap->>'total_minor')::bigint;
 else
  select * into strict invoice from private.financial_documents where mode=p_mode and kind='invoice' and (order_id=o.id or quote_id=nullif(snap->>'quote_id','')::uuid);
  select * into strict refund from private.gateway_refunds where mode=p_mode and refund_id=p_refund;
  if not exists(select 1 from private.payments p where p.order_id=o.id and p.id='razorpay:'||refund.payment_id)
   and not exists(select 1 from private.test_payment_captures where order_id=o.id and capture_id=refund.payment_id) then raise exception 'Refund does not belong to this invoice';end if;
  select financial_documents.id into id from private.financial_documents where mode=p_mode and refund_id=p_refund;if found then return id;end if;
  if jsonb_typeof(p_allocations) is distinct from 'array' or jsonb_array_length(p_allocations)<1 then raise exception 'Allocate the processed refund to original invoice lines';end if;
  lines:='[]';
  for a in select * from jsonb_array_elements(p_allocations) loop
   idx:=(a->>'index')::integer;amount:=(a->>'amount_minor')::bigint;line:=invoice.body->'lines'->idx;
   if idx is null or idx<0 or idx>=jsonb_array_length(invoice.body->'lines') or line is null or amount is null or amount<=0 then raise exception 'Invalid credit line';end if;
   select coalesce(sum((x->>'total_minor')::bigint),0),coalesce(sum((x->>'taxable_minor')::bigint),0),coalesce(sum((x->>'cgst_minor')::bigint),0),
    coalesce(sum((x->>'sgst_minor')::bigint),0),coalesce(sum((x->>'igst_minor')::bigint),0) into credited,old_taxable,old_cgst,old_sgst,old_igst
    from private.financial_documents d cross join lateral jsonb_array_elements(d.body->'lines') x
    where d.original_id=invoice.id and (x->>'original_index')::integer=idx;
   if amount+credited>(line->>'total_minor')::bigint or exists(select 1 from jsonb_array_elements(lines) x where (x->>'original_index')::integer=idx) then raise exception 'Credit exceeds uncredited original value';end if;
   if amount+credited=(line->>'total_minor')::bigint then
    taxable:=(line->>'taxable_minor')::bigint-old_taxable;cgst:=(line->>'cgst_minor')::bigint-old_cgst;
    sgst:=(line->>'sgst_minor')::bigint-old_sgst;igst:=(line->>'igst_minor')::bigint-old_igst;tax:=cgst+sgst+igst;
   else
    taxable:=round(amount::numeric*(line->>'taxable_minor')::bigint/(line->>'total_minor')::bigint);tax:=amount-taxable;
    if (line->>'igst_minor')::bigint>0 then igst:=tax;cgst:=0;sgst:=0;else igst:=0;cgst:=tax/2;sgst:=tax-cgst;end if;
   end if;
   lines:=lines||jsonb_build_array(line||jsonb_build_object('original_index',idx,'total_minor',amount,'taxable_minor',taxable,'tax_minor',tax,'cgst_minor',cgst,'sgst_minor',sgst,'igst_minor',igst));sum_credit:=sum_credit+amount;
  end loop;
  if sum_credit<>refund.amount_minor then raise exception 'Credit allocations must equal the processed refund amount';end if;amount:=sum_credit;
 end if;
 fy:=extract(year from timezone('Asia/Kolkata',now()))::integer-case when extract(month from timezone('Asia/Kolkata',now()))<4 then 1 else 0 end;
 series:=b.invoice_prefix||case when p_mode='test' then 'T' else 'I' end||right(fy::text,2)||case when p_refund is null then '-' else 'C' end;
 insert into private.invoice_counters values(series,2) on conflict on constraint invoice_counters_pkey do update set next_number=invoice_counters.next_number+1 returning next_number-1 into sequence;
 number:=series||lpad(sequence::text,8,'0');
 insert into private.financial_documents(order_id,quote_id,mode,kind,number,original_id,refund_id,created_by,body)
 values(o.id,nullif(snap->>'quote_id','')::uuid,p_mode,case when p_refund is null then 'invoice' else 'credit_note' end,number,invoice.id,p_refund,p_actor,
 jsonb_build_object('test_document',p_mode='test','title',case when p_mode='test' then 'TEST DOCUMENT — NOT A TAX INVOICE' else case when p_refund is null then 'Tax Invoice' else 'Credit Note' end end,
 'number',number,'date',timezone('Asia/Kolkata',now())::date,'seller',jsonb_build_object('legal_name',b.legal_name,'trade_name',b.trade_name,'gstin',b.gstin,'address',b.address),
 'customer',jsonb_build_object('name',o.name,'billing',o.billing),'place_of_supply',snap->'place_of_supply','lines',lines,'total_minor',amount,
 'payment_references',payrefs,'original_invoice',invoice.number,'refund_reference',p_refund,'currency','INR')) returning financial_documents.id into id;
 return id;
end $$;
create or replace function private.prepare_notification() returns trigger language plpgsql security definer set search_path='' as $$
declare o public.orders; r public.requests; j private.production_jobs; f private.fulfilments; c private.contact_enquiries; test_delivery boolean;
begin
 select email_test_mode into test_delivery from private.commerce_settings where singleton;
 new.mode:=coalesce(new.mode,case when test_delivery then 'test' else 'live' end);
 if new.event like 'production.%' or new.event like 'dispatch.%' then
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
insert into private.policy_documents(slug,version,title,body) values
('privacy-policy',1,'Privacy policy — owner review draft',
'Chroma3D is operated by Sriram Venkateshan, a proprietor based in Chennai, Tamil Nadu. Contact chromazen.zen@gmail.com about this draft or privacy requests.

Accounts store your email and authentication information through Supabase Auth. Orders and enquiries store the contact, billing, delivery and project information you submit. Model inspection runs in your browser before you explicitly submit a printing request; submission sends the selected model and manufacturing preferences to private studio storage. Studio references and revisions are also stored privately.

Supabase provides database, authentication and storage services. Vercel hosts the website. Razorpay processes hosted payments; Chroma3D records verified payment references and statuses rather than card credentials. Gmail provides account and transactional email. Access to studio administration requires an authorized account and MFA. Purchased STL originals are served only through authorized, expiring links.

We have not yet approved a fixed retention schedule or an automatic deletion programme. Contact the studio to request access, correction or deletion; requests require identity and statutory-record review. We do not promise that financial records, backups or already-downloaded files can be erased immediately. Third-party providers process information under their own terms. Final retention, grievance and consumer disclosures require owner/legal approval. This draft is not an approved public policy.'),
('terms',1,'Terms — owner review draft',
'Chroma3D is the trade name of proprietor Sriram Venkateshan. Physical products are made to order. The registered address is not offered as a public pickup location. Contact chromazen.zen@gmail.com or +91 93429 72807 for assistance.

Physical purchases depend on the edition, reviewed dimensions, finish, approved price and serviceable destination. Printed objects can have visible layer lines and material/finish variation; discuss functional, safety or dimensional requirements before approval. No industrial or safety certification is promised by this website.

STL purchases are digital files under the specific licence displayed before purchase. Buying a file does not transfer intellectual-property ownership. You must have permission to upload designs and references; uploading does not authorize unrelated redistribution or transfer ownership to the studio. Third-party rights require product-specific review.

Printing quotations require studio review and customer acceptance before payment. Standard printing is payable in full after quote confirmation. Studio work normally uses a 50% advance and a 50% balance before final delivery. Bulk terms and exceptions must be explicitly agreed. Quotes have an expiry and revision; changed scope, scale, material or shipping can require a new quote. Payment is confirmed by server-side provider verification, not a browser success message.

Cancellation, defects, inaccessible files and disputes are reviewed under the agreed milestones and applicable consumer protections. The Returns and Shipping policies apply once approved. Nothing in this draft excludes remedies required by law. GST classifications, invoicing treatment and final legal wording require owner/accountant/legal approval. This draft does not authorize live transactions.'),
('shipping',1,'Shipping — owner review draft',
'Chroma3D dispatches made-to-order work from Chennai, Tamil Nadu. Delivery is within India and only to expressly verified courier-serviceable PIN codes. Shipping is charged once per order using its approved zone rate; free and international shipping are disabled.

Production and courier transit are separate. Manufacturing estimates require review and do not guarantee a delivery date. A transit window is shown only when supported by the approved shipping rule. Oversized, fragile, unusually heavy and bulk jobs require a separately reviewed quotation.

Courier booking is manual initially. After actual dispatch, the studio records the courier, tracking reference and dispatch date. A tracking number alone does not mean the order is delivered. Contact the studio about transit delays, missing parcels or damage; preserve packaging and photographs so the issue can be assessed. Remedies are not limited to a courier claim where applicable law requires otherwise.

Shipping rates, serviceability evidence, package limits and final customer terms remain subject to owner approval. No public pickup facility is represented by the registered address.'),
('returns',1,'Cancellation, returns and refunds — owner review draft',
'Contact Chroma3D promptly if you need to cancel or report a problem. Before manufacturing or chargeable work begins, cancellation may be possible under the disclosed order or quotation terms. Custom-project cancellation must account for the agreed milestones, work actually completed and applicable consumer rights; undisclosed blanket deductions are not approved.

For damaged, defective, incorrect or misdescribed physical products, provide the order reference and a description or photographs. The studio will assess an appropriate remedy, which may include repair, replacement or refund as required by the circumstances and applicable law. No blanket no-refund restriction is intended.

Digital change-of-mind cancellation may be restricted after delivery only where lawful and clearly disclosed before purchase. Defective, incompatible-as-described or inaccessible digital files still require an appropriate remedy. Contact the studio before relying on a file for a particular purpose.

Refunds follow verified payment and fulfilment records. A completed full refund revokes future download links for the affected digital purchase; partial refunds retain access and are flagged for review. Previously downloaded copies cannot be remotely deleted. A link already issued can remain usable for its short expiry. Project cancellation and refunds follow the accepted milestones and applicable law. Processing and communication timings require final owner/legal approval.'),
('licence',1,'Personal-use STL licence — owner review draft',
'This default licence is intended only for products whose underlying rights have been individually verified. A product-specific licence can replace it. It does not confer rights that Chroma3D or its licensor does not own.

Personal-use permission allows the purchaser to download the supplied files and print physical copies for their own non-commercial use. Do not redistribute, resell, share, sublicense or publish the original digital files or modified digital derivatives. Commercial printing, resale of physical copies and other commercial uses require separate written permission from the applicable rights holder.

Intellectual-property ownership remains with the relevant creator or rights holder. Purchase does not transfer copyright or trademarks. Review the listed file formats, supplied parts, model scale and compatibility before purchase; an STL file is not a presliced machine programme or a promise of fit or safety.

Access is through authenticated or receipt-authorized, expiring links after verified payment. Full refunds revoke future access for the affected purchase; partial refunds preserve access pending review. Defective or inaccessible files are handled under the approved Returns policy and applicable law. This draft requires owner/legal approval and does not automatically license third-party models.');
grant execute on function public.commercial_public() to anon,authenticated;
do $$ declare t text; f record;begin
 foreach t in array array['request_quotes','payment_milestones','production_jobs','fulfilments','invoice_counters','financial_documents','contact_enquiries'] loop
  execute format('alter table private.%I enable row level security',t);execute format('revoke all on private.%I from public,anon,authenticated',t);
 end loop;
 for f in select p.oid::regprocedure as identity,n.nspname as s from pg_proc p join pg_namespace n on n.oid=p.pronamespace where
 (n.nspname='private' and p.proname in ('immutable_financial','freeze_order_financials','freeze_order_items','refresh_order_notice','sync_commercial_payment','final_delivery_ready','final_file_visible')) or
 (n.nspname='public' and p.proname in ('submit_work_before_commercial','submit_work','advance_work_before_commercial','advance_work','commercial_quote_issue','commercial_quote_accept','commercial_request_billing','commercial_service_order','commercial_payable','commercial_final_access','commercial_production','commercial_dispatch','commercial_request_read','commercial_operations','commercial_contact','commercial_invoice')) loop
  execute format('revoke all on function %s from public,anon,authenticated',f.identity);
  if f.s='public' then execute format('grant execute on function %s to service_role',f.identity);end if;
 end loop;
 grant execute on function private.final_file_visible(uuid) to authenticated;
end $$;
