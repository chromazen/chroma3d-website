-- Forward correction: preserve applied migration history.
alter function public.commercial_configure(text,jsonb,uuid,text) rename to commercial_configure_before_review_guard;
create function public.commercial_configure(p_area text,p_data jsonb,p_actor uuid,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
declare previous jsonb;
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) or length(trim(coalesce(p_reason,'')))<10 then raise exception 'Owner membership and an audit reason are required';end if;
 if p_area='release_review' then
  select release_review into previous from private.variant_commercial where variant_id=(p_data->>'variant_id')::uuid for update;
  if p_data ? 'target_height_mm' and p_data->'target_height_mm' is distinct from previous->'target_height_mm' then
   p_data:=p_data||'{"height_status":"proposed_revision"}';end if;
  if p_data ? 'proposed_price_minor' and p_data->'proposed_price_minor' is distinct from previous->'proposed_price_minor' then
   p_data:=p_data||'{"price_status":"proposed_revision"}';end if;
 end if;
 return public.commercial_configure_before_review_guard(p_area,p_data,p_actor,p_reason);
end $$;
revoke all on function public.commercial_configure(text,jsonb,uuid,text),public.commercial_configure_before_review_guard(text,jsonb,uuid,text) from public,anon,authenticated;
grant execute on function public.commercial_configure(text,jsonb,uuid,text) to service_role;
create or replace function public.commercial_cart(p_data jsonb) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare q private.height_quotes; idx integer:=-1; item jsonb; v record; c private.variant_commercial; zone private.shipping_zones; pin private.shipping_pins;
 b private.business_profile; state text; qty integer; physical boolean:=false; weight numeric:=0; longest numeric:=0; units integer:=0; parcel_dims jsonb;
 lines jsonb:='[]'; line jsonb; part jsonb; product_total bigint:=0; taxable_total bigint:=0; tax_total bigint:=0; grand bigint:=0;
 ship bigint:=0; shipping_tax bigint:=0; share bigint; allocated bigint:=0; item_net bigint; shipping_base bigint:=0; n integer; i integer:=0;
