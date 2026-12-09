-- Authorized development-only missing-event drill; reuse the registered synthetic file.
-- No real catalogue price or approval changes. Never manufacture/dispatch this fixture.
begin;
select pg_advisory_xact_lock(hashtextextended('phase6-missing-webhook-20261209',0));
do $$
declare customer_uuid uuid;actor uuid;variant_uuid uuid;order_uuid uuid;
 fixture_name text:='PHASE6 Missing-webhook recovery QA 20261209 - DO NOT FULFIL';
 before_gates jsonb:=public.commercial_readiness();
begin
 if (before_gates->>'live_disabled') is distinct from 'true' then raise exception 'Dedicated Test environment required';end if;
 select user_id into strict actor from private.admin_members;
 select id into strict customer_uuid from auth.users where lower(email)='chromazen.zen+customer2@gmail.com' and email_confirmed_at is not null;
 if exists(select 1 from private.admin_members where user_id=customer_uuid) then raise exception 'Customer identity must not be an administrator';end if;
 select v.id into strict variant_uuid from public.variants v join public.products p on p.id=v.product_id
 join public.digital_assets a on a.variant_id=v.id join private.acceptance_assets qa on qa.asset_id=a.id
 where p.slug='phase6-qa-synthetic-download' and p.status='draft' and v.sku='PHASE6-SYNTHETIC-STL'
 and qa.expires_at>now() and qa.sha256='d9f7eaee72968fca51befad30f26dad9ec7d8bd13479ffefff14d49f06f3ea7e' and qa.bytes=284;
 select id into order_uuid from public.orders where name=fixture_name and owner_id=customer_uuid;
 if order_uuid is null then
  order_uuid:=gen_random_uuid();
  insert into private.receipts(id,secret_hash,payload_hash) values(order_uuid,encode(extensions.digest(extensions.gen_random_bytes(32),'sha256'),'hex'),encode(extensions.digest(fixture_name,'sha256'),'hex'));
  insert into public.orders(id,owner_id,name,email,total_minor) values(order_uuid,customer_uuid,fixture_name,'chromazen.zen+customer2@gmail.com',1000);
  insert into public.order_items(order_id,variant_id,product_name,sku,format,quantity,unit_minor)
  values(order_uuid,variant_uuid,'PHASE6 missing-event synthetic file — no genuine store STL','PHASE6-SYNTHETIC-STL','stl',1,1000);
  update public.orders set commercial_snapshot='{"mode":"test","controlled_fixture":true,"normal_checkout_accepted":false,"purpose":"Missing/delayed webhook and reconciliation acceptance only; do not fulfil","tax_approved":false,"shipping_not_applicable":true,"tax_minor":0,"shipping_total_minor":0,"total_minor":1000}' where id=order_uuid;
  insert into private.notifications(entity_id,event) values(order_uuid,'order.submitted');
  insert into private.commercial_audit(actor_id,area,record_id,after_data,reason)
  values(actor,'acceptance_fixture',order_uuid::text,'{"mode":"test","synthetic_file":true,"amount_minor":1000}','Owner-authorized missing/delayed webhook acceptance; real commercial gates unchanged');
 end if;
 if public.commercial_readiness() is distinct from before_gates then raise exception 'Fixture changed a commercial gate';end if;
end $$;
select id,total_minor,status,payment_status from public.orders where name='PHASE6 Missing-webhook recovery QA 20261209 - DO NOT FULFIL';
commit;
