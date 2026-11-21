-- Phase 4 extends the existing costing row and edition configuration. No catalogue prices are changed.
alter table private.cost_parameters
 add column revision bigint not null default 1,
 add column equipment_basis_minor bigint not null default 15471999 check(equipment_basis_minor>0),
 add column productive_life_hours numeric not null default 6000 check(productive_life_hours>0),
 add column depreciation_provisional boolean not null default true,
 add column electricity_policy text not null default 'excluded_by_owner' check(electricity_policy='excluded_by_owner'),
 add column markup_bps integer not null default 10000 check(markup_bps between 8000 and 10000),
 add column maintenance_minor_per_hour integer check(maintenance_minor_per_hour>=0),
 add column consumables_minor_per_hour integer check(consumables_minor_per_hour>=0),
 add column preparation_minutes numeric check(preparation_minutes>=0),
 add column postprocess_minutes numeric check(postprocess_minutes>=0),
 add column failure_bps integer check(failure_bps between 0 and 5000),
 add column allowance_note text not null default '',
 add column allocation_note text not null default '',
 add column rounding_minor integer not null default 5000 check(rounding_minor in (1,5000,10000)),
 add column payment_fee_policy text not null default 'pending' check(payment_fee_policy in ('pending','excluded','pretax_percentage')),
 add column payment_fee_bps integer check(payment_fee_bps between 0 and 1000),
 add column payment_fee_fixed_minor integer check(payment_fee_fixed_minor>=0);
update private.cost_parameters set machine_minor_per_hour=2579,approved=false;
comment on column private.cost_parameters.margin_bps is 'Legacy Phase 3 value, retained for historical snapshots only. New prices use markup_bps.';

alter table private.variant_commercial
 add column height_pricing_enabled boolean not null default false,
 add column active_profile_id uuid,
 add column pricing_revision bigint not null default 1,
 add column artwork_approved boolean not null default false,
 add column development_minor bigint check(development_minor>=0),
 add column expected_sales integer check(expected_sales>0),
 add column artistic_minor integer check(artistic_minor>=0),
 add column rights_minor integer check(rights_minor>=0),
 add column customization_minor integer check(customization_minor>=0),
 add column artwork_note text not null default '',
 add column retail_markup_bps integer check(retail_markup_bps between 8000 and 10000),
 add column override_height_mm numeric,
 add column override_pretax_minor bigint check(override_pretax_minor>0),
 add column override_reason text,
 add column override_outside_band_approved boolean not null default false,
 add column override_cost_revision bigint,
 add column historical_reference jsonb;
update private.variant_commercial c set historical_reference='{"height_mm":220,"material_g":451,"hours":41,"layer_mm":0.12,"parts":4,"infill":null,"verified":false,"note":"Historical approximate entire-set slice. Infill unverified. Not an approved calibration or selling price."}'
 from public.variants v join public.products p on p.id=v.product_id where c.variant_id=v.id and v.format='print' and p.slug='ram-darbar';

create table private.manufacturing_profiles (
 id uuid primary key default gen_random_uuid(),variant_id uuid not null references public.variants,
 revision integer not null,model_revision text not null,source_signature text not null,source_manifest jsonb not null,
 reference_height_mm numeric not null check(reference_height_mm>0), min_height_mm numeric not null,max_height_mm numeric not null,
 infill integer not null check(infill in (10,15)),slicer_version text not null,printer_profile text not null,
 nozzle_mm numeric not null check(nozzle_mm>0),layer_mm numeric not null check(layer_mm>0),walls integer not null check(walls>0),
 supports text not null,reference_parts jsonb not null,build_x_mm numeric not null default 250 check(build_x_mm>0 and build_x_mm<=256),
 build_y_mm numeric not null default 250 check(build_y_mm>0 and build_y_mm<=256),build_z_mm numeric not null default 250 check(build_z_mm>0 and build_z_mm<=256),
 approved boolean not null default false,created_by uuid not null references auth.users,created_at timestamptz not null default now(),
 unique(variant_id,revision),check(min_height_mm>0 and max_height_mm>=min_height_mm and reference_height_mm between min_height_mm and max_height_mm)
);
alter table private.variant_commercial add foreign key(active_profile_id) references private.manufacturing_profiles;
create table private.slicer_calibrations (
 id uuid primary key default gen_random_uuid(),profile_id uuid not null references private.manufacturing_profiles,
 height_mm numeric not null check(height_mm>0),material_g numeric not null check(material_g>0),hours numeric not null check(hours>0),
 segment text not null,plate_count integer not null check(plate_count between 1 and 100),layout jsonb not null,
 package_weight_g numeric not null check(package_weight_g>0),package_longest_mm numeric not null check(package_longest_mm>0),
 source_digest text not null check(source_digest ~ '^[a-f0-9]{64}$'),evidence text not null,
 mass_includes_waste boolean not null,verified boolean not null default false,sliced_at timestamptz not null,
 created_by uuid not null references auth.users,created_at timestamptz not null default now(),unique(profile_id,height_mm)
);
create table private.height_quotes (
 id uuid primary key default gen_random_uuid(),variant_id uuid not null references public.variants,profile_id uuid not null references private.manufacturing_profiles,
 height_mm numeric not null,fingerprint text not null,unit_minor integer not null check(unit_minor>0),public_data jsonb not null,
 estimate jsonb not null,cost_snapshot jsonb not null,created_at timestamptz not null default now(),valid_until timestamptz not null default now()+interval '15 minutes'
);
create index height_quote_cache on private.height_quotes(variant_id,height_mm,fingerprint,valid_until);
alter table private.variant_commercial add column override_profile_id uuid references private.manufacturing_profiles;
create trigger height_quote_immutable before update or delete on private.height_quotes for each row execute function private.immutable_financial();
create trigger profile_immutable before update or delete on private.manufacturing_profiles for each row execute function private.immutable_financial();
create trigger calibration_immutable before update or delete on private.slicer_calibrations for each row execute function private.immutable_financial();

