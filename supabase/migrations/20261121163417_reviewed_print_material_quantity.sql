-- Local-only until an explicitly authorized Supabase release.
-- Retain the existing rate table, MFA RLS and service-role RPC boundary.
alter table public.pricing_settings
 add column approved boolean not null default false,
 add column approval_note text not null default '',
 add column revision bigint not null default 1 check(revision>0);
update public.pricing_settings set approved=true,approval_note='Owner-confirmed PLA cost: INR 1000 per kg' where material='PLA' and cost_minor_per_kg=100000;
alter table public.pricing_settings add constraint approved_material_rate check
 (not approved or (cost_minor_per_kg>0 and length(trim(approval_note))>=10));
create function private.material_rate_revision() returns trigger language plpgsql set search_path='' as $$
begin
 new.revision:=old.revision+1;
 return new;
end $$;
create trigger material_rate_version before update on public.pricing_settings for each row execute function private.material_rate_revision();

create or replace function private.cost_price(p_estimate jsonb) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare c private.cost_parameters; grams numeric;hours numeric;prep numeric;post numeric;plates integer; material numeric;machine numeric;maintenance numeric;consumables numeric;
 labour numeric;failure numeric;design numeric:=0;art numeric:=0;rights numeric:=0;custom numeric:=0;direct numeric;outcome jsonb;markup integer; units integer:=1; material_name text:='PLA'; rate integer; rate_revision bigint;
begin
 select * into strict c from private.cost_parameters where singleton;
 if p_estimate->>'category'='customer_print' then
  if p_estimate->>'estimate_basis' is distinct from 'whole_job' or
   private.pricing_number(p_estimate->>'quantity',1,100000) is null or
   (p_estimate->>'quantity')::numeric<>trunc((p_estimate->>'quantity')::numeric) then
   raise exception 'Review the whole-job estimate for the requested quantity';end if;
  units:=(p_estimate->>'quantity')::integer;
  material_name:=upper(trim(coalesce(p_estimate->>'material','')));
  select r.cost_minor_per_kg,r.revision into rate,rate_revision from public.pricing_settings r where r.material=material_name and r.approved;
  if not found then raise exception 'This material requires an approved rate before quotation';end if;
 else rate:=c.pla_minor_per_g*1000;end if;
 grams:=private.pricing_number(p_estimate->>'material_g',0.001,1000000);hours:=private.pricing_number(p_estimate->>'machine_hours',0.001,100000);
 plates:=coalesce((p_estimate->>'plate_count')::integer,1);markup:=coalesce((p_estimate->>'markup_bps')::integer,c.markup_bps);
 if not c.approved or c.waste_bps is null or c.machine_minor_per_hour is null or c.maintenance_minor_per_hour is null or c.consumables_minor_per_hour is null
 or c.labour_minor_per_hour is null or c.preparation_minutes is null or c.postprocess_minutes is null or c.finishing_minor is null or c.packaging_minor is null
 or c.overhead_minor is null or c.other_minor is null or c.failure_bps is null or c.payment_fee_policy='pending' or grams is null or hours is null or plates not between 1 and 100
 or length(trim(c.allocation_note))<10 or ((c.waste_bps>0 or c.failure_bps>0) and length(trim(c.allowance_note))<10) then
 raise exception 'Approved cost parameters and measured manufacturing estimates are required';end if;
 if c.waste_bps>0 and coalesce((p_estimate->>'mass_includes_waste')::boolean,true) then raise exception 'Sliced waste is already included; do not add it twice';end if;
 if c.waste_bps>0 and c.failure_bps>0 then raise exception 'Use one documented waste/failure allowance to avoid overlapping allocations';end if;
 prep:=coalesce(private.pricing_number(p_estimate->>'preparation_minutes',0,100000),c.preparation_minutes*plates);
 post:=coalesce(private.pricing_number(p_estimate->>'postprocess_minutes',0,100000),c.postprocess_minutes*units);
 if p_estimate->>'category'='sculpture' then
  design:=private.pricing_number(p_estimate->>'design_minor',0,100000000);art:=private.pricing_number(p_estimate->>'artistic_minor',0,100000000);
  rights:=private.pricing_number(p_estimate->>'rights_minor',0,100000000);custom:=private.pricing_number(p_estimate->>'customization_minor',0,100000000);
  if design is null or art is null or rights is null or custom is null then raise exception 'Approve the product-specific artistic and rights allocations';end if;
 else custom:=coalesce(private.pricing_number(p_estimate->>'repair_minor',0,100000000),0);end if;
 material:=ceil(grams*rate*(10000+c.waste_bps)/10000000);machine:=ceil(hours*c.machine_minor_per_hour);
 maintenance:=ceil(hours*c.maintenance_minor_per_hour);consumables:=ceil(hours*c.consumables_minor_per_hour);
 labour:=ceil((prep+post)*c.labour_minor_per_hour/60);
 failure:=ceil((material+machine+maintenance+consumables+labour+c.finishing_minor*units)*c.failure_bps/10000);
 direct:=material+machine+maintenance+consumables+labour+(c.finishing_minor+c.packaging_minor+c.overhead_minor+c.other_minor)*units+failure+design+art+rights+custom;
 outcome:=private.premium_retail(direct,markup,c.rounding_minor,case when c.payment_fee_policy='pretax_percentage' then c.payment_fee_bps else 0 end,
 case when c.payment_fee_policy='pretax_percentage' then c.payment_fee_fixed_minor else 0 end);
 return outcome||jsonb_build_object('cost_revision',c.revision,'provisional',not coalesce((p_estimate->>'estimate_verified')::boolean,false),
 'material',material_name,'material_rate_revision',rate_revision,'quantity',units,'estimate_basis','whole_job',
 'electricity','excluded_by_owner','depreciation_provisional',c.depreciation_provisional,
 'components',jsonb_build_object('material',material,'depreciation',machine,'maintenance',maintenance,'consumables',consumables,'preparation_postprocessing',labour,
 'finishing',c.finishing_minor*units,'packaging',c.packaging_minor*units,'failure',failure,'overhead',c.overhead_minor*units,'design',design,'artistic',art,'rights',rights,'customization_repair',custom,'other',c.other_minor*units));
