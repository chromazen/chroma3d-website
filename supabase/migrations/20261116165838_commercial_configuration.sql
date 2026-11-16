-- Commercial configuration is private; incomplete values never imply approval.
create table private.business_profile (
 singleton boolean primary key default true check(singleton), legal_name text, trade_name text not null default 'Chroma3D',
 constitution text, gstin text, gst_type text, gst_effective date, gst_issued date,
 address jsonb, state_code text, email text not null default 'chromazen.zen@gmail.com', phone text not null default '+91 93429 72807',
 registration_metadata jsonb not null default '{}', price_display text not null default 'inclusive' check(price_display in ('inclusive','exclusive')),
 shipping_tax_treatment text check(shipping_tax_treatment in ('allocate','separate')), shipping_tax_rule uuid,
 tax_approved boolean not null default false, invoice_approved boolean not null default false,
 fiscal_requirements_reviewed boolean not null default false, invoice_prefix text not null default 'C3' check(invoice_prefix ~ '^[A-Z0-9]{1,4}$'),
 public_address boolean not null default false, updated_at timestamptz not null default now()
);
insert into private.business_profile(singleton) values(true);
create table private.cost_parameters (
 singleton boolean primary key default true check(singleton), pla_minor_per_g integer not null default 100 check(pla_minor_per_g=100),
 margin_bps integer not null default 4000 check(margin_bps=4000), waste_bps integer check(waste_bps between 0 and 10000),
 machine_minor_per_hour integer check(machine_minor_per_hour>=0), labour_minor_per_hour integer check(labour_minor_per_hour>=0),
 finishing_minor integer check(finishing_minor>=0), packaging_minor integer check(packaging_minor>=0),
 overhead_minor integer check(overhead_minor>=0), other_minor integer check(other_minor>=0), approved boolean not null default false
);
insert into private.cost_parameters(singleton) values(true);
create table private.tax_rules (
 id uuid primary key default gen_random_uuid(), code text not null unique check(length(code) between 1 and 80),
 category text not null check(category in ('physical','digital','printing','design','shipping')),
 hsn_sac text not null check(hsn_sac ~ '^[0-9]{4,8}$'), rate_bps integer not null check(rate_bps between 0 and 10000),
 price_inclusive boolean not null, place_basis text not null check(place_basis in ('goods_delivery','recipient_address')),
 effective_from date not null, effective_until date, approved boolean not null default false,
 approved_by uuid references auth.users, approved_at timestamptz, notes text not null default '',
 check(effective_until is null or effective_until>=effective_from)
);
alter table private.business_profile add foreign key(shipping_tax_rule) references private.tax_rules;
create table private.policy_documents (
 id uuid primary key default gen_random_uuid(), slug text not null check(slug in ('privacy-policy','terms','shipping','returns','licence')),
 version integer not null check(version>0), title text not null, body text not null check(length(body) between 20 and 20000),
 approved boolean not null default false, approved_by uuid references auth.users, approved_at timestamptz,
 created_at timestamptz not null default now(), unique(slug,version)
);
create table private.variant_commercial (
 variant_id uuid primary key references public.variants on delete cascade, tax_rule_id uuid references private.tax_rules,
 price_approval text not null default 'pending' check(price_approval in ('pending','cost_verified','owner_approved')),
 approval_note text not null default '', reference_height_mm numeric(10,3) check(reference_height_mm>0),
 material_g numeric(12,3) check(material_g>0), machine_hours numeric(12,3) check(machine_hours>0),
 labour_minutes numeric(12,3) check(labour_minutes>=0), estimate_verified boolean not null default false,
 estimate_source text not null default '', cost_snapshot jsonb,
 package_weight_g numeric(12,3) check(package_weight_g>0), package_longest_mm numeric(12,3) check(package_longest_mm>0),
 manual_shipping boolean not null default true, rights_verified boolean not null default false,
 rights_basis text not null default '', licence_id uuid references private.policy_documents,
 licence_notes text not null default '', updated_at timestamptz not null default now()
);
-- Preserve the owner's existing fixed prices; do not claim their missing cost estimates are verified.
insert into private.variant_commercial(variant_id,price_approval,approval_note)
 select v.id,'owner_approved','Existing owner-approved fixed commercial price; cost allocation still requires review.'
 from public.variants v join public.products p on p.id=v.product_id
 where p.slug='mahalakshmi' and v.available and v.price_minor>0;