create function private.pricing_number(t text,lo numeric,hi numeric) returns numeric language plpgsql immutable set search_path='' as $$
declare n numeric;begin
 if t is null then return null;end if;
 if t !~ '^[0-9]+([.][0-9]{1,6})?$' then raise exception 'A finite non-negative decimal is required';end if;
 n:=t::numeric;if n<lo or n>hi then raise exception 'Numeric value is outside its approved limits';end if;return n;
end $$;
create function private.pricing_version() returns trigger language plpgsql set search_path='' as $$
begin if tg_table_name='cost_parameters' then new.revision:=old.revision+1;else new.pricing_revision:=old.pricing_revision+1;end if;return new;end $$;
create trigger cost_revision before update on private.cost_parameters for each row execute function private.pricing_version();
create trigger artwork_revision before update on private.variant_commercial for each row execute function private.pricing_version();

create function private.premium_retail(cost numeric,markup integer,increment integer,fee_bps integer default 0,fee_fixed integer default 0)
returns jsonb language plpgsql immutable set search_path='' as $$
declare factor numeric;target numeric;allocated numeric;begin
 if cost is null or cost::text in ('NaN','Infinity','-Infinity') or cost<=0 or markup is null or markup not between 8000 and 10000
 or increment is null or increment not in (1,5000,10000) or fee_bps is null or fee_bps not between 0 and 1000 or fee_fixed is null or fee_fixed<0 then raise exception 'Invalid approved premium pricing inputs';end if;
 factor:=1+markup::numeric/10000;
 -- Fees are explicitly scoped to the pre-tax product receipt, not GST or shipping.
 target:=ceil(((cost+fee_fixed)*factor/(1-fee_bps::numeric/10000*factor))/increment)*increment;
 allocated:=cost+fee_fixed+target*fee_bps/10000;
 return jsonb_build_object('allocated_cost_minor',ceil(allocated),'base_cost_minor',cost,'target_pretax_minor',target::bigint,
 'effective_markup_bps',round((target-allocated)/allocated*10000,2),'gross_margin_bps',round((target-allocated)/target*10000,2),'markup_bps',markup);
end $$;
create or replace function private.cost_price(p_estimate jsonb) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare c private.cost_parameters; grams numeric;hours numeric;prep numeric;post numeric;plates integer; material numeric;machine numeric;maintenance numeric;consumables numeric;
 labour numeric;failure numeric;design numeric:=0;art numeric:=0;rights numeric:=0;custom numeric:=0;direct numeric;outcome jsonb;markup integer;
begin
 select * into strict c from private.cost_parameters where singleton;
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
 post:=coalesce(private.pricing_number(p_estimate->>'postprocess_minutes',0,100000),c.postprocess_minutes);
 if p_estimate->>'category'='sculpture' then
  design:=private.pricing_number(p_estimate->>'design_minor',0,100000000);art:=private.pricing_number(p_estimate->>'artistic_minor',0,100000000);
  rights:=private.pricing_number(p_estimate->>'rights_minor',0,100000000);custom:=private.pricing_number(p_estimate->>'customization_minor',0,100000000);
  if design is null or art is null or rights is null or custom is null then raise exception 'Approve the product-specific artistic and rights allocations';end if;
 else custom:=coalesce(private.pricing_number(p_estimate->>'repair_minor',0,100000000),0);end if;
 material:=ceil(grams*c.pla_minor_per_g*(10000+c.waste_bps)/10000);machine:=ceil(hours*c.machine_minor_per_hour);
 maintenance:=ceil(hours*c.maintenance_minor_per_hour);consumables:=ceil(hours*c.consumables_minor_per_hour);
 labour:=ceil((prep+post)*c.labour_minor_per_hour/60);
 failure:=ceil((material+machine+maintenance+consumables+labour+c.finishing_minor)*c.failure_bps/10000);
 direct:=material+machine+maintenance+consumables+labour+c.finishing_minor+c.packaging_minor+failure+c.overhead_minor+design+art+rights+custom+c.other_minor;
 outcome:=private.premium_retail(direct,markup,c.rounding_minor,case when c.payment_fee_policy='pretax_percentage' then c.payment_fee_bps else 0 end,
 case when c.payment_fee_policy='pretax_percentage' then c.payment_fee_fixed_minor else 0 end);
 return outcome||jsonb_build_object('cost_revision',c.revision,'provisional',not coalesce((p_estimate->>'estimate_verified')::boolean,false),
 'electricity','excluded_by_owner','depreciation_provisional',c.depreciation_provisional,
 'components',jsonb_build_object('material',material,'depreciation',machine,'maintenance',maintenance,'consumables',consumables,'preparation_postprocessing',labour,
 'finishing',c.finishing_minor,'packaging',c.packaging_minor,'failure',failure,'overhead',c.overhead_minor,'design',design,'artistic',art,'rights',rights,'customization_repair',custom,'other',c.other_minor));
end $$;

create function private.model_manifest(p_variant uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('name',a.filename,'sha256',a.sha256,'asset_id',a.id,'version',a.version) order by a.filename),'[]')
 from (select distinct on(d.filename) d.* from public.digital_assets d join public.variants v on v.id=d.variant_id
 where v.product_id=(select product_id from public.variants where id=p_variant) order by d.filename,d.version desc) a
$$;
create function private.model_signature(p_variant uuid) returns text language sql stable security definer set search_path='' as $$
 select encode(extensions.digest(p_variant::text||private.model_manifest(p_variant)::text,'sha256'),'hex')
$$;
create function private.height_fingerprint(p_variant uuid) returns text language sql stable security definer set search_path='' as $$
 select encode(extensions.digest(jsonb_build_array(to_jsonb(c),to_jsonb(v),private.model_signature(p_variant),a.available,a.price_minor,p.status,
 (select to_jsonb(t) from private.tax_rules t where t.id=v.tax_rule_id),(select jsonb_build_array(tax_approved,price_display) from private.business_profile))::text,'sha256'),'hex')
 from private.cost_parameters c cross join private.variant_commercial v join public.variants a on a.id=v.variant_id join public.products p on p.id=a.product_id
 where v.variant_id=p_variant and c.singleton