end $$;

-- Bind a reviewed estimate to its request specification, input-file identities and production basis.
create function private.print_estimate_signature(p_id uuid,p_production jsonb) returns text language sql stable security definer set search_path='' as $$
 select encode(extensions.digest(jsonb_build_array(r.specification,
  (select coalesce(jsonb_agg(jsonb_build_array(f.id,f.path,f.filename,f.bytes) order by f.id),'[]')
   from public.request_files f where f.request_id=r.id and f.purpose='input'),p_production)::text,'sha256'),'hex')
 from public.requests r where r.id=p_id and r.kind='print'
$$;
-- Browser-provided prices and quantities are never the quotation authority.
create function private.print_request_cost(p_id uuid,p_production jsonb,p_repair text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare spec jsonb; units numeric; material_name text; previous private.request_quotes;
begin
 select specification into strict spec from public.requests where id=p_id and kind='print';
 units:=private.pricing_number(spec->>'quantity',1,100000);
 material_name:=upper(trim(coalesce(spec->>'material','')));
 if units is null or units<>trunc(units) or length(material_name) not between 1 and 80
 or private.pricing_number(p_production->>'quantity',1,100000) is distinct from units
 or upper(trim(coalesce(p_production->>'material','')))<>material_name
 or p_production->>'estimate_basis' is distinct from 'whole_job' then
 raise exception 'Confirm the requested material and full quantity against a whole-job slice';end if;
 select * into previous from private.request_quotes where request_id=p_id order by revision desc limit 1;
 if found and (previous.production->'plate_count' is distinct from p_production->'plate_count'
  or previous.production->'layout' is distinct from p_production->'layout'
  or previous.production->'orientation' is distinct from p_production->'orientation'
  or previous.production->'supports' is distinct from p_production->'supports'
  or previous.engineering_cost->>'estimate_signature' is distinct from private.print_estimate_signature(p_id,previous.production))
 and (length(trim(coalesce(p_production->>'evidence','')))=0
  or trim(coalesce(p_production->>'evidence',''))=trim(coalesce(previous.production->>'evidence',''))) then
  raise exception 'Manufacturing inputs or plate arrangement changed; provide updated slicer estimates and review evidence';end if;
 return private.cost_price(jsonb_build_object('category','customer_print','material',material_name,'quantity',units,'estimate_basis','whole_job',
 'material_g',p_production->>'material_g','machine_hours',p_production->>'hours','plate_count',p_production->>'plate_count',
 'mass_includes_waste',p_production->>'mass_includes_waste','estimate_verified',p_production->>'verified','repair_minor',p_repair));
end $$;
create or replace function public.commercial_cost_preview(p_data jsonb) returns jsonb language sql stable security definer set search_path='' as $$
 select case when p_data->>'category'='customer_print'
 then private.print_request_cost((p_data->>'request_id')::uuid,p_data->'production',p_data->>'repair_minor')
 else private.cost_price(p_data) end
$$;
create or replace function public.commercial_quote_issue(p_id uuid,p_data jsonb,p_actor uuid) returns uuid language plpgsql security definer set search_path='' as $$
declare r public.requests;cost jsonb;params private.cost_parameters;tax private.tax_rules;amount bigint;allocated numeric;markup numeric;q uuid;
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) then raise exception 'Owner required';end if;
 select * into strict r from public.requests where id=p_id for update;
 if r.kind='print' then
  cost:=private.print_request_cost(p_id,p_data->'production',p_data->>'repair_minor');
  p_data:=p_data||jsonb_build_object('production',(p_data->'production')||jsonb_build_object('material',cost->>'material','quantity',cost->'quantity','estimate_basis','whole_job'));
  cost:=cost||jsonb_build_object('estimate_signature',private.print_estimate_signature(p_id,p_data->'production'));
  amount:=(cost->>'target_pretax_minor')::bigint;
  if p_data->>'manual_pretax_minor' is not null then
   amount:=private.pricing_number(p_data->>'manual_pretax_minor',1,100000000);
   if length(trim(coalesce(p_data->>'override_reason','')))<10 then raise exception 'Document the customer-print price override';end if;
   select * into strict params from private.cost_parameters where singleton;
   allocated:=(cost->>'base_cost_minor')::numeric+case when params.payment_fee_policy='pretax_percentage' then params.payment_fee_fixed_minor+amount::numeric*params.payment_fee_bps/10000 else 0 end;
   markup:=(amount-allocated)/allocated*10000;
   if (markup<8000 or markup>10000) and not coalesce((p_data->>'outside_band_approved')::boolean,false) then raise exception 'Approve the price outside the 80-100%% markup band';end if;
   cost:=cost||jsonb_build_object('target_pretax_minor',amount,'effective_markup_bps',round(markup,2),'gross_margin_bps',round((amount-allocated)/amount*10000,2),'override_reason',p_data->>'override_reason');
  end if;
  select * into strict tax from private.tax_rules where id=(p_data->>'tax_rule_id')::uuid and category='printing' and approved;
  if tax.price_inclusive then amount:=amount+round(amount::numeric*tax.rate_bps/10000);end if;
  p_data:=p_data||jsonb_build_object('amount_minor',amount);
 end if;
 if r.kind='print' and not coalesce((p_data->>'manual_shipping_quote')::boolean,false) and exists(
  select 1 from private.shipping_pins sp join private.shipping_zones z on z.id=sp.zone_id
  where sp.pin=r.commercial_details#>>'{billing,pin}' and sp.state_code=r.commercial_details#>>'{billing,state_code}'
  and sp.approved and sp.serviceable and z.approved and coalesce(z.max_quantity,0)<(cost->>'quantity')::integer
 ) then raise exception 'Quantity exceeds approved shipping capacity; use a reviewed special shipping quotation';end if;
 q:=public.commercial_quote_issue_phase3(p_id,p_data,p_actor);
 if cost is not null then
  update private.request_quotes set engineering_cost=cost,snapshot=snapshot||jsonb_build_object('pricing_basis','Reviewed manufacturing estimate','cost_revision',cost->'cost_revision') where id=q;
 end if;
 return q;
