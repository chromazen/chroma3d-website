-- Imported estimates must identify the actual source bytes, not just a product name.
alter function public.commercial_configure(text,jsonb,uuid,text) rename to commercial_configure_premium;
create function public.commercial_configure(p_area text,p_data jsonb,p_actor uuid,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
declare manifest jsonb;submitted jsonb;result jsonb;source jsonb;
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
 end if;
 result:=public.commercial_configure_premium(p_area,p_data,p_actor,p_reason);
 if p_area='pricing_profile' and result->'source_manifest' is distinct from manifest then raise exception 'Model sources changed during import. Revalidate the slicing estimates';end if;
 return result;
end $$;
revoke all on function public.commercial_configure(text,jsonb,uuid,text),public.commercial_configure_premium(text,jsonb,uuid,text) from public,anon,authenticated;
grant execute on function public.commercial_configure(text,jsonb,uuid,text),public.commercial_configure_premium(text,jsonb,uuid,text) to service_role;