$$;

create function private.validate_slice(p private.manufacturing_profiles,a jsonb) returns void language plpgsql set search_path='' as $$
declare h numeric;layout jsonb:=a->'layout';part jsonb;other jsonb;ref jsonb;scale numeric;w numeric;d numeric;z numeric;x numeric;y numeric;plate integer;
begin
 h:=private.pricing_number(a->>'height_mm',p.min_height_mm,p.max_height_mm);scale:=h/p.reference_height_mm;
 if h is null or jsonb_typeof(layout)<>'array' or jsonb_array_length(layout)<>jsonb_array_length(p.reference_parts)
 or coalesce((a->>'quantity')::integer,1)<>1 or not coalesce((a->>'includes_supports_and_plate_overhead')::boolean,false)
 or (a->>'plate_count')::integer not between 1 and 100 or length(trim(coalesce(a->>'segment','')))<2
 or length(trim(coalesce(a->>'evidence','')))<10 or a->>'mass_includes_waste' is null then raise exception 'A complete unit/set slice, plate overhead and documented layout are required';end if;
 if (select count(distinct value->>'part') from jsonb_array_elements(layout))<>jsonb_array_length(p.reference_parts)
 or (select count(distinct (value->>'plate')::integer) from jsonb_array_elements(layout))<>(a->>'plate_count')::integer then raise exception 'Each figure and every declared plate must be represented';end if;
 for part in select * from jsonb_array_elements(layout) loop
  select value into ref from jsonb_array_elements(p.reference_parts) where value->>'name'=part->>'part';
  if ref is null then raise exception 'Layout figure does not belong to this model';end if;
  x:=private.pricing_number(part->>'x',0,256);y:=private.pricing_number(part->>'y',0,256);z:=private.pricing_number(part->>'z',0,256);
  w:=private.pricing_number(part->>'w',0.001,256);d:=private.pricing_number(part->>'d',0.001,256);plate:=(part->>'plate')::integer;
  if x is null or y is null or z is null or w is null or d is null or part->>'h' is null or plate is null or plate not between 1 and (a->>'plate_count')::integer
   or x+w>p.build_x_mm or y+d>p.build_y_mm or z+private.pricing_number(part->>'h',0.001,256)>p.build_z_mm
   or w<(ref->>'width_mm')::numeric*scale or d<(ref->>'depth_mm')::numeric*scale or (part->>'h')::numeric<(ref->>'height_mm')::numeric*scale then raise exception 'Scaled figures/support envelopes do not fit the approved build volume';end if;
  for other in select * from jsonb_array_elements(layout) where value->>'part'<>part->>'part' and (value->>'plate')::integer=plate loop
   if x<(other->>'x')::numeric+(other->>'w')::numeric and x+w>(other->>'x')::numeric
    and y<(other->>'y')::numeric+(other->>'d')::numeric and y+d>(other->>'y')::numeric then raise exception 'Plate envelopes overlap; review the arrangement';end if;
  end loop;
 end loop;
end $$;
create function private.height_estimate(p_variant uuid,p_height numeric) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare p private.manufacturing_profiles;c private.variant_commercial;l private.slicer_calibrations;u private.slicer_calibrations;grams numeric;hours numeric;t numeric;
begin
 if p_height is null or p_height::text in ('NaN','Infinity','-Infinity') or p_height<=0 then raise exception 'Invalid requested height';end if;
 select * into strict c from private.variant_commercial where variant_id=p_variant;
 select * into p from private.manufacturing_profiles where id=c.active_profile_id and variant_id=p_variant and approved;
 if not found then raise exception 'Awaiting slicing: approved model-specific calibration is required';end if;
 if p.source_signature<>private.model_signature(p_variant) then raise exception 'Requires revalidation: the source model revision changed';end if;
 if p_height not between p.min_height_mm and p.max_height_mm then raise exception 'Height is outside the validated manufacturing range';end if;
 select * into l from private.slicer_calibrations where profile_id=p.id and verified and height_mm<=p_height order by height_mm desc limit 1;
 select * into u from private.slicer_calibrations where profile_id=p.id and verified and height_mm>=p_height order by height_mm limit 1;
 if l.id is null or u.id is null then raise exception 'Awaiting slicing: no extrapolation beyond verified anchors';end if;
 if l.id=u.id then grams:=l.material_g;hours:=l.hours;
 else
  if l.segment<>u.segment or l.plate_count<>u.plate_count or l.mass_includes_waste<>u.mass_includes_waste then raise exception 'Support, orientation or plate discontinuity requires an exact reviewed slice';end if;
  t:=ln(p_height/l.height_mm)/ln(u.height_mm/l.height_mm);
  grams:=ceil(l.material_g*exp(ln(u.material_g/l.material_g)*t)*1000)/1000;
  hours:=ceil(l.hours*exp(ln(u.hours/l.hours)*t)*10000)/10000;
 end if;
 if grams<l.material_g or grams>u.material_g+0.001 or hours<l.hours or hours>u.hours+0.0001 then raise exception 'Interpolated estimate failed its calibrated bounds';end if;
 return jsonb_build_object('material_g',grams,'machine_hours',hours,'plate_count',u.plate_count,'mass_includes_waste',u.mass_includes_waste,
 'package_weight_g',u.package_weight_g,'package_longest_mm',u.package_longest_mm,'profile_id',p.id,'profile_revision',p.revision,
 'model_revision',p.model_revision,'source_signature',p.source_signature,'source_manifest',p.source_manifest,'lower_anchor',l.id,'upper_anchor',u.id,
 'layout_source_height_mm',u.height_mm,'height_mm',p_height,'reference_height_mm',p.reference_height_mm,'scale',p_height/p.reference_height_mm,
 'dimensions',(select jsonb_agg(jsonb_build_object('name',r->>'name','width_mm',round((r->>'width_mm')::numeric*p_height/p.reference_height_mm,3),
 'depth_mm',round((r->>'depth_mm')::numeric*p_height/p.reference_height_mm,3),'height_mm',round((r->>'height_mm')::numeric*p_height/p.reference_height_mm,3))) from jsonb_array_elements(p.reference_parts) r));
