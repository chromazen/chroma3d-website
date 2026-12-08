-- MUTATING DEVELOPMENT FIXTURE: one owner-authorized sandbox exception order.
-- Not ordinary checkout acceptance. No commercial approval or paid entitlement.
-- The private runner verifies the Chroma3D development project before execution.
-- Re-running reuses this named fixture instead of creating duplicate orders/emails.
begin;
do $fixture$
declare
  customer uuid;
  edition public.variants;
  fixture_id uuid;
  before_gates jsonb := public.commercial_readiness();
  fixture_name text := 'PHASE6 QA failure/cancel acceptance 20261208 - DO NOT FULFIL';
begin
  if (before_gates->>'live_disabled') is distinct from 'true'
    or not exists(select 1 from public.orders where id='d4635fd0-e731-4b12-90e2-28c6a721a884' and commercial_snapshot->>'mode'='test' and commercial_snapshot->>'controlled_fixture'='true')
    then raise exception 'Expected approved Chroma3D testing baseline is absent'; end if;
  select u.id into strict customer from auth.users u
    where lower(u.email)='chromazen.zen+customer2@gmail.com' and u.email_confirmed_at is not null
      and not exists(select 1 from private.admin_members a where a.user_id=u.id);
  select v.* into strict edition from public.variants v join public.products p on p.id=v.product_id
    where p.slug='mahalakshmi' and p.status='published' and not p.sample and v.format='stl' and v.available;
  if edition.price_minor <> 59900 then raise exception 'Owner price changed; review this fixture before proceeding'; end if;
  perform pg_advisory_xact_lock(hashtextextended(fixture_name,0));
  select id into fixture_id from public.orders where owner_id=customer and name=fixture_name;
  if fixture_id is null then
    fixture_id := gen_random_uuid();
    insert into private.receipts(id,secret_hash,payload_hash)
      values(fixture_id,encode(extensions.digest(extensions.gen_random_bytes(32),'sha256'),'hex'),encode(extensions.digest(fixture_name,'sha256'),'hex'));
    insert into public.orders(id,owner_id,name,email,total_minor)
      values(fixture_id,customer,fixture_name,'chromazen.zen+customer2@gmail.com',edition.price_minor);
    insert into public.order_items(order_id,variant_id,product_name,sku,format,quantity,unit_minor)
      values(fixture_id,edition.id,'Sri Mahalakshmi Devi - PHASE6 FAILURE/CANCEL TEST - DO NOT FULFIL',edition.sku,edition.format,1,edition.price_minor);
    -- Seal the snapshot after its items, within this transaction. Immutability stays enforced.
    update public.orders set commercial_snapshot=jsonb_build_object('mode','test','controlled_fixture',true,'normal_checkout_accepted',false,
      'purpose','Payment failure and checkout dismissal acceptance only; do not fulfil',
      'tax_approved',false,'shipping_not_applicable',true,'shipping_total_minor',0,'tax_minor',0,'total_minor',edition.price_minor)
      where id=fixture_id;
    insert into private.notifications(entity_id,event) values(fixture_id,'order.submitted');
  end if;
  if public.commercial_readiness() is distinct from before_gates then raise exception 'Fixture changed a commercial approval gate'; end if;
end $fixture$;
select id,total_minor,status,payment_status from public.orders
where name='PHASE6 QA failure/cancel acceptance 20261208 - DO NOT FULFIL'
  and commercial_snapshot->>'mode'='test';
commit;