create table private.shipping_zones (
 id uuid primary key default gen_random_uuid(), name text not null unique, rate_minor integer check(rate_minor>0),
 price_inclusive boolean, approved boolean not null default false,
 max_weight_g numeric check(max_weight_g>0), max_longest_mm numeric check(max_longest_mm>0), max_quantity integer check(max_quantity>0),
 transit_min_days integer check(transit_min_days>=0), transit_max_days integer,
 evidence text not null default '', check(transit_max_days is null or transit_max_days>=transit_min_days)
);
insert into private.shipping_zones(name) values('Chennai / local'),('Rest of Tamil Nadu'),('South India outside Tamil Nadu'),('Rest of India'),('Remote / special service');
create table private.shipping_pins (
 pin text primary key check(pin ~ '^[1-9][0-9]{5}$'), state_code text not null check(state_code ~ '^[0-9]{2}$'),
 zone_id uuid references private.shipping_zones, serviceable boolean not null default false, approved boolean not null default false,
 evidence text not null check(length(trim(evidence))>0), checked_at timestamptz not null default now()
);
create table private.commercial_audit (
 id bigint generated always as identity primary key, actor_id uuid references auth.users,
 area text not null, record_id text, before_data jsonb, after_data jsonb, reason text not null,
 created_at timestamptz not null default now()
);
create function private.immutable_approved() returns trigger language plpgsql set search_path='' as $$
begin
 if old.approved then raise exception 'Approved version is immutable. Create a new version.';end if;
 return new;
end $$;
create trigger tax_version_immutable before update or delete on private.tax_rules for each row execute function private.immutable_approved();
create trigger policy_version_immutable before update or delete on private.policy_documents for each row execute function private.immutable_approved();
create function private.cost_price(p_estimate jsonb) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare c private.cost_parameters; grams numeric; hours numeric; minutes numeric; material bigint; machine bigint; labour bigint; total bigint;
begin
 select * into strict c from private.cost_parameters where singleton;
 grams:=(p_estimate->>'material_g')::numeric;hours:=(p_estimate->>'machine_hours')::numeric;minutes:=(p_estimate->>'labour_minutes')::numeric;
 if not c.approved or c.waste_bps is null or c.machine_minor_per_hour is null or c.labour_minor_per_hour is null
 or c.finishing_minor is null or c.packaging_minor is null or c.overhead_minor is null or c.other_minor is null
 or grams is null or grams<=0 or hours is null or hours<=0 or minutes is null or minutes<0 then
  raise exception 'Approved cost parameters and measured manufacturing estimates are required';end if;
 material:=ceil(grams*c.pla_minor_per_g*(10000+c.waste_bps)/10000);
 machine:=ceil(hours*c.machine_minor_per_hour);labour:=ceil(minutes*c.labour_minor_per_hour/60);
 total:=material+machine+labour+c.finishing_minor+c.packaging_minor+c.overhead_minor+c.other_minor;
 if total<=0 or total>60000000 then raise exception 'Allocated cost is outside the supported range';end if;
 return jsonb_build_object('material_minor',material,'machine_minor',machine,'labour_minor',labour,
 'finishing_minor',c.finishing_minor,'packaging_minor',c.packaging_minor,'overhead_minor',c.overhead_minor,'other_minor',c.other_minor,
 'allocated_cost_minor',total,'target_margin_bps',c.margin_bps,'target_pretax_minor',ceil(total::numeric*10000/(10000-c.margin_bps))::bigint,
 'provisional',not coalesce((p_estimate->>'estimate_verified')::boolean,false));