begin
 state:=private.billing_check(p_data->'billing'); select * into strict b from private.business_profile where singleton;
 if not exists(select 1 from private.policy_documents where slug='terms' and approved)
 or not exists(select 1 from private.policy_documents where slug='privacy-policy' and approved)
 or not exists(select 1 from private.policy_documents where slug='returns' and approved) then raise exception 'Customer policies are pending owner approval';end if;
 if jsonb_typeof(p_data->'items') is distinct from 'array' or jsonb_array_length(p_data->'items') not between 1 and 60 then raise exception 'Invalid bag';end if;
 for item in select * from jsonb_array_elements(p_data->'items') loop
  idx:=idx+1;q:=null;
  qty:=(item->>'quantity')::integer;
  if qty is null or qty not between 1 and 100000 then raise exception 'Invalid quantity';end if;
  select a.*,p.name into v from public.variants a join public.products p on p.id=a.product_id
   where a.id=(item->>'variant_id')::uuid and a.available and a.price_minor>0 and p.status='published' and not p.sample;
  if not found then raise exception 'A selected edition is unavailable or unpriced';end if;
  select * into c from private.variant_commercial where variant_id=v.id;
  if v.format='print' and item->>'pricing_quote_id' is not null then
   q:=private.valid_height_quote((item->>'pricing_quote_id')::uuid,v.id,(item->>'height_mm')::numeric);v.price_minor:=q.unit_minor;
  elsif v.format='print' and c.height_pricing_enabled then raise exception 'Choose a current height price before checkout';end if;
  if c.variant_id is null or (c.price_approval='pending' and q.id is null) then raise exception 'Product price awaits commercial approval';end if;
  if v.format='stl' then
   if item ? 'pricing_quote_id' or item ? 'height_mm' then raise exception 'Height pricing does not apply to digital files';end if;
   if qty<>1 or not c.rights_verified or not exists(select 1 from private.policy_documents where id=c.licence_id and slug='licence' and approved)
   or not exists(select 1 from public.digital_assets where variant_id=v.id) then raise exception 'Digital rights, licence or private source files await approval';end if;
  else
   physical:=true;units:=units+qty;
   if c.release_review<>'{}' and not c.rights_verified then raise exception 'Physical model rights await evidence and owner approval';end if;
   parcel_dims:=jsonb_build_object('length_cm',c.release_review->'packed_length_cm','width_cm',c.release_review->'packed_width_cm','height_cm',c.release_review->'packed_height_cm');
   -- A height quote has weight/longest-side estimates, not a reviewed 3D parcel.
   -- Never reuse a base-size box for a dynamically scaled model.
   if q.id is not null then parcel_dims:='{}';end if;
   if c.manual_shipping or (q.id is null and (c.package_weight_g is null or c.package_longest_mm is null)) then raise exception 'This physical edition requires a reviewed shipping quotation';end if;
   if q.id is null and item ? 'height_mm' and ((item->>'height_mm')::numeric is distinct from coalesce((v.attributes->>'height_mm')::numeric,c.reference_height_mm)) then raise exception 'A changed height requires a slicer-reviewed quotation';end if;
   weight:=weight+coalesce((q.estimate->>'package_weight_g')::numeric,c.package_weight_g)*qty;longest:=greatest(longest,coalesce((q.estimate->>'package_longest_mm')::numeric,c.package_longest_mm));
  end if;
  line:=private.tax_line(v.price_minor::bigint*qty,c.tax_rule_id,state,v.name,qty)||jsonb_build_object('variant_id',v.id,'format',v.format,'unit_minor',v.price_minor,
    'input_index',idx,'height_mm',item->'height_mm','pricing_quote_id',q.id,'profile_revision',q.public_data->'profile_revision',
    'licence_id',case when v.format='stl' then c.licence_id else null end);
  if not exists(select 1 from private.tax_rules where id=c.tax_rule_id and category=case when v.format='stl' then 'digital' else 'physical' end) then
   raise exception 'Tax classification category mismatch';end if;
  lines:=lines||jsonb_build_array(line);product_total:=product_total+(line->>'total_minor')::bigint;
  taxable_total:=taxable_total+(line->>'taxable_minor')::bigint;tax_total:=tax_total+(line->>'tax_minor')::bigint;
  if v.format='print' then shipping_base:=shipping_base+(line->>'taxable_minor')::bigint;end if;
 end loop;
 if physical then
  if not exists(select 1 from private.policy_documents where slug='shipping' and approved) then raise exception 'Shipping policy awaits approval';end if;
  select sp.* into pin from private.shipping_pins sp where sp.pin=p_data#>>'{shipping,pin}' and sp.approved and sp.serviceable;
  if not found or pin.state_code<>state then raise exception 'PIN is unsupported or billing/delivery states require manual review';end if;
  select * into zone from private.shipping_zones where id=pin.zone_id and approved and rate_minor>0 and price_inclusive is not null;
  if not found then raise exception 'No approved flat shipping rate for this PIN';end if;
  if zone.max_weight_g is null or zone.max_longest_mm is null or zone.max_quantity is null
  or weight>zone.max_weight_g or longest>zone.max_longest_mm or units>zone.max_quantity then raise exception 'Package requires a manual bulk or special-service quotation';end if;
  ship:=case when zone.parcel_bands is null then zone.rate_minor else (private.parcel_charge(zone.id,weight,parcel_dims,units,false)->>'rate_minor')::bigint end;
  if b.shipping_tax_treatment='separate' then
   if not exists(select 1 from private.tax_rules where id=b.shipping_tax_rule and category='shipping' and price_inclusive=zone.price_inclusive) then
    raise exception 'Shipping tax treatment awaits approval';end if;
   part:=private.tax_line(ship,b.shipping_tax_rule,state,'Shipping',1)||jsonb_build_object('format','shipping');
   lines:=lines||jsonb_build_array(part);shipping_tax:=(part->>'tax_minor')::bigint;grand:=(part->>'total_minor')::bigint;
  elsif b.shipping_tax_treatment='allocate' then
   select count(*) into n from jsonb_array_elements(lines) where value->>'format'='print';
   for item in select value from jsonb_array_elements(lines) where value->>'format'='print' loop
    i:=i+1;item_net:=(item->>'taxable_minor')::bigint;
    share:=case when i=n then ship-allocated else floor(ship::numeric*item_net/nullif(shipping_base,0))::bigint end;allocated:=allocated+share;
    if not exists(select 1 from private.tax_rules where id=(item->>'tax_rule_id')::uuid and price_inclusive=zone.price_inclusive) then
      raise exception 'Allocated shipping price/tax treatment requires accountant review';end if;
    part:=private.tax_line(share,(item->>'tax_rule_id')::uuid,state,'Shipping allocation',1)||jsonb_build_object('format','shipping');
    lines:=lines||jsonb_build_array(part);shipping_tax:=shipping_tax+(part->>'tax_minor')::bigint;grand:=grand+(part->>'total_minor')::bigint;
   end loop;
  else raise exception 'Shipping/bundled-supply tax treatment awaits approval';end if;
 end if;
 return jsonb_build_object('version',1,'currency','INR','lines',lines,'product_total_minor',product_total,'shipping_rate_minor',ship,
 'shipping_total_minor',grand,'shipping_tax_minor',shipping_tax,'tax_minor',tax_total+shipping_tax,'total_minor',product_total+grand,
 'place_of_supply',state,'shipping_zone',zone.name,'transit_min_days',zone.transit_min_days,'transit_max_days',zone.transit_max_days,
 'billing',p_data->'billing','shipping',p_data->'shipping','terms_id',(select id from private.policy_documents where slug='terms' and approved order by version desc limit 1));
end $$;
