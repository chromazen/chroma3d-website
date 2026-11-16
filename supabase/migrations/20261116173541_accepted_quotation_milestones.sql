-- The validity deadline is for acceptance, not subsequent agreed milestone payments.
create or replace function public.commercial_service_order(p_id uuid,p_milestone uuid,p_mode text) returns uuid language plpgsql security definer set search_path='' as $$
declare q private.request_quotes; r public.requests; m private.payment_milestones; created_order uuid; receipt private.receipts;
begin
 perform private.check_gateway_mode(p_mode);
 select * into strict r from public.requests where requests.id=p_id for update;
 select x.* into strict q from private.request_quotes x join private.payment_milestones pm on pm.quote_id=x.id where pm.id=p_milestone and x.request_id=p_id for update of x;
 select * into strict m from private.payment_milestones where payment_milestones.id=p_milestone for update;
 if q.status<>'accepted' then raise exception 'A current accepted quotation is required';end if;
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
create or replace function public.commercial_payable(p_order uuid,p_mode text) returns boolean language plpgsql stable security definer set search_path='' as $$
declare o public.orders; q private.request_quotes;
begin
 perform private.check_gateway_mode(p_mode);select * into strict o from public.orders where id=p_order;
 if o.commercial_snapshot is null then raise exception 'This legacy order needs a fresh commercially reviewed checkout';end if;
 if o.request_id is not null then
  select * into strict q from private.request_quotes where id=(o.commercial_snapshot->>'quote_id')::uuid;
  if q.status<>'accepted' or o.commercial_snapshot->>'mode' is distinct from p_mode then raise exception 'Quotation changed or payment mode mismatched';end if;
 end if;
 return true;
end $$;
create or replace function private.sync_commercial_payment() returns trigger language plpgsql security definer set search_path='' as $$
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
  if q.status<>'accepted' or o.commercial_snapshot->>'mode' is distinct from v_mode then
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