end $$;
create function private.tax_line(p_amount bigint,p_rule uuid,p_state text,p_description text,p_quantity integer default 1)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r private.tax_rules; b private.business_profile; taxable bigint; tax bigint; total bigint; intra boolean;
begin
 select * into strict b from private.business_profile where singleton;
 select * into r from private.tax_rules where id=p_rule and approved and effective_from<=current_date and (effective_until is null or effective_until>=current_date);
 if not found or not b.tax_approved or b.gstin is null or b.state_code is null or p_state !~ '^[0-9]{2}$' or p_state is null
 or p_amount is null or p_amount<0 or p_quantity<1 then raise exception 'Approved effective tax classification and verified place of supply are required';end if;
 if r.price_inclusive then taxable:=round(p_amount::numeric*10000/(10000+r.rate_bps));tax:=p_amount-taxable;total:=p_amount;
 else taxable:=p_amount;tax:=round(taxable::numeric*r.rate_bps/10000);total:=taxable+tax;end if;
 intra:=b.state_code=p_state;
 return jsonb_build_object('description',p_description,'quantity',p_quantity,'hsn_sac',r.hsn_sac,'tax_rule_id',r.id,
 'rate_bps',r.rate_bps,'price_inclusive',r.price_inclusive,'place_of_supply',p_state,'taxable_minor',taxable,
 'cgst_minor',case when intra then tax/2 else 0 end,'sgst_minor',case when intra then tax-tax/2 else 0 end,
 'igst_minor',case when intra then 0 else tax end,'tax_minor',tax,'total_minor',total);
end $$;
create function private.billing_check(p_billing jsonb) returns text language plpgsql stable security definer set search_path='' as $$
declare state text:=p_billing->>'state_code'; gst text:=upper(nullif(trim(p_billing->>'gstin'),''));
begin
 if jsonb_typeof(p_billing) is distinct from 'object' or length(trim(coalesce(p_billing->>'address','')))<5
 or length(trim(coalesce(p_billing->>'city','')))<2 or coalesce(p_billing->>'pin','') !~ '^[1-9][0-9]{5}$'
 or state is null or state !~ '^(0[1-9]|[12][0-9]|3[0-8])$' or coalesce(p_billing->>'country','IN')<>'IN' then
 raise exception 'Complete Indian billing address and state code are required';end if;
 if gst is not null and (gst !~ '^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$' or left(gst,2)<>state) then
 raise exception 'GSTIN and billing state do not match';end if;
 return state;
end $$;
create function public.commercial_cart(p_data jsonb) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare item jsonb; v record; c private.variant_commercial; zone private.shipping_zones; pin private.shipping_pins;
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
  qty:=(item->>'quantity')::integer;
  if qty is null or qty not between 1 and 100000 then raise exception 'Invalid quantity';end if;
  select a.*,p.name into v from public.variants a join public.products p on p.id=a.product_id
   where a.id=(item->>'variant_id')::uuid and a.available and a.price_minor>0 and p.status='published' and not p.sample;
  if not found then raise exception 'A selected edition is unavailable or unpriced';end if;
  select * into c from private.variant_commercial where variant_id=v.id;
  if not found or c.price_approval='pending' then raise exception 'Product price awaits commercial approval';end if;
  if v.format='stl' then
   if qty<>1 or not c.rights_verified or not exists(select 1 from private.policy_documents where id=c.licence_id and slug='licence' and approved)
   or not exists(select 1 from public.digital_assets where variant_id=v.id) then raise exception 'Digital rights, licence or private source files await approval';end if;
  else
   physical:=true;units:=units+qty;
   if c.manual_shipping or c.package_weight_g is null or c.package_longest_mm is null then raise exception 'This physical edition requires a reviewed shipping quotation';end if;
   if item ? 'height_mm' and ((item->>'height_mm')::numeric is distinct from c.reference_height_mm) then raise exception 'A changed height requires a slicer-reviewed quotation';end if;
   weight:=weight+c.package_weight_g*qty;longest:=greatest(longest,c.package_longest_mm);
  end if;
  line:=private.tax_line(v.price_minor::bigint*qty,c.tax_rule_id,state,v.name,qty)||jsonb_build_object('variant_id',v.id,'format',v.format,'unit_minor',v.price_minor,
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
create function public.commercial_public() returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('policies',coalesce((select jsonb_agg(jsonb_build_object('id',id,'slug',slug,'version',version,'title',title,'body',body))
 from (select distinct on(slug) * from private.policy_documents where approved order by slug,version desc) p),'[]'::jsonb),
 'licences',coalesce((select jsonb_agg(jsonb_build_object('variant_id',v.variant_id,'licence_id',v.licence_id,'rights_verified',v.rights_verified,'notes',v.licence_notes))
 from private.variant_commercial v join private.policy_documents p on p.id=v.licence_id and p.approved
 join public.variants a on a.id=v.variant_id join public.products b on b.id=a.product_id and b.status='published' where v.rights_verified),'[]'::jsonb),
 'contact',jsonb_build_object('name','Chroma3D','email','chromazen.zen@gmail.com','phone','+91 93429 72807','location','Chennai, Tamil Nadu'),
 'test_mode',not (select live_enabled from private.commerce_settings where singleton))
$$;
create function public.commercial_admin_read() returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('business',(select to_jsonb(b) from private.business_profile b where singleton),
 'costs',(select to_jsonb(c) from private.cost_parameters c where singleton),
 'tax_rules',coalesce((select jsonb_agg(to_jsonb(t) order by code) from private.tax_rules t),'[]'::jsonb),
 'zones',coalesce((select jsonb_agg(to_jsonb(z) order by name) from private.shipping_zones z),'[]'::jsonb),
 'pins',coalesce((select jsonb_agg(to_jsonb(p) order by pin) from private.shipping_pins p),'[]'::jsonb),
 'policies',coalesce((select jsonb_agg(to_jsonb(p) order by slug,version desc) from private.policy_documents p),'[]'::jsonb),
 'variants',coalesce((select jsonb_agg(to_jsonb(v)||jsonb_build_object('product_name',p.name,'format',a.format,'price_minor',a.price_minor,'available',a.available))
 from private.variant_commercial v join public.variants a on a.id=v.variant_id join public.products p on p.id=a.product_id),'[]'::jsonb),
 'catalogue',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'product_name',p.name,'format',a.format,'price_minor',a.price_minor,'available',a.available))
 from public.variants a join public.products p on p.id=a.product_id),'[]'::jsonb))
