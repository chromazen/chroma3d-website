-- Imported estimates must identify the actual source bytes, not just a product name.
create or replace function public.commercial_configure(p_area text,p_data jsonb,p_actor uuid,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
declare manifest jsonb;submitted jsonb;result jsonb;source jsonb;v public.variants;p private.manufacturing_profiles;cost jsonb;tax private.tax_rules;unit bigint;
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) then raise exception 'Owner required';end if;
 if p_area='pricing_profile' then
  manifest:=private.model_manifest((p_data->>'variant_id')::uuid);submitted:=p_data->'source_manifest';
  if jsonb_typeof(submitted) is distinct from 'array' or jsonb_array_length(submitted)<>jsonb_array_length(manifest)
   or p_data->>'material' is distinct from 'PLA' or length(trim(coalesce(p_data->>'orientation','')))<3 then raise exception 'Identify original-file hashes, PLA and the reviewed print orientation';end if;
  for source in select * from jsonb_array_elements(manifest) loop
   if not submitted @> jsonb_build_array(jsonb_build_object('name',source->>'name','sha256',source->>'sha256')) then raise exception 'Imported calibration source hashes do not match this model revision';end if;
  end loop;
  p_data:=p_data||jsonb_build_object('supports','Orientation: '||(p_data->>'orientation')||'; Supports: '||coalesce(p_data->>'supports',''));
 elsif p_area='pricing_activate' then
  select * into strict v from public.variants where id=(p_data->>'variant_id')::uuid for update;
  select x.* into strict p from private.manufacturing_profiles x join private.variant_commercial c on c.active_profile_id=x.id where c.variant_id=v.id;
  cost:=private.height_cost(v.id,private.height_estimate(v.id,p.reference_height_mm));
  select t.* into tax from private.variant_commercial c join private.tax_rules t on t.id=c.tax_rule_id where c.variant_id=v.id;
  unit:=(cost->>'target_pretax_minor')::bigint;if tax.price_inclusive then unit:=unit+round(unit::numeric*tax.rate_bps/10000);end if;
  if v.price_minor>0 and v.price_minor<>unit and not coalesce((p_data->>'apply_reference_price')::boolean,false) then
   raise exception 'The reference price would change. Explicitly approve replacement or save a reviewed matching curated price first';
  end if;
 end if;
 result:=public.commercial_configure_premium(p_area,p_data,p_actor,p_reason);
 if p_area='pricing_profile' and result->'source_manifest' is distinct from manifest then raise exception 'Model sources changed during import. Revalidate the slicing estimates';end if;
 return result;
end $$;
