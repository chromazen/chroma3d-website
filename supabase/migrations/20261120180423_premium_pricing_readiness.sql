create or replace function public.pricing_admin_read() returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('costs',(select to_jsonb(c) from private.cost_parameters c),
 'products',(select coalesce(jsonb_agg(coalesce(to_jsonb(c),'{}'::jsonb)||jsonb_build_object('variant_id',v.id,'name',p.name,'available',v.available,'price_minor',v.price_minor,
 'state',private.height_readiness(v.id),'sources',private.model_manifest(v.id))),'[]') from public.variants v join public.products p on p.id=v.product_id left join private.variant_commercial c on c.variant_id=v.id where v.format='print'),
 'profiles',(select coalesce(jsonb_agg(to_jsonb(p)||jsonb_build_object('anchors',(select coalesce(jsonb_agg(to_jsonb(a) order by height_mm),'[]') from private.slicer_calibrations a where a.profile_id=p.id))),'[]') from private.manufacturing_profiles p))
$$;
create or replace function private.height_readiness(p_variant uuid) returns text language sql stable security definer set search_path='' as $$
 select case when v.variant_id is null then 'incomplete' when p.id is null or not p.approved then 'awaiting_slicing'
 when p.source_signature<>private.model_signature(p_variant) then 'requires_revalidation'
 when not c.approved or not v.artwork_approved then 'awaiting_cost_approval'
 when v.development_minor is null or v.expected_sales is null or v.artistic_minor is null or v.rights_minor is null or v.customization_minor is null
 or length(trim(v.artwork_note))<10 then 'incomplete'
 when v.override_pretax_minor is not null and (v.override_cost_revision is distinct from c.revision or v.override_profile_id is distinct from v.active_profile_id) then 'requires_revalidation'
 when v.height_pricing_enabled and a.available and exists(select 1 from private.business_profile where tax_approved)
 and exists(select 1 from private.tax_rules t where t.id=v.tax_rule_id and t.category='physical' and t.approved and t.effective_from<=current_date and (t.effective_until is null or t.effective_until>=current_date)) then 'approved_for_sale'
 else 'ready_for_pricing' end
 from public.variants a left join private.variant_commercial v on v.variant_id=a.id left join private.manufacturing_profiles p on p.id=v.active_profile_id
 cross join private.cost_parameters c where a.id=p_variant
$$;
insert into private.variant_commercial(variant_id,historical_reference)
select v.id,'{"height_mm":220,"material_g":451,"hours":41,"layer_mm":0.12,"parts":4,"infill":null,"verified":false,"note":"Historical approximate entire-set slice. Infill unverified. Not an approved calibration or selling price."}'::jsonb
from public.variants v join public.products p on p.id=v.product_id where v.format='print' and p.slug='ram-darbar'
on conflict(variant_id) do nothing;