$$;
create function public.commercial_configure(p_area text,p_data jsonb,p_actor uuid,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
declare old_row jsonb; result jsonb; id uuid; v record; costs jsonb;
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) or length(trim(p_reason))<5 then raise exception 'Owner identity and an audit reason are required';end if;
 if p_area='business' then
  select to_jsonb(b) into old_row from private.business_profile b where singleton for update;
  if coalesce((p_data->>'invoice_approved')::boolean,false) and not coalesce((p_data->>'fiscal_requirements_reviewed')::boolean,false) then
   raise exception 'Accountant review including applicable invoice/e-invoice requirements is required';end if;
  update private.business_profile set legal_name=nullif(p_data->>'legal_name',''),constitution=nullif(p_data->>'constitution',''),
   gstin=nullif(upper(p_data->>'gstin'),''),address=p_data->'address',state_code=p_data->>'state_code',
   price_display=coalesce(p_data->>'price_display','inclusive'), shipping_tax_treatment=nullif(p_data->>'shipping_tax_treatment',''),
   shipping_tax_rule=nullif(p_data->>'shipping_tax_rule','')::uuid,tax_approved=coalesce((p_data->>'tax_approved')::boolean,false),
   invoice_approved=coalesce((p_data->>'invoice_approved')::boolean,false),fiscal_requirements_reviewed=coalesce((p_data->>'fiscal_requirements_reviewed')::boolean,false),updated_at=now()
  where singleton returning to_jsonb(business_profile.*) into result;
  if (result->>'tax_approved')::boolean and (coalesce(result->>'gstin','') !~ '^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$'
   or left(result->>'gstin',2) is distinct from result->>'state_code' or length(coalesce(result->>'legal_name',''))<2
   or jsonb_typeof(result->'address') is distinct from 'object') then raise exception 'Verified seller identity/address is required for tax approval';end if;
 elsif p_area='costs' then
  select to_jsonb(c) into old_row from private.cost_parameters c where singleton for update;
  update private.cost_parameters set waste_bps=(p_data->>'waste_bps')::integer,machine_minor_per_hour=(p_data->>'machine_minor_per_hour')::integer,
   labour_minor_per_hour=(p_data->>'labour_minor_per_hour')::integer,finishing_minor=(p_data->>'finishing_minor')::integer,
   packaging_minor=(p_data->>'packaging_minor')::integer,overhead_minor=(p_data->>'overhead_minor')::integer,other_minor=(p_data->>'other_minor')::integer,
   approved=coalesce((p_data->>'approved')::boolean,false) where singleton returning to_jsonb(cost_parameters.*) into result;
 elsif p_area='tax' then
  insert into private.tax_rules(code,category,hsn_sac,rate_bps,price_inclusive,place_basis,effective_from,effective_until,approved,approved_by,approved_at,notes)
  values(p_data->>'code',p_data->>'category',p_data->>'hsn_sac',(p_data->>'rate_bps')::integer,(p_data->>'price_inclusive')::boolean,
   p_data->>'place_basis',(p_data->>'effective_from')::date,nullif(p_data->>'effective_until','')::date,coalesce((p_data->>'approved')::boolean,false),
   p_actor,case when (p_data->>'approved')::boolean then now() end,coalesce(p_data->>'notes','')) returning to_jsonb(tax_rules.*) into result;
 elsif p_area='zone' then
  id:=nullif(p_data->>'id','')::uuid;select to_jsonb(z) into old_row from private.shipping_zones z where z.id=id for update;
  insert into private.shipping_zones(id,name,rate_minor,price_inclusive,approved,max_weight_g,max_longest_mm,max_quantity,transit_min_days,transit_max_days,evidence)
  values(coalesce(id,gen_random_uuid()),p_data->>'name',(p_data->>'rate_minor')::integer,(p_data->>'price_inclusive')::boolean,coalesce((p_data->>'approved')::boolean,false),
   (p_data->>'max_weight_g')::numeric,(p_data->>'max_longest_mm')::numeric,(p_data->>'max_quantity')::integer,
   (p_data->>'transit_min_days')::integer,(p_data->>'transit_max_days')::integer,coalesce(p_data->>'evidence',''))
  on conflict(id) do update set name=excluded.name,rate_minor=excluded.rate_minor,price_inclusive=excluded.price_inclusive,approved=excluded.approved,
   max_weight_g=excluded.max_weight_g,max_longest_mm=excluded.max_longest_mm,max_quantity=excluded.max_quantity,
   transit_min_days=excluded.transit_min_days,transit_max_days=excluded.transit_max_days,evidence=excluded.evidence returning to_jsonb(shipping_zones.*) into result;
  if (result->>'approved')::boolean and (length(trim(result->>'evidence'))<5 or result->>'rate_minor' is null or result->>'max_weight_g' is null
    or result->>'max_longest_mm' is null or result->>'max_quantity' is null or result->>'price_inclusive' is null) then raise exception 'Approve a documented rate and package limits first';end if;
 elsif p_area='pin' then
  if jsonb_array_length(p_data->'pins') not between 1 and 500 then raise exception 'Provide 1 to 500 explicit PIN records';end if;
  insert into private.shipping_pins(pin,state_code,zone_id,serviceable,approved,evidence)
  select x.pin,x.state_code,x.zone_id,x.serviceable,x.approved,x.evidence from jsonb_to_recordset(p_data->'pins') x(pin text,state_code text,zone_id uuid,serviceable boolean,approved boolean,evidence text)
  on conflict(pin) do update set state_code=excluded.state_code,zone_id=excluded.zone_id,serviceable=excluded.serviceable,approved=excluded.approved,evidence=excluded.evidence,checked_at=now();
  result:=jsonb_build_object('saved',jsonb_array_length(p_data->'pins'));
 elsif p_area='policy' then
  perform pg_advisory_xact_lock(hashtextextended('policy:'||(p_data->>'slug'),0));
  insert into private.policy_documents(slug,version,title,body,approved,approved_by,approved_at)
  values(p_data->>'slug',coalesce((select max(version)+1 from private.policy_documents where slug=p_data->>'slug'),1),p_data->>'title',p_data->>'body',
   coalesce((p_data->>'approved')::boolean,false),p_actor,case when (p_data->>'approved')::boolean then now() end) returning to_jsonb(policy_documents.*) into result;
 elsif p_area='variant' then
  id:=(p_data->>'variant_id')::uuid;select * into strict v from public.variants where variants.id=id for update;
  select to_jsonb(c) into old_row from private.variant_commercial c where variant_id=id;
  if p_data->>'price_approval'='cost_verified' then
   costs:=private.cost_price(p_data);
   if (costs->>'provisional')::boolean or length(trim(coalesce(p_data->>'estimate_source','')))<5 or (p_data->>'reference_height_mm')::numeric<=0 then
    raise exception 'Slicer-verified estimates, reference height and evidence are required';end if;
  end if;
  if p_data->>'price_approval'='owner_approved' and length(trim(coalesce(p_data->>'approval_note','')))<10 then raise exception 'Record the owner-approved fixed-price basis';end if;
  insert into private.variant_commercial(variant_id,tax_rule_id,price_approval,approval_note,reference_height_mm,material_g,machine_hours,labour_minutes,
    estimate_verified,estimate_source,cost_snapshot,package_weight_g,package_longest_mm,manual_shipping,rights_verified,rights_basis,licence_id,licence_notes)
  values(id,nullif(p_data->>'tax_rule_id','')::uuid,coalesce(p_data->>'price_approval','pending'),coalesce(p_data->>'approval_note',''),(p_data->>'reference_height_mm')::numeric,
    (p_data->>'material_g')::numeric,(p_data->>'machine_hours')::numeric,(p_data->>'labour_minutes')::numeric,coalesce((p_data->>'estimate_verified')::boolean,false),coalesce(p_data->>'estimate_source',''),costs,
    (p_data->>'package_weight_g')::numeric,(p_data->>'package_longest_mm')::numeric,coalesce((p_data->>'manual_shipping')::boolean,true),
    coalesce((p_data->>'rights_verified')::boolean,false),coalesce(p_data->>'rights_basis',''),nullif(p_data->>'licence_id','')::uuid,coalesce(p_data->>'licence_notes',''))
  on conflict(variant_id) do update set tax_rule_id=excluded.tax_rule_id,price_approval=excluded.price_approval,approval_note=excluded.approval_note,
   reference_height_mm=excluded.reference_height_mm,material_g=excluded.material_g,machine_hours=excluded.machine_hours,labour_minutes=excluded.labour_minutes,
   estimate_verified=excluded.estimate_verified,estimate_source=excluded.estimate_source,cost_snapshot=excluded.cost_snapshot,package_weight_g=excluded.package_weight_g,
   package_longest_mm=excluded.package_longest_mm,manual_shipping=excluded.manual_shipping,rights_verified=excluded.rights_verified,
   rights_basis=excluded.rights_basis,licence_id=excluded.licence_id,licence_notes=excluded.licence_notes,updated_at=now() returning to_jsonb(variant_commercial.*) into result;
  if (result->>'rights_verified')::boolean and length(trim(result->>'rights_basis'))<10 then raise exception 'Record product-specific underlying rights before licensing';end if;
 else raise exception 'Unknown configuration area';end if;
 insert into private.commercial_audit(actor_id,area,record_id,before_data,after_data,reason) values(p_actor,p_area,coalesce(result->>'id',result->>'variant_id'),old_row,result,p_reason);
 return result;
end $$;
do $$ declare t text; f record;begin
 foreach t in array array['business_profile','cost_parameters','tax_rules','policy_documents','variant_commercial','shipping_zones','shipping_pins','commercial_audit'] loop
  execute format('alter table private.%I enable row level security',t);
  execute format('revoke all on private.%I from public,anon,authenticated',t);
 end loop;
 for f in select p.oid::regprocedure as identity,n.nspname as s from pg_proc p join pg_namespace n on n.oid=p.pronamespace where
 (n.nspname='private' and p.proname in ('immutable_approved','cost_price','tax_line','billing_check')) or
 (n.nspname='public' and p.proname in ('commercial_cart','commercial_public','commercial_admin_read','commercial_configure')) loop
  execute format('revoke all on function %s from public,anon,authenticated',f.identity);
  if f.s='public' then execute format('grant execute on function %s to service_role',f.identity);end if;
 end loop;
end $$;