end $$;
-- Preserve existing cost-revision, terms, expiry, shipping, tax and acceptance checks.
create or replace function public.commercial_quote_accept(p_id uuid,p_quote uuid,p_actor uuid,p_terms uuid) returns void language plpgsql security definer set search_path='' as $$
declare q private.request_quotes;rev bigint; rate public.pricing_settings; spec jsonb;
begin
 select c.revision into rev from private.cost_parameters c where singleton for share;
 select specification into spec from public.requests where id=p_id for update;
 select * into strict q from private.request_quotes where id=p_quote and request_id=p_id for update;
 if q.status='issued' and q.engineering_cost is not null then
  if q.production->>'material' is distinct from upper(trim(spec->>'material')) or
   private.pricing_number(q.production->>'quantity',1,100000) is distinct from private.pricing_number(spec->>'quantity',1,100000) then
   raise exception 'Requested material or quantity changed. Request a reviewed revision before acceptance';end if;
  if q.engineering_cost->>'estimate_signature' is distinct from private.print_estimate_signature(p_id,q.production) then
   raise exception 'Manufacturing inputs or plate arrangement changed. Request a reviewed quotation revision';end if;
  if (q.engineering_cost->>'cost_revision')::bigint is distinct from rev then
   raise exception 'Quotation cost approval changed. Request a reviewed revision before acceptance';end if;
  select * into rate from public.pricing_settings where material=q.engineering_cost->>'material' for share;
  if not found or not rate.approved or rate.revision is distinct from (q.engineering_cost->>'material_rate_revision')::bigint then
   raise exception 'Quotation material approval changed. Request a reviewed revision before acceptance';end if;
 end if;
 perform public.commercial_quote_accept_before_pricing(p_id,p_quote,p_actor,p_terms);
