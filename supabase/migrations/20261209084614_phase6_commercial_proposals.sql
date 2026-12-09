-- Proposed operating inputs are private planning data, never production approvals.
alter table private.commerce_settings add column planning_defaults jsonb not null default '{}'
 check(jsonb_typeof(planning_defaults)='object');
alter table private.variant_commercial add column release_review jsonb not null default '{}'
 check(jsonb_typeof(release_review)='object');
alter table private.shipping_zones add column parcel_bands jsonb,
 add column parcel_limits jsonb not null default '{}';

-- Isolated from accepted Phase 4 premium pricing. No catalogue/quotation mutation.
create function private.planning_cost(p jsonb) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare c jsonb; g numeric; h numeric; active numeric; finish numeric; packs integer; packaging numeric;
 material numeric; machine numeric; labour numeric; finishing numeric; contingency numeric; allocated numeric;
 fee numeric:=0; net_fee numeric; denominator numeric; target bigint; result jsonb; rate numeric; margin numeric; reference_net numeric; reference_margin numeric;
begin
 select planning_defaults into c from private.commerce_settings where singleton;
 g:=private.pricing_number(p->>'material_g',0.001,1000000);
 h:=private.pricing_number(p->>'machine_hours',0.001,100000);
 active:=private.pricing_number(p->>'active_minutes',0,100000);
 finish:=private.pricing_number(p->>'finishing_minutes',0,100000);
 packs:=private.pricing_number(p->>'packages',1,1000);
 if g is null or h is null or active is null or finish is null or packs is null
 or (p->>'packages')::numeric<>packs or not coalesce(c ? 'target_margin_bps',false)
 or not (c->'packaging_minor' ? coalesce(p->>'packaging','')) then raise exception 'Whole-job slice, active labour, finishing and packaging selection are required';end if;
 packaging:=(c#>>array['packaging_minor',p->>'packaging'])::numeric*packs;
 rate:=(c->>'machine_depreciation_minor_per_hour')::numeric+(c->>'machine_maintenance_minor_per_hour')::numeric;
 material:=ceil(g*(c->>'pla_minor_per_g')::numeric); machine:=ceil(h*rate);
 labour:=ceil(active*(c->>'labour_minor_per_hour')::numeric/60);
 finishing:=ceil(finish*(c->>'finishing_minor_per_hour')::numeric/60);
 if p->>'sliced_contingency_included' is null then raise exception 'Declare whether the slice already includes the waste/reprint contingency';end if;
 -- Support/purge already present in total sliced grams is not added a second time.
 contingency:=case when (p->>'sliced_contingency_included')::boolean then 0
 else ceil((material+machine)*(c->>'contingency_bps')::numeric/10000) end;
 allocated:=material+machine+labour+finishing+packaging+(c->>'overhead_minor_per_order')::numeric+contingency;
 margin:=(c->>'target_margin_bps')::numeric/10000;
 if coalesce((p->>'include_gateway_fee')::boolean,false) then
  -- Razorpay fee is assumed on the GST-inclusive receipt. Recoverable fee GST is
  -- excluded from cost only when explicitly selected, never assumed as an ITC.
  if p->>'output_gst_bps' is null or p->>'fee_gst_recoverable' is null then raise exception 'State the provisional output GST and fee input-credit treatment';end if;
  fee:=(c->>'gateway_fee_bps')::numeric/10000;
  fee:=fee*(1+private.pricing_number(p->>'output_gst_bps',0,10000)/10000);
  if not (p->>'fee_gst_recoverable')::boolean then
   fee:=fee*(1+(c->>'gateway_fee_gst_bps')::numeric/10000);
  end if;
 end if;
 denominator:=1-margin-fee;
 if denominator is null or denominator<=0 or denominator>1 then raise exception 'Invalid margin/fee allocation';end if;
 target:=ceil(allocated/denominator);net_fee:=ceil(target*fee);
 -- Ceiling the processing cost must not leave the integer-paisa margin below target.
 while target-allocated-net_fee<target*margin loop
  target:=ceil((allocated+net_fee)/(1-margin));net_fee:=ceil(target*fee);
 end loop;
 result:=jsonb_build_object('provisional',true,'payable',false,'basis','whole_job',
 'base_cost_minor',allocated,'allocated_cost_minor',allocated+net_fee,'gateway_fee_minor',net_fee,
 'target_margin_bps',round(margin*10000),'target_pretax_minor',target,
 'components',jsonb_build_object('material',material,'machine',machine,'labour',labour,'finishing',finishing,
 'packaging',packaging,'overhead',(c->>'overhead_minor_per_order')::numeric,'contingency',contingency),
 'note','Planning comparison only. Existing premium prices, quote approval and production gates are unchanged.');
 if p->>'reference_price_minor' is not null then
  reference_net:=private.pricing_number(p->>'reference_price_minor',1,1000000000);
  rate:=private.pricing_number(p->>'output_gst_bps',0,10000);
  if rate is null then raise exception 'An explicit working GST rate is required for a price comparison';end if;
  reference_net:=round(reference_net*10000/(10000+rate));
  if reference_net is null or reference_net<=0 then raise exception 'Invalid price comparison';end if;
  reference_margin:=(reference_net-allocated-ceil(reference_net*fee))/reference_net*10000;
  result:=result||jsonb_build_object('reference_revenue_ex_gst_minor',reference_net,
   'reference_margin_bps',round(reference_margin,2),'price_review_required',reference_margin<margin*10000);
 end if;
 return result;
end $$;
create function public.commercial_planning_preview(p_data jsonb) returns jsonb language sql stable security definer set search_path='' as $$
 select private.planning_cost(p_data)
$$;

-- Bands operate on one verified parcel. Multi-item packing requires a separately
-- reviewed order quotation; summing item dimensions would invent a box layout.
create function private.parcel_charge(p_zone uuid,p_weight numeric,p_dims jsonb,p_units integer,p_planning boolean default false)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare z private.shipping_zones; l numeric;w numeric;h numeric;chargeable numeric;divisor numeric;step_g numeric;band jsonb;amount bigint;
begin
 select * into strict z from private.shipping_zones where id=p_zone;
 if not p_planning and not z.approved then raise exception 'Shipping rates require courier and owner approval';end if;
 if z.parcel_bands is null then return jsonb_build_object('rate_minor',z.rate_minor,'chargeable_weight_g',p_weight);end if;
 l:=private.pricing_number(p_dims->>'length_cm',0.01,1000);w:=private.pricing_number(p_dims->>'width_cm',0.01,1000);h:=private.pricing_number(p_dims->>'height_cm',0.01,1000);
 divisor:=private.pricing_number(z.parcel_limits->>'volumetric_divisor',1,100000);
 step_g:=coalesce((z.parcel_limits->>'rounding_step_g')::numeric,case when p_planning then 1 end);
 if p_units is distinct from 1 or p_weight is null or p_weight<=0 or l is null or w is null or h is null or divisor is null
 or private.pricing_number(z.parcel_limits->>'length_cm',0.01,1000) is null
 or private.pricing_number(z.parcel_limits->>'width_cm',0.01,1000) is null
 or private.pricing_number(z.parcel_limits->>'height_cm',0.01,1000) is null then raise exception 'Verified single-parcel packing or a manual order quotation is required';end if;
 if step_g is null or step_g not in (1,500,1000) or (not p_planning and not coalesce((z.parcel_limits->>'courier_verified')::boolean,false)) then raise exception 'Courier divisor, rounding and parcel limits await verification';end if;
 if l>(z.parcel_limits->>'length_cm')::numeric or w>(z.parcel_limits->>'width_cm')::numeric or h>(z.parcel_limits->>'height_cm')::numeric then raise exception 'Package dimensions require a manual quotation';end if;
 chargeable:=ceil(greatest(p_weight,l*w*h/divisor*1000)/step_g)*step_g;
 select value into band from jsonb_array_elements(z.parcel_bands) where (value->>'up_to_g')::numeric>=chargeable order by (value->>'up_to_g')::numeric limit 1;
 if band is null then raise exception 'Package exceeds automatic weight bands; request a manual quotation';end if;
 amount:=(band->>'rate_minor')::bigint;
 if amount is null or amount<=0 then raise exception 'No valid shipping charge';end if;
 return jsonb_build_object('rate_minor',amount,'chargeable_weight_g',chargeable,'actual_weight_g',p_weight,
 'volumetric_weight_g',ceil(l*w*h/divisor*1000),'provisional',p_planning);
end $$;

alter function public.commercial_admin_read() rename to commercial_admin_read_before_proposals;
create function public.commercial_admin_read() returns jsonb language sql stable security definer set search_path='' as $$
 select public.commercial_admin_read_before_proposals()||jsonb_build_object('planning_defaults',
 (select planning_defaults from private.commerce_settings where singleton))
$$;
alter function public.commercial_configure(text,jsonb,uuid,text) rename to commercial_configure_before_proposals;
create function public.commercial_configure(p_area text,p_data jsonb,p_actor uuid,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
declare old_row jsonb; result jsonb; i uuid; k text; n numeric; bands jsonb; last_weight numeric:=0;b jsonb;
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) or length(trim(coalesce(p_reason,'')))<10 then raise exception 'Owner membership and an audit reason are required';end if;
 if p_area='planning_defaults' then
  select planning_defaults into old_row from private.commerce_settings where singleton for update;
  result:=old_row||p_data;
  for k in select unnest(array['pla_minor_per_g','machine_depreciation_minor_per_hour','machine_maintenance_minor_per_hour',
  'labour_minor_per_hour','finishing_minor_per_hour','overhead_minor_per_order','contingency_bps','target_margin_bps','gateway_fee_bps','gateway_fee_gst_bps']) loop
   n:=private.pricing_number(result->>k,0,10000000);if n is null or n<>trunc(n) then raise exception 'Complete nonnegative planning rates are required';end if;
  end loop;
  if (result->>'pla_minor_per_g')::integer<>100 or (result->>'target_margin_bps')::integer<>4000
   or (result->>'contingency_bps')::integer>10000 or (result->>'gateway_fee_bps')::integer>1000
   or (result->>'gateway_fee_gst_bps')::integer>10000 then raise exception 'Preserve the confirmed PLA rate and margin; validate contingency/fee rates';end if;
  for k in select unnest(array['standard','large','set']) loop
   n:=private.pricing_number(result#>>array['packaging_minor',k],0,10000000);if n is null or n<>trunc(n) then raise exception 'Complete packaging rates are required';end if;
  end loop;
  result:=result||'{"status":"proposed","production_approved":false}';
  update private.commerce_settings set planning_defaults=result where singleton;
 elsif p_area='release_review' then
  i:=(p_data->>'variant_id')::uuid;
  select release_review into old_row from private.variant_commercial where variant_id=i for update;
  if not found then raise exception 'Select an existing commercial edition';end if;
  result:=old_row||(p_data-'variant_id'-'reason');
  -- This screen records proposals/evidence. Existing approval actions remain separate.
  result:=result||'{"commercial_approved":false,"physical_rights_approved":false,"digital_rights_approved":false}';
  for k in select unnest(array['proposed_price_minor','target_height_mm','product_weight_g','packaging_weight_g','packed_length_cm','packed_width_cm','packed_height_cm']) loop
   if result->>k is not null then
    if nullif(result->>k,'') is null then result:=jsonb_set(result,array[k],'null');
    else n:=private.pricing_number(result->>k,0.001,100000000);if n is null then raise exception 'Invalid numeric review value';end if;end if;
   end if;
  end loop;
  update private.variant_commercial set release_review=result,updated_at=now() where variant_id=i;
 elsif p_area='parcel_bands' then
  i:=(p_data->>'id')::uuid;select to_jsonb(z) into strict old_row from private.shipping_zones z where id=i for update;
  if (old_row->>'approved')::boolean then raise exception 'Do not replace an approved rate with a proposal';end if;
  bands:=p_data->'parcel_bands';
  if private.pricing_number(p_data#>>'{parcel_limits,length_cm}',0.01,40) is null
   or private.pricing_number(p_data#>>'{parcel_limits,width_cm}',0.01,30) is null
   or private.pricing_number(p_data#>>'{parcel_limits,height_cm}',0.01,30) is null
   or private.pricing_number(p_data#>>'{parcel_limits,volumetric_divisor}',1,100000) is null then raise exception 'Complete bounded parcel dimensions and divisor are required';end if;
  if jsonb_typeof(bands) is distinct from 'array' or jsonb_array_length(bands) not between 1 and 10 then raise exception 'Provide ordered positive parcel bands';end if;
  for b in select value from jsonb_array_elements(bands) loop
   n:=private.pricing_number(b->>'up_to_g',1,3000);
   if n is null or n<=last_weight or private.pricing_number(b->>'rate_minor',1,10000000) is null or (b->>'rate_minor')::numeric<>trunc((b->>'rate_minor')::numeric) then raise exception 'Invalid parcel band';end if;
   last_weight:=n;
  end loop;
  update private.shipping_zones set parcel_bands=bands,parcel_limits=(p_data->'parcel_limits')||'{"courier_verified":false}',
   rate_minor=(bands->0->>'rate_minor')::integer,price_inclusive=true,approved=false where id=i returning to_jsonb(shipping_zones) into result;
 elsif p_area='zone' and exists(select 1 from private.shipping_zones where id=nullif(p_data->>'id','')::uuid and parcel_bands is not null) then
  i:=(p_data->>'id')::uuid;
  select to_jsonb(z) into old_row from private.shipping_zones z where id=i for update;
  if coalesce((p_data->>'approved')::boolean,false) and
   (not coalesce((p_data->>'courier_verified')::boolean,false) or length(trim(coalesce(p_data->>'courier_rounding','')))<5
    or coalesce((p_data->>'courier_rounding_step_g')::numeric,0) not in (1,500,1000)) then
   raise exception 'Verify courier divisor, rounding and package limits before approval';end if;
  result:=public.commercial_configure_before_proposals(p_area,p_data,p_actor,p_reason);
  update private.shipping_zones set parcel_limits=parcel_limits||jsonb_build_object(
   'courier_verified',coalesce((p_data->>'courier_verified')::boolean,false),
   'rounding',coalesce(p_data->>'courier_rounding','pending verification'),
   'rounding_step_g',nullif(p_data->>'courier_rounding_step_g','')::numeric) where id=i returning to_jsonb(shipping_zones) into result;
 else return public.commercial_configure_before_proposals(p_area,p_data,p_actor,p_reason);
 end if;
 insert into private.commercial_audit(actor_id,area,record_id,before_data,after_data,reason)
 values(p_actor,p_area,i::text,old_row,result,p_reason);
 return result;
end $$;

revoke all on function private.planning_cost(jsonb),private.parcel_charge(uuid,numeric,jsonb,integer,boolean),
 public.commercial_planning_preview(jsonb),public.commercial_admin_read(),public.commercial_admin_read_before_proposals(),
 public.commercial_configure(text,jsonb,uuid,text),public.commercial_configure_before_proposals(text,jsonb,uuid,text) from public,anon,authenticated;
grant execute on function public.commercial_planning_preview(jsonb),public.commercial_admin_read(),public.commercial_configure(text,jsonb,uuid,text) to service_role;

-- Preserve the current cart authority, tax allocation and height-quote checks.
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
