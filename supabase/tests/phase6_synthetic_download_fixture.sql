-- Owner-authorized persistent DEVELOPMENT fixture. Never genuine inventory.
-- Upload/verify only the known 284-byte tetrahedron before setting qa_asset_path.
-- No commercial approval, actual catalogue price, live payment or customer role changes.
begin;
select pg_advisory_xact_lock(hashtextextended('phase6-synthetic-download-20261209',0));
create temp table phase6_asset_path(path text) on commit drop;
insert into phase6_asset_path values(:'qa_asset_path');
do $fixture$
declare owner_uuid uuid;customer_uuid uuid;category_uuid uuid;product_uuid uuid;variant_uuid uuid;asset_uuid uuid;order_uuid uuid;
 source_path text; before_gates jsonb:=public.commercial_readiness()-'publishing';
 fixture_name text:='PHASE6 Synthetic download/refund QA 20261209 - DO NOT FULFIL';
begin
 if (before_gates->>'live_disabled') is distinct from 'true' or (select markup_bps from private.cost_parameters)<>10000 then raise exception 'Confirmed Test/premium-pricing baseline required';end if;
 if not exists(select 1 from public.variants v join public.products p on p.id=v.product_id where p.slug='mahalakshmi' and v.format='print' and v.price_minor=219900)
 or not exists(select 1 from public.variants v join public.products p on p.id=v.product_id where p.slug='mahalakshmi' and v.format='stl' and v.price_minor=59900) then raise exception 'Mahalakshmi price baseline changed';end if;
 select user_id into strict owner_uuid from private.admin_members;
 select id into strict customer_uuid from auth.users where lower(email)='chromazen.zen+customer2@gmail.com' and email_confirmed_at is not null;
 if exists(select 1 from private.admin_members where user_id=customer_uuid) then raise exception 'Test shopper must not be an administrator';end if;
 select path into strict source_path from phase6_asset_path;
 if source_path !~ '^phase6-acceptance/[a-f0-9-]{36}/synthetic.stl$' then raise exception 'Unexpected synthetic asset path';end if;
 select id into category_uuid from public.categories where name='PHASE6 private acceptance fixtures';
 if category_uuid is null then insert into public.categories(name) values('PHASE6 private acceptance fixtures') returning id into category_uuid;end if;
 select id into product_uuid from public.products where slug='phase6-qa-synthetic-download';
 if product_uuid is null then
  insert into public.products(slug,name,description,category_id) values('phase6-qa-synthetic-download','PHASE6 synthetic tetrahedron — NOT FOR SALE','Private Test Mode download/refund fixture. Not manufactured inventory.',category_uuid) returning id into product_uuid;
 elsif not exists(select 1 from public.products where id=product_uuid and status='draft') then raise exception 'Private fixture product must remain draft';end if;
 select id into variant_uuid from public.variants where product_id=product_uuid and sku='PHASE6-SYNTHETIC-STL';
 if variant_uuid is null then insert into public.variants(product_id,format,sku,price_minor,available) values(product_uuid,'stl','PHASE6-SYNTHETIC-STL',10000,false) returning id into variant_uuid;end if;
 select id into asset_uuid from public.digital_assets where variant_id=variant_uuid;
 if asset_uuid is null then insert into public.digital_assets(variant_id,path,filename,version,bytes,sha256)
  values(variant_uuid,source_path,'PHASE6-SYNTHETIC-TEST-ONLY.stl',1,284,'d9f7eaee72968fca51befad30f26dad9ec7d8bd13479ffefff14d49f06f3ea7e') returning id into asset_uuid;
 elsif not exists(select 1 from public.digital_assets where id=asset_uuid and path=source_path and bytes=284 and sha256='d9f7eaee72968fca51befad30f26dad9ec7d8bd13479ffefff14d49f06f3ea7e') then raise exception 'Do not overwrite an existing source identity';end if;
 insert into private.acceptance_assets(asset_id,path,sha256,bytes,registered_by)
 values(asset_uuid,source_path,'d9f7eaee72968fca51befad30f26dad9ec7d8bd13479ffefff14d49f06f3ea7e',284,owner_uuid) on conflict(asset_id) do nothing;
 if not exists(select 1 from private.acceptance_assets where asset_id=asset_uuid and expires_at>now()) then raise exception 'Expired QA asset needs an explicit owner review';end if;
 select id into order_uuid from public.orders where name=fixture_name and owner_id=customer_uuid;
 if order_uuid is null then
  order_uuid:=gen_random_uuid();
  insert into private.receipts(id,secret_hash,payload_hash) values(order_uuid,encode(extensions.digest(extensions.gen_random_bytes(32),'sha256'),'hex'),encode(extensions.digest(fixture_name,'sha256'),'hex'));
  insert into public.orders(id,owner_id,name,email,total_minor) values(order_uuid,customer_uuid,fixture_name,'chromazen.zen+customer2@gmail.com',10000);
  insert into public.order_items(order_id,variant_id,product_name,sku,format,quantity,unit_minor)
  values(order_uuid,variant_uuid,'PHASE6 synthetic test file — no genuine store STL','PHASE6-SYNTHETIC-STL','stl',1,10000);
  update public.orders set commercial_snapshot='{"mode":"test","controlled_fixture":true,"normal_checkout_accepted":false,"purpose":"Synthetic file payment/download/refund acceptance only; do not fulfil","tax_approved":false,"shipping_not_applicable":true,"tax_minor":0,"shipping_total_minor":0,"total_minor":10000}' where id=order_uuid;
  insert into private.notifications(entity_id,event) values(order_uuid,'order.submitted');
  insert into private.commercial_audit(actor_id,area,record_id,after_data,reason) values(owner_uuid,'acceptance_fixture',order_uuid::text,'{"mode":"test","synthetic_file":true,"amount_minor":10000}','Owner-authorized temporary synthetic download/refund acceptance; no production checkout approval');
 end if;
 if public.commercial_readiness()-'publishing' is distinct from before_gates then raise exception 'Fixture changed a commercial approval gate';end if;
end $fixture$;
select id,total_minor,status,payment_status from public.orders where name='PHASE6 Synthetic download/refund QA 20261209 - DO NOT FULFIL';
commit;