end $$;

alter function public.commercial_configure(text,jsonb,uuid,text) rename to commercial_configure_before_material_rates;
create function public.commercial_configure(p_area text,p_data jsonb,p_actor uuid,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
declare material_name text;rate numeric; old_row jsonb; result jsonb;
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) or length(trim(coalesce(p_reason,'')))<10 then
 raise exception 'Owner membership and a documented approval reason are required';end if;
 if p_area<>'material_rate' then return public.commercial_configure_before_material_rates(p_area,p_data,p_actor,p_reason);end if;
 material_name:=upper(trim(coalesce(p_data->>'material','')));
 rate:=private.pricing_number(p_data->>'cost_minor_per_kg',1,100000000);
 if length(material_name) not between 1 and 80 or rate is null or rate<>trunc(rate) then raise exception 'A material name and positive cost per kg are required';end if;
 select to_jsonb(r) into old_row from public.pricing_settings r where material=material_name for update;
 insert into public.pricing_settings(material,cost_minor_per_kg,approved,approval_note)
 values(material_name,rate::integer,coalesce((p_data->>'approved')::boolean,false),p_reason)
 on conflict(material) do update set cost_minor_per_kg=excluded.cost_minor_per_kg,approved=excluded.approved,approval_note=excluded.approval_note
 returning to_jsonb(pricing_settings) into result;
 insert into private.commercial_audit(actor_id,area,record_id,before_data,after_data,reason) values(p_actor,p_area,material_name,old_row,result,p_reason);
 return result;
end $$;
create or replace function public.pricing_admin_read() returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('material_rates',(select coalesce(jsonb_agg(to_jsonb(r) order by material),'[]') from public.pricing_settings r),'costs',(select to_jsonb(c) from private.cost_parameters c),
 'products',(select coalesce(jsonb_agg(coalesce(to_jsonb(c),'{}'::jsonb)||jsonb_build_object('variant_id',v.id,'name',p.name,'available',v.available,'price_minor',v.price_minor,
 'state',private.height_readiness(v.id),'sources',private.model_manifest(v.id))),'[]') from public.variants v join public.products p on p.id=v.product_id left join private.variant_commercial c on c.variant_id=v.id where v.format='print'),
 'profiles',(select coalesce(jsonb_agg(to_jsonb(p)||jsonb_build_object('anchors',(select coalesce(jsonb_agg(to_jsonb(a) order by height_mm),'[]') from private.slicer_calibrations a where a.profile_id=p.id))),'[]') from private.manufacturing_profiles p))
$$;

revoke all on function private.material_rate_revision(),private.print_estimate_signature(uuid,jsonb),private.print_request_cost(uuid,jsonb,text),
 public.commercial_configure_before_material_rates(text,jsonb,uuid,text),public.commercial_configure(text,jsonb,uuid,text) from public,anon,authenticated;
grant execute on function private.print_estimate_signature(uuid,jsonb),private.print_request_cost(uuid,jsonb,text),public.commercial_configure(text,jsonb,uuid,text),
 public.commercial_configure_before_material_rates(text,jsonb,uuid,text) to service_role;
