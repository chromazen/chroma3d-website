-- Re-runnable proposed configuration for the dedicated development project.
-- No approval flags, actual edition prices, availability, profiles or live settings are changed.
begin;
select pg_advisory_xact_lock(hashtextextended('chroma-phase6-commercial-20261208',0));
do $config$
declare actor uuid; before_state jsonb; after_state jsonb; v record; data jsonb; defaults jsonb; z record;
begin
 select user_id into strict actor from private.admin_members;
 before_state:=jsonb_build_object('prices',(select jsonb_agg(jsonb_build_array(id,price_minor,available) order by id) from public.variants),
 'gates',public.commercial_readiness()-'unpriced_editions'-'unreviewed_licences'-'publishing');
 defaults:='{"status":"proposed","production_approved":false,"source":"Owner business decisions dated 2026-12-08","equipment":"Bambu Lab X1 Carbon Combo with AMS; one printer",
 "pla_minor_per_g":100,"electricity":"excluded_by_owner","machine_depreciation_minor_per_hour":2579,"machine_maintenance_minor_per_hour":421,
 "labour_minor_per_hour":15000,"finishing_minor_per_hour":15000,"packaging_minor":{"standard":7500,"large":10000,"set":15000},
 "overhead_minor_per_order":5000,"contingency_bps":1000,"target_margin_bps":4000,"gateway_fee_bps":200,"gateway_fee_gst_bps":1800,
 "gateway_fee_verified":false,"international":false,"cod":false,"free_shipping":false,"discounts":false,
 "pricing_reconciliation":"Owner confirmed: retain Phase 4 premium 80–100% markup. The 40% minimum contribution threshold reviews variable expenses separately and never changes prices or activates quotations.",
 "contribution_threshold_bps":4000,"contribution_cost_classification_status":"proposed; actual variable expenses require review",
 "standard_print_dispatch_business_days":[3,7],"complex_print_dispatch_business_days":[7,14],"grievance_officer":"pending owner designation"}';
 if (select planning_defaults='{}' from private.commerce_settings where singleton) then
  perform public.commercial_configure('planning_defaults',defaults,actor,'Record owner-supplied proposed operating defaults; no production approval');
 end if;
 for v in select a.id,a.format,p.slug from public.variants a join public.products p on p.id=a.product_id
 where p.slug in ('mahalakshmi','bhuvaneshwari','ram-darbar','lakshmi-narasimha','venkateshwara') loop
  insert into private.variant_commercial(variant_id) values(v.id) on conflict do nothing;
  data:=jsonb_build_object('source','Owner business decisions 2026-12-08','price_status',case when v.slug='mahalakshmi' then 'confirmed_existing' else 'proposed' end,
   'proposed_price_minor',case v.slug when 'mahalakshmi' then case v.format when 'print' then 219900 else 59900 end
    when 'bhuvaneshwari' then case v.format when 'print' then 249900 else 69900 end
    when 'ram-darbar' then case v.format when 'print' then 499900 else 129900 end
    when 'lakshmi-narasimha' then case v.format when 'print' then 299900 else 89900 end
    else case v.format when 'print' then 279900 else 79900 end end,
   'physical_sales_intended',true,'digital_sales_intended',true,'creator','Chroma3D owner-reported image-to-3D generation and refinement',
   'reference_provenance',null,'generation_platform',null,'subscription_tier',null,'generation_date',null,'terms_evidence',null,
   'attribution',null,'third_party_restrictions',null,'physical_rights_approved',false,'digital_rights_approved',false,'commercial_approved',false,
   'rights_status','pending_evidence','source_licence_precedence',true);
  if v.format='print' then
   data:=data||jsonb_build_object('target_height_mm',case v.slug when 'ram-darbar' then 220 when 'venkateshwara' then 220 when 'mahalakshmi' then null else 180 end,
    'height_status',case v.slug when 'ram-darbar' then 'owner_confirmed_tallest_figure' when 'mahalakshmi' then 'existing_verified_height_not_found' else 'proposed_target' end,
    'mesh_validation',case when v.slug in ('lakshmi-narasimha','venkateshwara') then 'owner_confirmed_complete' else 'not_established_by_this_configuration' end,
    'physical_validation',case when v.slug in ('lakshmi-narasimha','venkateshwara') then 'owner_confirmed_complete_2026-12-08' else 'existing_evidence_required' end,
    'slicer_status','pending_verified_export','packaging',case when v.slug='ram-darbar' then 'set' when v.slug='venkateshwara' then 'large' else 'standard' end,
    'dispatch_business_days',case when v.slug='ram-darbar' then '[7,10]'::jsonb when v.slug in ('lakshmi-narasimha','venkateshwara') then '[5,7]'::jsonb else '[3,5]'::jsonb end,
    'finish','Cleaned, unpainted PLA; FDM layer lines and normal support-removal marks may be visible. Significant defects are not normal process variation.',
    'product_weight_g',null,'packaging_weight_g',null,'packed_length_cm',null,'packed_width_cm',null,'packed_height_cm',null);
   if v.slug='ram-darbar' then data:=data||'{"historical_slice":{"material_g":451.04,"hours":41.1166666667,"parts":4,"plate_count":1,"verified":false,"status":"owner-reported, export not verified"},
    "slicer_evidence_note":"Existing Full Set 3MF SHA256 6eb3a38543e180991ea0e75e685c08fb6b37905494aaf8786c89792b4d35255d has an empty slice_info (header only), two plate previews, and plate_2 identifies Anjaneya. It does not substantiate the reported exact one-plate totals. Retain as unverified; request the matching sliced export."}';end if;
  end if;
  -- Do not overwrite later administrative edits when this script is rerun.
  if (select release_review='{}' from private.variant_commercial where variant_id=v.id) then
   update private.variant_commercial set release_review=data where variant_id=v.id;
   insert into private.commercial_audit(actor_id,area,record_id,after_data,reason)
    values(actor,'release_review',v.id::text,data,'Record proposed prices, independent validation and pending rights evidence');
  end if;
 end loop;
 insert into private.tax_rules(code,category,hsn_sac,rate_bps,price_inclusive,place_basis,effective_from,approved,notes)
 values('P6-PROPOSED-PLA-20261208','physical','392640',1800,true,'goods_delivery','2026-12-08',false,'Provisional owner working assumption. Accountant approval, place of supply and shipping allocation remain pending.'),
 ('P6-PROPOSED-STL-20261208','digital','998439',1800,true,'recipient_address','2026-12-08',false,'Candidate classification only; accountant approval pending. No physical shipping.')
 on conflict(code) do nothing;
 -- No fabricated product-dependent printing HSN, job-work treatment, or new design-consulting offering.
 for z in select * from (values
 ('Chennai / local','[8900,12900,16900]'::jsonb),('Rest of Tamil Nadu','[14900,23900,31900]'::jsonb),
 ('Verified regional / metro destinations','[19900,32900,45900]'::jsonb),('Rest of India','[20900,41900,57900]'::jsonb)
 ) as x(name,rates) loop
  insert into private.shipping_zones(name) values(z.name) on conflict(name) do nothing;
  update private.shipping_zones set parcel_bands=jsonb_build_array(
   jsonb_build_object('up_to_g',1000,'rate_minor',z.rates->0),jsonb_build_object('up_to_g',2000,'rate_minor',z.rates->1),jsonb_build_object('up_to_g',3000,'rate_minor',z.rates->2)),
   parcel_limits='{"length_cm":40,"width_cm":30,"height_cm":30,"volumetric_divisor":5000,"courier_verified":false,"rounding":"pending verification","provider":"India Post Speed Post Parcel (proposed)"}',
   rate_minor=(z.rates->>0)::integer,price_inclusive=true,max_weight_g=3000,max_longest_mm=400,max_quantity=1,
   evidence='Proposed Chroma3D customer charges, NOT verified courier tariffs. No PIN coverage approved.'
   where name=z.name and not approved and parcel_bands is null;
 end loop;
 -- Do not create any real PIN coverage from a state or six-digit format alone.
 after_state:=jsonb_build_object('prices',(select jsonb_agg(jsonb_build_array(id,price_minor,available) order by id) from public.variants),
 'gates',public.commercial_readiness()-'unpriced_editions'-'unreviewed_licences'-'publishing');
 if before_state is distinct from after_state then raise exception 'Configuration changed an existing price, availability or approval gate';end if;
end $config$;
commit;