end $$;
create function private.height_cost(p_variant uuid,e jsonb) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v private.variant_commercial;c private.cost_parameters;result jsonb;allocated numeric;markup numeric;begin
 select * into strict v from private.variant_commercial where variant_id=p_variant;select * into strict c from private.cost_parameters where singleton;
 if not v.artwork_approved or v.development_minor is null or v.expected_sales is null or v.artistic_minor is null or v.rights_minor is null or v.customization_minor is null
 or length(trim(v.artwork_note))<10 then raise exception 'Awaiting cost approval: approve artistic, development and rights allocations';end if;
 result:=private.cost_price(e||jsonb_build_object('category','sculpture','estimate_verified',true,'markup_bps',coalesce(v.retail_markup_bps,c.markup_bps),
 'design_minor',ceil(v.development_minor::numeric/v.expected_sales),'artistic_minor',v.artistic_minor,'rights_minor',v.rights_minor,'customization_minor',v.customization_minor));
 if v.override_height_mm=(e->>'height_mm')::numeric and v.override_pretax_minor is not null then
  if v.override_cost_revision<>c.revision or v.override_profile_id is distinct from v.active_profile_id then raise exception 'Requires revalidation: curated price approval is stale';end if;
  allocated:=(result->>'base_cost_minor')::numeric+case when c.payment_fee_policy='pretax_percentage' then c.payment_fee_fixed_minor+v.override_pretax_minor::numeric*c.payment_fee_bps/10000 else 0 end;
  markup:=(v.override_pretax_minor-allocated)/allocated*10000;
  if (markup<8000 or markup>10000) and not v.override_outside_band_approved then raise exception 'Curated price outside 80–100%% markup requires explicit owner approval';end if;
  if length(trim(coalesce(v.override_reason,'')))<10 then raise exception 'Document the curated-price approval';end if;
  result:=result||jsonb_build_object('allocated_cost_minor',ceil(allocated),'target_pretax_minor',v.override_pretax_minor,'effective_markup_bps',round(markup,2),
    'gross_margin_bps',round((v.override_pretax_minor-allocated)/v.override_pretax_minor*10000,2),'manual_override',true,'override_reason',v.override_reason);
 end if;return result;
end $$;
create function public.height_quote(p_variant uuid,p_height text) returns jsonb language plpgsql security definer set search_path='' as $$
declare c private.variant_commercial;e jsonb;cost jsonb;v record;q private.height_quotes;f text;h numeric;unit bigint;tax private.tax_rules;
begin
 h:=round(private.pricing_number(p_height,1,2000),3);
 select a.*,p.status,p.sample into v from public.variants a join public.products p on p.id=a.product_id where a.id=p_variant and a.format='print';
 if not found or not v.available or v.status<>'published' or v.sample then raise exception 'This printed edition is not approved for sale';end if;
 select * into c from private.variant_commercial where variant_id=p_variant;
 if not coalesce(c.height_pricing_enabled,false) then raise exception 'Awaiting slicing: height pricing is not approved for this edition';end if;
 f:=private.height_fingerprint(p_variant);perform pg_advisory_xact_lock(hashtextextended(f||h::text,0));
 select * into q from private.height_quotes where variant_id=p_variant and height_mm=h and fingerprint=f and valid_until>now() order by created_at desc limit 1;
 if found then return q.public_data||jsonb_build_object('quote_id',q.id,'valid_until',q.valid_until);end if;
 e:=private.height_estimate(p_variant,h);cost:=private.height_cost(p_variant,e);
 select * into tax from private.tax_rules where id=c.tax_rule_id and approved and category='physical' and effective_from<=current_date and (effective_until is null or effective_until>=current_date);
 if not found or not exists(select 1 from private.business_profile where singleton and tax_approved) then raise exception 'Price requires review: GST treatment awaits accountant approval';end if;
 unit:=(cost->>'target_pretax_minor')::bigint;
 if tax.price_inclusive then unit:=unit+round(unit::numeric*tax.rate_bps/10000);end if;
 if unit<=0 or unit>100000000 then raise exception 'Price requires a manual quotation';end if;
 insert into private.height_quotes(variant_id,profile_id,height_mm,fingerprint,unit_minor,estimate,cost_snapshot,public_data)
 values(p_variant,c.active_profile_id,h,f,unit,e,cost,jsonb_build_object('status','priced','height_mm',h,'unit_minor',unit,'tax_inclusive',tax.price_inclusive,
 'scale',e->'scale','dimensions',e->'dimensions','profile_revision',e->'profile_revision','basis','Slicer-calibrated estimate; shipping checked separately')) returning * into q;
 return q.public_data||jsonb_build_object('quote_id',q.id,'valid_until',q.valid_until);
end $$;
create function private.valid_height_quote(p_quote uuid,p_variant uuid,p_height numeric) returns private.height_quotes language plpgsql stable security definer set search_path='' as $$
declare q private.height_quotes;begin
 select * into q from private.height_quotes where id=p_quote and variant_id=p_variant and height_mm=p_height and valid_until>now();
 if not found or q.fingerprint is distinct from private.height_fingerprint(p_variant) then raise exception 'Height price expired or changed. Refresh the selected size before checkout';end if;return q;
end $$;

