// Generate reviewable SQL only. No network, credentials, emails or payment calls.
import {readFile,writeFile} from 'node:fs/promises';
import {pathToFileURL} from 'node:url';
const slugs=['mahalakshmi','bhuvaneshwari','ram-darbar','lakshmi-narasimha','venkateshwara'];
const q=value=>"'"+JSON.stringify(value).replaceAll("'","''")+"'::jsonb";
export function buildLaunchEvidenceSql(evidence){
 for(const slug of slugs){
  const e=evidence[slug];
  if(!e||!/^[a-f0-9]{64}$/.test(e.sha256)||!Array.isArray(e.saved_geometry))throw Error('Missing inspected source: '+slug);
  const s=e.generated_slice;
  if(s?.status==='native_slice_verified_not_physically_measured'){
   if(s.source_sha256!==e.sha256||!s.objects?.length||s.objects.some(o=>o.minimum_z_mm<-.001)
    ||![s.whole_unit_material_g,s.whole_unit_seconds].every(n=>Number.isFinite(n)&&n>0))throw Error('Invalid slice binding: '+slug);
  }
 }
 const enriched=structuredClone(evidence);
 for(const slug of slugs){
  const e=enriched[slug],s=e.generated_slice;
  const shapes=s?.status==='native_slice_verified_not_physically_measured'?s.objects:e.saved_geometry;
  e.packaging_proposal={status:'unverified_geometry_proposal',clearance_per_side_mm:20,
   measured_product_weight_g:null,measured_packaging_weight_g:null,combined_outer_box_verified:false,
   envelopes:shapes.map(o=>{const [length_cm,width_cm,height_cm]=o.dimensions_mm.map(n=>Math.ceil((n+40)/10));
    return {part:o.name||'Saved size '+o.object_id,length_cm,width_cm,height_cm,
     provisional_volumetric_g:Math.ceil(length_cm*width_cm*height_cm/5000*1000)};}),
   note:'Illustrative 20 mm clearance per side, not a tested box or measured packed weight. 5000 divisor remains provisional. Multi-figure outer packing needs manual review.'};
 }
 return `begin;
select pg_advisory_xact_lock(hashtextextended('chroma-launch-evidence-20261209',0));
do $launch$
declare actor uuid; item record; e jsonb; all_evidence jsonb:=${q(enriched)}; d jsonb; r jsonb; pol record; next_version integer;
 baseline jsonb; after_state jsonb; price_state jsonb; ref constant text:='owner-launch-readiness-20261209-v1'; note constant text:='Owner-approved launch direction; independently recovered evidence; no production activation';
begin
 select a.user_id into strict actor from private.admin_members a join auth.users u on u.id=a.user_id where lower(u.email)='chromazen.zen@gmail.com' and u.email_confirmed_at is not null;
 if (select count(*) from private.admin_members)<>1 or not exists(select 1 from private.business_profile where trade_name='Chroma3D')
 or not exists(select 1 from private.commerce_settings where singleton and not live_enabled and email_test_mode)
 or exists(select 1 from private.variant_commercial c join public.variants v on v.id=c.variant_id join public.products p on p.id=v.product_id where c.rights_verified and p.slug in ('mahalakshmi','bhuvaneshwari','ram-darbar','lakshmi-narasimha','venkateshwara'))
 or exists(select 1 from private.business_profile where tax_approved or invoice_approved)
 or exists(select 1 from private.cost_parameters where approved)
 or (public.commercial_readiness()->>'shipping_ready')::boolean
 or (public.commercial_readiness()->>'policies_approved')::boolean then raise exception 'Dedicated Chroma3D Test/closed-evidence baseline required';end if;
 if exists(select 1 from private.commercial_audit where area='launch_evidence' and record_id=ref) then return;end if;
 if exists(select 1 from private.cost_parameters where singleton and
  ((machine_minor_per_hour is not null and machine_minor_per_hour<>2579)
   or (maintenance_minor_per_hour is not null and maintenance_minor_per_hour<>421)
   or (consumables_minor_per_hour is not null and consumables_minor_per_hour<>0)
   or (labour_minor_per_hour is not null and labour_minor_per_hour<>15000)
   or (packaging_minor is not null and packaging_minor<>7500)
   or (overhead_minor is not null and overhead_minor<>5000))) then raise exception 'Existing cost inputs differ from the approved baseline; reconcile instead of overwrite';end if;
 if (select count(*) from public.variants v join public.products p on p.id=v.product_id where p.slug in ('mahalakshmi','bhuvaneshwari','ram-darbar','lakshmi-narasimha','venkateshwara'))<>10 then raise exception 'Expected ten owner catalogue editions';end if;
 select jsonb_agg(to_jsonb(v) order by v.id) into price_state from public.variants v;
 baseline:=public.commercial_readiness()-'publishing'-'owner_evidence';
 select planning_defaults into d from private.commerce_settings where singleton;
 d:=d||jsonb_build_object('owner_proposal_approved',true,'cost_assumptions_owner_approved',true,'policy_direction_owner_approved',true,
 'shipping_charges_owner_approved',true,'owner_gst_rate_bps',1800,'manufacturing_allocation','owner_order_v1',
 'launch_evidence',jsonb_build_object('reviewed_on','2026-12-09','courier_tariff_source_verified',true,
 'courier_tariff_source','https://www.indiapost.gov.in/mail%26Parcel/mailproducts/domesticservices/speedpostparceldomestic',
 'courier_tariff_effective','2026-08-01','courier_divisor_rounding_verified',false,'serviceable_pins_verified',false,
 'retail_at_1_2_3kg_caps_ex_gst_minor',jsonb_build_object('local',jsonb_build_array(4800,8700,11600),'within_state',jsonb_build_array(10100,17800,24300),'zone_metro',jsonb_build_array(13700,25400,35500),'other_states',jsonb_build_array(14300,31900,45000)),
 'provider_limits',jsonb_build_object('gross_weight_g',35000,'length_mm',1500,'length_plus_girth_mm',3000),
 'merchant_fee_verified',false,'merchant_fee_note','Merchant dashboard requires a private login; account-specific tariff and refund conditions were not available.',
 'licensing_source','https://makerworld.com/en/faq#MakerLab',
 'rights_status','Saved MakerLab metadata recovered; actual generator/provider, generation account and date, source-image rights and applicable terms remain unverified.',
 'accountant_review','PHASE6-ACCOUNTANT-REVIEW.md','production_approved',false));
 if jsonb_typeof(d->'grievance_officer') is distinct from 'object' then
  d:=jsonb_set(d,'{grievance_officer}','{"status":"pending_designation","name":null,"email":null,"phone":null,"designation_reference":null}');
 end if;
 perform public.commercial_configure('planning_defaults',d,actor,note);
 -- Import the approved rates that have an unambiguous existing unit/basis.
 -- Combined maintenance/consumables uses one bucket; it is never added twice.
 update private.cost_parameters set machine_minor_per_hour=2579,maintenance_minor_per_hour=421,consumables_minor_per_hour=0,
 labour_minor_per_hour=15000,packaging_minor=7500,overhead_minor=5000,waste_bps=0,failure_bps=1000,
 allowance_note='Owner-approved 10% material and machine contingency only; sliced support/purge is already in grams. No additional material-waste percentage.',
 allocation_note='Owner-approved assumptions: depreciation INR25.79/h plus combined maintenance/consumables INR4.21/h, active labour INR150/h, standard packaging INR75/item, overhead INR50/job. Large/set packaging remains product-specific planning. Preparation/finishing timings and merchant terms remain unverified; production cost approval stays closed.'
 where singleton;
 for item in select v.id,v.format,p.slug,c.release_review from public.variants v join public.products p on p.id=v.product_id join private.variant_commercial c on c.variant_id=v.id
  where p.slug in ('mahalakshmi','bhuvaneshwari','ram-darbar','lakshmi-narasimha','venkateshwara') loop
  e:=all_evidence->item.slug;
  r:=jsonb_build_object('variant_id',item.id,'owner_proposal_approved',true,'owner_approval_reference',ref,
   'generation_platform','MakerWorld / MakerLab tag in saved 3MF; actual generation provider not independently verified',
   'rights_evidence_note','The saved project reports MakerLab Image to 3D. Current official FAQ allows most tools but excludes provider-specific generators. Empty embedded licence is not resale permission. Engine, generation/account evidence, applicable terms and reference-image rights are still needed.');
  if item.format='print' then
   r:=r||jsonb_build_object('packaging_proposal',e->'packaging_proposal','manufacturing_evidence',jsonb_build_object('source_asset',e->'asset','sha256',e->'sha256','saved_geometry',e->'saved_geometry','settings',e->'settings','provenance',e->'provenance','generated_slice',e->'generated_slice',
    'summary',case when item.slug='mahalakshmi' then 'Saved project contains both 175 mm and 100 mm units; confirm the actual offered production size before binding an estimate'
     when e#>>'{generated_slice,status}'='native_slice_verified_not_physically_measured' then 'Grounded native slice at approved target, saved X1C settings, whole-unit totals; labour and packed measurements remain pending'
     else 'Saved geometry/settings recovered; native slice still requires review' end));
   if e#>>'{generated_slice,status}'='native_slice_verified_not_physically_measured' and item.slug<>'mahalakshmi' then
    r:=r||jsonb_build_object('slicer_status','native_slice_verified_at_target','height_status','native_target_geometry_verified_not_physically_measured');
    update private.variant_commercial set reference_height_mm=coalesce(reference_height_mm,(select max((o->'dimensions_mm'->>2)::numeric) from jsonb_array_elements(e#>'{generated_slice,objects}') o)),
     material_g=coalesce(material_g,(e#>>'{generated_slice,whole_unit_material_g}')::numeric),machine_hours=coalesce(machine_hours,(e#>>'{generated_slice,whole_unit_seconds}')::numeric/3600),
     estimate_source=case when estimate_source is null or estimate_source='' then 'Native Bambu Studio slice; source/export hashes and scope in release review. Not physical weight or measured labour.' else estimate_source end
    where variant_id=item.id
     and (reference_height_mm is null or abs(reference_height_mm-(select max((o->'dimensions_mm'->>2)::numeric) from jsonb_array_elements(e#>'{generated_slice,objects}') o))<0.01)
     and (material_g is null or abs(material_g-(e#>>'{generated_slice,whole_unit_material_g}')::numeric)<0.001)
     and (machine_hours is null or abs(machine_hours-(e#>>'{generated_slice,whole_unit_seconds}')::numeric/3600)<0.001);
   end if;
  end if;
  perform public.commercial_configure('release_review',r,actor,note);
 end loop;
 -- Verify the published retail base tariffs, not fabricated local PIN coverage.
 update private.shipping_zones set evidence=coalesce(evidence,'')||E'\nPublished India Post retail base tariff verified 9 December 2026, effective 1 August 2026. Source: https://www.indiapost.gov.in/mail%26Parcel/mailproducts/domesticservices/speedpostparceldomestic . GST is additional. Chroma3D customer charges are separate. Divisor/rounding, exact serviceable PINs and optional charges still require verification.'
 where parcel_bands is not null and name in ('Chennai / local','Rest of Tamil Nadu','Verified regional / metro destinations','Rest of India');
 for pol in select distinct on (slug) * from private.policy_documents where slug in ('terms','privacy-policy','shipping','returns','licence') order by slug,version desc loop
  select coalesce(max(version),0)+1 into next_version from private.policy_documents where slug=pol.slug;
  insert into private.policy_documents(slug,version,title,body,approved)
  values(pol.slug,next_version,replace(replace(pol.title,'owner review','approved direction / publication'),'rights and owner review','rights review / publication'),
   replace(replace(replace(replace(pol.body,'Formal grievance officer designation and owner approval remain pending.','Policy direction is owner-approved. Formal grievance-officer designation and publication remain pending.'),
   'This draft is pending owner/courier approval.','Customer shipping charges and policy direction are owner-approved. Courier coverage and production publication remain pending.'),
   'remains pending owner/legal review','has owner-approved direction; upstream rights, legal assessment and production publication remain separate'),
   'Grievance officer designation is pending; do not imply that this draft has legal or accountant approval.','Grievance officer designation is pending. Operating direction is owner-approved; no professional legal or accountant certification is claimed.')
   ||case when pol.slug='privacy-policy' then E'\n\nGuest receipts permit access for 90 days from issuance; access expiry does not delete underlying submissions, orders or files. Verified recovery replaces the credential and invalidates the previous one. Revocation prevents further protected operations; previously issued short-lived file links may remain usable until expiry. Account sessions and persistent carts use browser storage. Contact the business to request access, correction or deletion; requests are reviewed against identity, legal retention and financial-record obligations. No automatic deletion deadline or completed legal certification is promised. Supabase supplies authentication/private storage, Vercel hosts the website, Razorpay handles payment processing and Gmail delivers authorized emails.' else '' end,
   false);
 end loop;
 after_state:=public.commercial_readiness()-'publishing'-'owner_evidence';
 if baseline is distinct from after_state or price_state is distinct from (select jsonb_agg(to_jsonb(v) order by v.id) from public.variants v) then raise exception 'Evidence import changed edition prices, availability or a release gate';end if;
 insert into private.commercial_audit(actor_id,area,record_id,before_data,after_data,reason)
 values(actor,'launch_evidence',ref,baseline,jsonb_build_object('gates',after_state,'native_evidence',all_evidence,'owner_approved_rates_applied',true,'policies_published',false),note);
end $launch$;
commit;\n`;
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
 if(!process.argv[2])throw Error('Supply a private SQL output path; this command does not execute SQL.');
 const evidence=JSON.parse(await readFile(new URL('../supabase/tests/phase6-manufacturing-evidence.json',import.meta.url),'utf8'));
 await writeFile(process.argv[2],buildLaunchEvidenceSql(evidence));console.log('Reviewable launch-evidence SQL generated; no hosted operation performed.');
}
