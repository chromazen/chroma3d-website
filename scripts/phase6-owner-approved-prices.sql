-- Owner instruction, 9 December 2026: apply these eight fixed prices, retain
-- Mahalakshmi, 18% working GST and every other existing release gate.
-- Dedicated Chroma3D development database only. No schema migration or live sale.
begin;
select pg_advisory_xact_lock(hashtextextended('chroma-owner-prices-20261209',0));
do $approval$
declare actor uuid; item record; old_variant public.variants; old_commercial private.variant_commercial;
 expected_count integer; baseline jsonb; after_state jsonb; maha jsonb; others jsonb;
 reference constant text:='owner-2026-12-09-approved-prices-and-proposals';
 reason constant text:='Owner approved the proposed fixed GST-inclusive prices and 18% working GST on 9 December 2026; all other approval gates and availability remain unchanged.';
begin
 select a.user_id into strict actor from private.admin_members a join auth.users u on u.id=a.user_id
 where lower(u.email)='chromazen.zen@gmail.com' and u.email_confirmed_at is not null;
 if (select count(*) from private.admin_members)<>1 or not exists(select 1 from private.business_profile where trade_name='Chroma3D' and state_code='33')
 or not exists(select 1 from private.commerce_settings where not live_enabled and email_test_mode)
 or exists(select 1 from private.business_profile where tax_approved or invoice_approved)
 or exists(select 1 from private.cost_parameters where approved)
 or (public.commercial_readiness()->>'shipping_ready')::boolean
 or (public.commercial_readiness()->>'policies_approved')::boolean then
  raise exception 'Expected isolated Chroma3D owner/Test/closed-gate baseline required';
 end if;
 if (select count(*) from private.tax_rules where code in ('P6-PROPOSED-PLA-20261208','P6-PROPOSED-STL-20261208') and rate_bps=1800 and price_inclusive and not approved)<>2 then
  raise exception 'Preserve the two unapproved 18%% GST working classifications';end if;
 select jsonb_agg(to_jsonb(v) order by v.id) into maha from public.variants v join public.products p on p.id=v.product_id where p.slug='mahalakshmi';
 if (select count(*) from public.variants v join public.products p on p.id=v.product_id where p.slug='mahalakshmi'
 and v.price_minor=case v.format when 'print' then 219900 when 'stl' then 59900 end)<>2 then raise exception 'Mahalakshmi approved price baseline changed';end if;
 select jsonb_agg(to_jsonb(v) order by v.id) into others from public.variants v join public.products p on p.id=v.product_id
 where p.slug not in ('bhuvaneshwari','ram-darbar','lakshmi-narasimha','venkateshwara');
 baseline:=jsonb_build_object('gates',public.commercial_readiness()-'publishing'-'owner_evidence',
 'business',(select to_jsonb(b) from private.business_profile b),'costs',(select to_jsonb(c) from private.cost_parameters c),
 'tax',(select jsonb_agg(to_jsonb(t) order by t.id) from private.tax_rules t),
 'zones',(select jsonb_agg(to_jsonb(z) order by z.id) from private.shipping_zones z),
 'pins',(select jsonb_agg(to_jsonb(p) order by p.pin) from private.shipping_pins p),
 'policies',(select jsonb_agg(to_jsonb(p) order by p.id) from private.policy_documents p));
 select count(*) into expected_count from public.variants v join public.products p on p.id=v.product_id
 where p.slug in ('bhuvaneshwari','ram-darbar','lakshmi-narasimha','venkateshwara') and p.status='published' and not p.sample;
 if expected_count<>8 then raise exception 'Exactly eight existing published non-sample editions are required';end if;
 for item in select v.id,p.slug,v.format,case p.slug
  when 'bhuvaneshwari' then case v.format when 'print' then 249900 else 69900 end
  when 'ram-darbar' then case v.format when 'print' then 499900 else 129900 end
  when 'lakshmi-narasimha' then case v.format when 'print' then 299900 else 89900 end
  when 'venkateshwara' then case v.format when 'print' then 279900 else 79900 end end wanted
  from public.variants v join public.products p on p.id=v.product_id
  where p.slug in ('bhuvaneshwari','ram-darbar','lakshmi-narasimha','venkateshwara') order by v.id
 loop
  select * into strict old_variant from public.variants where id=item.id for update;
  select * into strict old_commercial from private.variant_commercial where variant_id=item.id for update;
  if old_variant.price_minor not in (0,item.wanted) or old_commercial.release_review->>'proposed_price_minor' is distinct from item.wanted::text then
   raise exception 'Saved edition differs from the owner-approved proposal; review instead of overwriting';end if;
  if old_variant.price_minor=item.wanted and old_commercial.price_approval='owner_approved'
  and old_commercial.release_review->>'owner_approval_reference'=reference then continue;end if;
  update public.variants set price_minor=item.wanted where id=item.id and price_minor is distinct from item.wanted;
  update private.variant_commercial set price_approval='owner_approved',approval_note=reason,updated_at=now() where variant_id=item.id;
  perform public.commercial_configure('release_review',jsonb_build_object('variant_id',item.id,'price_status','owner_approved',
   'owner_proposal_approved',true,'owner_approval_reference',reference,'owner_approved_at',now(),'owner_gst_rate_bps',1800),actor,reason);
  if (select to_jsonb(v)-'price_minor' from public.variants v where id=item.id) is distinct from to_jsonb(old_variant)-'price_minor' then
   raise exception 'Only the selected edition price may change';end if;
  -- Existing revision triggers invalidate older height-price quotes on each edit.
  if (select pricing_revision from private.variant_commercial where variant_id=item.id)<>old_commercial.pricing_revision+2
  or (select to_jsonb(c)-array['price_approval','approval_note','release_review','updated_at','pricing_revision'] from private.variant_commercial c where variant_id=item.id)
    is distinct from to_jsonb(old_commercial)-array['price_approval','approval_note','release_review','updated_at','pricing_revision'] then
   raise exception 'Price approval cannot change manufacturing, tax, rights or shipping evidence';end if;
  insert into private.commercial_audit(actor_id,area,record_id,before_data,after_data,reason)
  values(actor,'owner_fixed_price',item.id::text,jsonb_build_object('price_minor',old_variant.price_minor,'available',old_variant.available,'price_approval',old_commercial.price_approval),
   jsonb_build_object('price_minor',item.wanted,'available',old_variant.available,'price_approval','owner_approved','owner_approval_reference',reference,'gst_rate_bps',1800),reason);
 end loop;
 if not exists(select 1 from private.commerce_settings where planning_defaults->>'owner_approval_reference'=reference) then
  perform public.commercial_configure('planning_defaults',jsonb_build_object('owner_proposal_approved',true,
   'owner_approval_reference',reference,'owner_approved_at',now(),'owner_gst_rate_bps',1800,
   'owner_approval_note','Owner accepts the recorded cost, shipping, policy and personal-use licence proposals. Independent tax classification, courier/PIN and model-rights evidence remains unverified; release gates stay closed.'),actor,reason);
 end if;
 if not exists(select 1 from private.commercial_audit where area='owner_proposal_approval' and record_id=reference) then
  insert into private.commercial_audit(actor_id,area,record_id,after_data,reason) values(actor,'owner_proposal_approval',reference,
   jsonb_build_object('owner_approved',true,'gst_rate_bps',1800,'release_gates_activated',false,'scope',
    jsonb_build_array('fixed_price_proposals','operating_cost_proposals','shipping_charge_proposals','policy_drafts','personal_use_licence_direction'),
    'professional_or_external_verification_claimed',false),reason);
 end if;
 if not exists(select 1 from private.operational_evidence where kind='backup') then
  perform public.commercial_evidence('backup','Engineering verification 9 December 2026: encrypted Chroma3D pre-release database and 41 Storage objects verified by authenticated decryption and SHA-256. Backup and passphrase remain in private owner-controlled storage outside Git. See PHASE6-PREFLIGHT.md.',actor);
 end if;
 if not exists(select 1 from private.operational_evidence where kind='restore') then
  perform public.commercial_evidence('restore','Engineering verification 9 December 2026: isolated PostgreSQL 17.12 restored 82 tables/542 rows and recovered 41 Storage objects. Forward migrations 32-35 passed; migration 36 passed separate clean replay. Disposable plaintext/server removed. Managed Supabase services were not cloned. Evidence: supabase/tests/phase6-restore-results.json.',actor);
 end if;
 if maha is distinct from (select jsonb_agg(to_jsonb(v) order by v.id) from public.variants v join public.products p on p.id=v.product_id where p.slug='mahalakshmi')
 or others is distinct from (select jsonb_agg(to_jsonb(v) order by v.id) from public.variants v join public.products p on p.id=v.product_id where p.slug not in ('bhuvaneshwari','ram-darbar','lakshmi-narasimha','venkateshwara')) then raise exception 'Unrelated edition changed';end if;
 after_state:=jsonb_build_object('gates',public.commercial_readiness()-'publishing'-'owner_evidence',
 'business',(select to_jsonb(b) from private.business_profile b),'costs',(select to_jsonb(c) from private.cost_parameters c),
 'tax',(select jsonb_agg(to_jsonb(t) order by t.id) from private.tax_rules t),
 'zones',(select jsonb_agg(to_jsonb(z) order by z.id) from private.shipping_zones z),
 'pins',(select jsonb_agg(to_jsonb(p) order by p.pin) from private.shipping_pins p),
 'policies',(select jsonb_agg(to_jsonb(p) order by p.id) from private.policy_documents p));
 if baseline is distinct from after_state then raise exception 'Owner price update changed another approval, tax rate or effective business configuration';end if;
end $approval$;
commit;