create function private.height_readiness(p_variant uuid) returns text language sql stable security definer set search_path='' as $$
 select case when v.variant_id is null then 'incomplete' when p.id is null or not p.approved then 'awaiting_slicing'
 when p.source_signature<>private.model_signature(p_variant) then 'requires_revalidation'
 when not c.approved or not v.artwork_approved then 'awaiting_cost_approval'
 when v.height_pricing_enabled and a.available and exists(select 1 from private.business_profile where tax_approved)
 and exists(select 1 from private.tax_rules t where t.id=v.tax_rule_id and t.approved and t.effective_from<=current_date and (t.effective_until is null or t.effective_until>=current_date)) then 'approved_for_sale'
 else 'ready_for_pricing' end
 from public.variants a left join private.variant_commercial v on v.variant_id=a.id left join private.manufacturing_profiles p on p.id=v.active_profile_id
 cross join private.cost_parameters c where a.id=p_variant
$$;
create function public.height_options(p_variant uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('enabled',coalesce(c.height_pricing_enabled,false),'state',private.height_readiness(v.id),
 'reference_height_mm',p.reference_height_mm,'min_height_mm',p.min_height_mm,'max_height_mm',p.max_height_mm,
 'default_height_mm',coalesce((v.attributes->>'height_mm')::numeric,p.reference_height_mm))
 from public.variants v join public.products a on a.id=v.product_id left join private.variant_commercial c on c.variant_id=v.id
 left join private.manufacturing_profiles p on p.id=c.active_profile_id and p.approved where v.id=p_variant and v.format='print' and a.status='published' and not a.sample
$$;
create function public.pricing_admin_read() returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('costs',(select to_jsonb(c) from private.cost_parameters c),
 'products',(select coalesce(jsonb_agg(to_jsonb(c)||jsonb_build_object('variant_id',v.id,'name',p.name,'available',v.available,'price_minor',v.price_minor,
 'state',private.height_readiness(v.id),'sources',private.model_manifest(v.id))),'[]') from public.variants v join public.products p on p.id=v.product_id left join private.variant_commercial c on c.variant_id=v.id where v.format='print'),
 'profiles',(select coalesce(jsonb_agg(to_jsonb(p)||jsonb_build_object('anchors',(select coalesce(jsonb_agg(to_jsonb(a) order by height_mm),'[]') from private.slicer_calibrations a where a.profile_id=p.id))),'[]') from private.manufacturing_profiles p))
$$;
alter function public.commercial_configure(text,jsonb,uuid,text) rename to commercial_configure_phase3;
create function public.commercial_configure(p_area text,p_data jsonb,p_actor uuid,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
#variable_conflict use_variable
declare result jsonb;old jsonb;id uuid;v public.variants;p private.manufacturing_profiles;a jsonb;ref jsonb;manifest jsonb;c private.cost_parameters;
 g numeric;t numeric;lastg numeric:=0;lastt numeric:=0;h numeric;lo numeric;hi numeric;rev integer;cost jsonb;tax private.tax_rules;unit bigint;
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) or length(trim(coalesce(p_reason,'')))<10 then raise exception 'Owner membership and a documented approval reason are required';end if;
 if p_area='costs' then
  select to_jsonb(x) into old from private.cost_parameters x for update;
  update private.cost_parameters set equipment_basis_minor=coalesce((p_data->>'equipment_basis_minor')::bigint,equipment_basis_minor),
   productive_life_hours=coalesce(private.pricing_number(p_data->>'productive_life_hours',1,100000),productive_life_hours),
   markup_bps=coalesce((p_data->>'markup_bps')::integer,10000),maintenance_minor_per_hour=(p_data->>'maintenance_minor_per_hour')::integer,
   consumables_minor_per_hour=(p_data->>'consumables_minor_per_hour')::integer,preparation_minutes=private.pricing_number(p_data->>'preparation_minutes',0,100000),
   postprocess_minutes=private.pricing_number(p_data->>'postprocess_minutes',0,100000),labour_minor_per_hour=(p_data->>'labour_minor_per_hour')::integer,
   waste_bps=(p_data->>'waste_bps')::integer,failure_bps=(p_data->>'failure_bps')::integer,allowance_note=coalesce(p_data->>'allowance_note',''),
   allocation_note=coalesce(p_data->>'allocation_note',''),finishing_minor=(p_data->>'finishing_minor')::integer,packaging_minor=(p_data->>'packaging_minor')::integer,
   overhead_minor=(p_data->>'overhead_minor')::integer,other_minor=(p_data->>'other_minor')::integer,
   rounding_minor=coalesce((p_data->>'rounding_minor')::integer,5000),payment_fee_policy=coalesce(p_data->>'payment_fee_policy','pending'),
   payment_fee_bps=(p_data->>'payment_fee_bps')::integer,payment_fee_fixed_minor=(p_data->>'payment_fee_fixed_minor')::integer,
   approved=coalesce((p_data->>'approved')::boolean,false) where singleton;
  update private.cost_parameters set machine_minor_per_hour=round(equipment_basis_minor::numeric/productive_life_hours) where singleton;
  select * into strict c from private.cost_parameters;
  if c.approved then perform private.cost_price('{"material_g":1,"machine_hours":1,"estimate_verified":false}');end if;
  result:=to_jsonb(c);
 elsif p_area='pricing_profile' then
  id:=(p_data->>'variant_id')::uuid;select * into strict v from public.variants where variants.id=id and format='print' for update;
  manifest:=private.model_manifest(id);
  if jsonb_array_length(manifest)=0 or exists(select 1 from jsonb_array_elements(manifest) where coalesce(value->>'sha256','') !~ '^[a-f0-9]{64}$') then raise exception 'Upload hashed original model files before binding a calibration';end if;
  h:=private.pricing_number(p_data->>'reference_height_mm',1,2000);lo:=private.pricing_number(p_data->>'min_height_mm',1,2000);hi:=private.pricing_number(p_data->>'max_height_mm',1,2000);
  if h is null or lo is null or hi is null or jsonb_typeof(p_data->'reference_parts') is distinct from 'array'
  or jsonb_array_length(p_data->'reference_parts')<>jsonb_array_length(manifest) or length(trim(coalesce(p_data->>'model_revision','')))<3
  or length(trim(coalesce(p_data->>'slicer_version','')))<3 or length(trim(coalesce(p_data->>'printer_profile','')))<3
  or length(trim(coalesce(p_data->>'supports','')))<3 then raise exception 'Complete model identity, reference dimensions and controlled process settings';end if;
  if (select count(distinct value->>'name') from jsonb_array_elements(p_data->'reference_parts'))<>jsonb_array_length(manifest) then raise exception 'Reference geometry must cover each figure exactly once';end if;
  for ref in select * from jsonb_array_elements(p_data->'reference_parts') loop
   if not manifest @> jsonb_build_array(jsonb_build_object('name',ref->>'name'))
   or private.pricing_number(ref->>'width_mm',0.001,2000) is null or private.pricing_number(ref->>'depth_mm',0.001,2000) is null
   or private.pricing_number(ref->>'height_mm',0.001,2000) is null then raise exception 'Reference dimensions must belong to the current model set';end if;
  end loop;
  if abs((select max((value->>'height_mm')::numeric) from jsonb_array_elements(p_data->'reference_parts'))-h)>0.1 then raise exception 'Selected height means the tallest reference figure';end if;
  select coalesce(max(revision),0)+1 into rev from private.manufacturing_profiles where variant_id=id;
  insert into private.manufacturing_profiles(variant_id,revision,model_revision,source_signature,source_manifest,reference_height_mm,min_height_mm,max_height_mm,
   infill,slicer_version,printer_profile,nozzle_mm,layer_mm,walls,supports,reference_parts,build_x_mm,build_y_mm,build_z_mm,approved,created_by)
  values(id,rev,p_data->>'model_revision',private.model_signature(id),manifest,h,lo,hi,(p_data->>'infill')::integer,p_data->>'slicer_version',p_data->>'printer_profile',
   private.pricing_number(p_data->>'nozzle_mm',0.1,2),private.pricing_number(p_data->>'layer_mm',0.01,1),(p_data->>'walls')::integer,p_data->>'supports',p_data->'reference_parts',
   coalesce(private.pricing_number(p_data->>'build_x_mm',1,256),250),coalesce(private.pricing_number(p_data->>'build_y_mm',1,256),250),coalesce(private.pricing_number(p_data->>'build_z_mm',1,256),250),
   coalesce((p_data->>'approved')::boolean,false),p_actor) returning * into p;
  if jsonb_typeof(p_data->'anchors') is distinct from 'array' or jsonb_array_length(p_data->'anchors')>50 then raise exception 'Import a bounded array of reviewed slicer estimates';end if;
  for a in select * from jsonb_array_elements(p_data->'anchors') order by (value->>'height_mm')::numeric loop
   perform private.validate_slice(p,a);g:=private.pricing_number(a->>'material_g',0.001,1000000);t:=private.pricing_number(a->>'hours',0.001,100000);
   if g is null or t is null or g<lastg or t<lastt then raise exception 'Calibration mass and time must be positive and monotonic';end if;lastg:=g;lastt:=t;
   if p.approved and not coalesce((a->>'verified')::boolean,false) then raise exception 'All anchors in an approved profile must be verified';end if;
   insert into private.slicer_calibrations(profile_id,height_mm,material_g,hours,segment,plate_count,layout,package_weight_g,package_longest_mm,source_digest,evidence,mass_includes_waste,verified,sliced_at,created_by)
   values(p.id,(a->>'height_mm')::numeric,g,t,a->>'segment',(a->>'plate_count')::integer,a->'layout',private.pricing_number(a->>'package_weight_g',0.001,1000000),
    private.pricing_number(a->>'package_longest_mm',0.001,2000),a->>'source_digest',a->>'evidence',(a->>'mass_includes_waste')::boolean,coalesce((a->>'verified')::boolean,false),(a->>'sliced_at')::timestamptz,p_actor);
  end loop;
  if p.approved and (not exists(select 1 from private.slicer_calibrations where profile_id=p.id and height_mm=h and verified)
   or lo<>(select min(height_mm) from private.slicer_calibrations where profile_id=p.id) or hi<>(select max(height_mm) from private.slicer_calibrations where profile_id=p.id)) then raise exception 'Verify reference and both manufacturing-range boundaries';end if;
  result:=to_jsonb(p);
 elsif p_area='pricing_product' then
  id:=(p_data->>'variant_id')::uuid;select * into strict v from public.variants where variants.id=id and format='print' for update;
  if p_data->>'active_profile_id' is not null and not exists(select 1 from private.manufacturing_profiles where manufacturing_profiles.id=(p_data->>'active_profile_id')::uuid and variant_id=id) then raise exception 'Manufacturing profile belongs to another model';end if;
  insert into private.variant_commercial(variant_id) values(id) on conflict do nothing;
  select to_jsonb(x) into old from private.variant_commercial x where variant_id=id for update;
  update private.variant_commercial set active_profile_id=nullif(p_data->>'active_profile_id','')::uuid,height_pricing_enabled=false,
   development_minor=(p_data->>'development_minor')::bigint,expected_sales=(p_data->>'expected_sales')::integer,artistic_minor=(p_data->>'artistic_minor')::integer,
   rights_minor=(p_data->>'rights_minor')::integer,customization_minor=(p_data->>'customization_minor')::integer,artwork_note=coalesce(p_data->>'artwork_note',''),
   artwork_approved=coalesce((p_data->>'artwork_approved')::boolean,false),retail_markup_bps=nullif(p_data->>'retail_markup_bps','')::integer,
   override_height_mm=private.pricing_number(p_data->>'override_height_mm',1,2000),override_pretax_minor=(p_data->>'override_pretax_minor')::bigint,
   override_reason=p_data->>'override_reason',override_outside_band_approved=coalesce((p_data->>'override_outside_band_approved')::boolean,false),
   override_cost_revision=(select revision from private.cost_parameters),override_profile_id=nullif(p_data->>'active_profile_id','')::uuid,updated_at=now()
   where variant_id=id;
  if (p_data->>'override_pretax_minor') is not null then
   perform private.height_cost(id,private.height_estimate(id,(p_data->>'override_height_mm')::numeric));
  end if;select to_jsonb(x) into result from private.variant_commercial x where variant_id=id;
 elsif p_area='pricing_activate' then
  id:=(p_data->>'variant_id')::uuid;select * into strict v from public.variants where variants.id=id and format='print' for update;
  select x.* into strict p from private.manufacturing_profiles x join private.variant_commercial y on y.active_profile_id=x.id where y.variant_id=id;
  cost:=private.height_cost(id,private.height_estimate(id,p.reference_height_mm));
  select t.* into tax from private.variant_commercial x join private.tax_rules t on t.id=x.tax_rule_id where x.variant_id=id and t.approved and t.category='physical'
    and t.effective_from<=current_date and (t.effective_until is null or t.effective_until>=current_date);
  if not found or not exists(select 1 from private.business_profile where tax_approved) then raise exception 'Accountant-approved GST treatment is required before price activation';end if;
  if coalesce((p_data->>'apply_reference_price')::boolean,false) then
   unit:=(cost->>'target_pretax_minor')::bigint;if tax.price_inclusive then unit:=unit+round(unit::numeric*tax.rate_bps/10000);end if;
   if unit not between 1 and 100000000 then raise exception 'Reference price requires manual review';end if;
   update public.variants set price_minor=unit,attributes=attributes||jsonb_build_object('height_mm',p.reference_height_mm) where variants.id=id;
  end if;
  if coalesce((p_data->>'make_available')::boolean,false) then update public.variants set available=true where variants.id=id and price_minor>0;end if;
  update private.variant_commercial set height_pricing_enabled=true,updated_at=now() where variant_id=id returning to_jsonb(variant_commercial.*) into result;
 else
  if p_area='variant' and coalesce((p_data->>'apply_target')::boolean,false) then raise exception 'Use the reviewed premium profile reference-price approval';end if;
  return public.commercial_configure_phase3(p_area,p_data,p_actor,p_reason);
 end if;
 insert into private.commercial_audit(actor_id,area,record_id,before_data,after_data,reason) values(p_actor,p_area,coalesce(id::text,result->>'id'),old,result,p_reason);return result;
end $$;
create or replace function public.commercial_cart(p_data jsonb) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare q private.height_quotes; idx integer:=-1; item jsonb; v record; c private.variant_commercial; zone private.shipping_zones; pin private.shipping_pins;
 b private.business_profile; state text; qty integer; physical boolean:=false; weight numeric:=0; longest numeric:=0; units integer:=0;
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
  ship:=zone.rate_minor;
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

alter table public.order_items add column pricing_quote_id uuid references private.height_quotes;
create or replace function public.submit_work(p_id uuid,p_secret text,p_digest text,p_owner uuid,p_data jsonb,p_files jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare snapshot jsonb; previous private.receipts; line jsonb; original jsonb; v record; q private.height_quotes;
begin
 if p_data->>'kind'<>'order' then return public.submit_work_before_commercial(p_id,p_secret,p_digest,p_owner,p_data,p_files);end if;
 perform pg_advisory_xact_lock(hashtextextended(p_id::text,0));
 select * into previous from private.receipts where receipts.id=p_id;
 if found then
  if previous.secret_hash<>p_secret or previous.payload_hash<>p_digest then raise exception 'Request identifier conflict';end if;return p_id;
 end if;
 perform 1 from private.business_profile where singleton for share;
 perform 1 from private.cost_parameters where singleton for share;
 perform 1 from public.variants where variants.id in(select (value->>'variant_id')::uuid from jsonb_array_elements(p_data->'items')) order by variants.id for share;
 perform 1 from private.variant_commercial where variant_id in(select (value->>'variant_id')::uuid from jsonb_array_elements(p_data->'items')) order by variant_id for share;
 snapshot:=public.commercial_cart(p_data);
 if (p_data->>'terms_id')::uuid is distinct from (snapshot->>'terms_id')::uuid then raise exception 'Acknowledge the current terms before payment';end if;
 if exists(select 1 from jsonb_array_elements(snapshot->'lines') l where l->>'format'='print') and
 (coalesce(length(trim(p_data#>>'{shipping,address}')),0)=0 or coalesce(length(trim(p_data#>>'{shipping,city}')),0)=0 or coalesce(p_data#>>'{shipping,pin}','') !~ '^[0-9]{6}$') then raise exception 'Delivery address required';end if;
 insert into private.receipts values(p_id,p_secret,p_digest);
 insert into public.orders(id,owner_id,name,email,shipping,total_minor) values(p_id,p_owner,p_data->>'name',p_data->>'email',p_data->'shipping',0);
 for line in select * from jsonb_array_elements(snapshot->'lines') where value->>'variant_id' is not null loop
  if line->>'format'='stl' and not coalesce(p_data->'digital_ack','[]'::jsonb) @> jsonb_build_array(line->>'licence_id') then raise exception 'Acknowledge the product-specific STL licence';end if;
  original:=p_data->'items'->(line->>'input_index')::integer;
  select a.*,p.name into strict v from public.variants a join public.products p on p.id=a.product_id where a.id=(line->>'variant_id')::uuid;
  q:=null;
  if line->>'pricing_quote_id' is not null then select * into q from private.height_quotes where id=(line->>'pricing_quote_id')::uuid;end if;
  insert into public.order_items(order_id,variant_id,product_name,sku,format,quantity,unit_minor,preferences,pricing_quote_id)
  values(p_id,v.id,v.name,v.sku,v.format,(line->>'quantity')::integer,(line->>'unit_minor')::integer,
   (original-'variant_id'-'quantity'-'price'-'unit_minor')||jsonb_strip_nulls(jsonb_build_object('uniform_scale',q.estimate->'scale','profile_revision',q.public_data->'profile_revision')),
   q.id);
 end loop;
 update public.orders set total_minor=(snapshot->>'total_minor')::bigint,billing=p_data->'billing',commercial_snapshot=snapshot where orders.id=p_id;
 insert into private.notifications(entity_id,event) values(p_id,'order.submitted');
 return p_id;
end $$;
alter table private.request_quotes add column engineering_cost jsonb;
alter function public.commercial_quote_issue(uuid,jsonb,uuid) rename to commercial_quote_issue_phase3;
create function public.commercial_quote_issue(p_id uuid,p_data jsonb,p_actor uuid) returns uuid language plpgsql security definer set search_path='' as $$
declare r public.requests;cost jsonb;params private.cost_parameters;tax private.tax_rules;amount bigint;allocated numeric;markup numeric;q uuid;
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) then raise exception 'Owner required';end if;
 select * into strict r from public.requests where id=p_id for update;
 if r.kind='print' then
  cost:=private.cost_price(jsonb_build_object('category','customer_print','material_g',p_data#>>'{production,material_g}',
   'machine_hours',p_data#>>'{production,hours}','plate_count',coalesce(p_data#>>'{production,plate_count}','1'),
   'mass_includes_waste',coalesce(p_data#>>'{production,mass_includes_waste}','true'),
   'estimate_verified',p_data#>>'{production,verified}','repair_minor',p_data->>'repair_minor'));
  amount:=(cost->>'target_pretax_minor')::bigint;
  if p_data->>'manual_pretax_minor' is not null then
   amount:=private.pricing_number(p_data->>'manual_pretax_minor',1,100000000);
   if length(trim(coalesce(p_data->>'override_reason','')))<10 then raise exception 'Document the customer-print price override';end if;
   select * into strict params from private.cost_parameters where singleton;
   allocated:=(cost->>'base_cost_minor')::numeric+case when params.payment_fee_policy='pretax_percentage' then params.payment_fee_fixed_minor+amount::numeric*params.payment_fee_bps/10000 else 0 end;
   markup:=(amount-allocated)/allocated*10000;
   if (markup<8000 or markup>10000) and not coalesce((p_data->>'outside_band_approved')::boolean,false) then raise exception 'Approve the price outside the 80–100%% markup band';end if;
   cost:=cost||jsonb_build_object('target_pretax_minor',amount,'effective_markup_bps',round(markup,2),'gross_margin_bps',round((amount-allocated)/amount*10000,2),'override_reason',p_data->>'override_reason');
  end if;
  select * into strict tax from private.tax_rules where id=(p_data->>'tax_rule_id')::uuid and category='printing' and approved;
  if tax.price_inclusive then amount:=amount+round(amount::numeric*tax.rate_bps/10000);end if;
  p_data:=p_data||jsonb_build_object('amount_minor',amount);
 end if;
 q:=public.commercial_quote_issue_phase3(p_id,p_data,p_actor);
 if cost is not null then
  update private.request_quotes set engineering_cost=cost,snapshot=snapshot||jsonb_build_object('pricing_basis','Reviewed manufacturing estimate','cost_revision',cost->'cost_revision') where id=q;
 end if;
 return q;
end $$;
create or replace function public.commercial_request_read(p_id uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('billing',(select commercial_details->'billing' from public.requests where id=p_id),
 'quotes',coalesce((select jsonb_agg((to_jsonb(q)-'engineering_cost')||jsonb_build_object('milestones',(select jsonb_agg(to_jsonb(m) order by position) from private.payment_milestones m where m.quote_id=q.id))) from private.request_quotes q where q.request_id=p_id),'[]'::jsonb),
 'production',coalesce((select jsonb_agg(to_jsonb(j)||jsonb_build_object('fulfilment',(select to_jsonb(f)-'created_by' from private.fulfilments f where f.job_id=j.id))) from private.production_jobs j where request_id=p_id),'[]'::jsonb),
 'final_files_released',private.final_delivery_ready(p_id))
$$;

create function private.height_job_estimates() returns trigger language plpgsql security definer set search_path='' as $$
declare hours numeric;grams numeric;items integer;quoted integer;
begin
 if new.order_id is not null then
  select count(*),count(q.id),sum((q.estimate->>'machine_hours')::numeric*i.quantity),sum((q.estimate->>'material_g')::numeric*i.quantity)
   into items,quoted,hours,grams from public.order_items i left join private.height_quotes q on q.id=i.pricing_quote_id where i.order_id=new.order_id and i.format='print';
  if items>0 and items=quoted then new.estimated_hours:=hours;new.estimated_material_g:=grams;new.estimates_verified:=true;end if;
 end if;return new;
end $$;
create trigger height_job_estimates before insert on private.production_jobs for each row execute function private.height_job_estimates();
alter table private.manufacturing_profiles enable row level security;
alter table private.slicer_calibrations enable row level security;
alter table private.height_quotes enable row level security;
revoke all on private.manufacturing_profiles,private.slicer_calibrations,private.height_quotes from public,anon,authenticated;
do $$ declare f record;begin
 for f in select p.oid::regprocedure signature from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where (n.nspname='private' and p.proname in ('pricing_number','pricing_version','premium_retail','cost_price','model_manifest','model_signature','height_fingerprint','validate_slice','height_estimate','height_cost','valid_height_quote','height_readiness','height_job_estimates'))
 or (n.nspname='public' and p.proname in ('height_quote','height_options','pricing_admin_read','commercial_cart','submit_work','commercial_configure','commercial_configure_phase3','commercial_quote_issue','commercial_quote_issue_phase3','commercial_request_read')) loop
  execute format('revoke all on function %s from public,anon,authenticated',f.signature);
  execute format('grant execute on function %s to service_role',f.signature);
 end loop;
end $$;
