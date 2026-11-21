create or replace function private.pricing_number(t text,lo numeric,hi numeric) returns numeric language plpgsql immutable set search_path='' as $$
declare n numeric;begin
 if t is null then return null;end if;
 if t !~ '^[0-9]{1,12}([.][0-9]{1,30})?$' then raise exception 'A finite non-negative decimal is required';end if;
 n:=t::numeric;if n<lo or n>hi then raise exception 'Numeric value is outside its approved limits';end if;return n;
end $$;
create or replace function private.validate_slice(p private.manufacturing_profiles,a jsonb) returns void language plpgsql set search_path='' as $$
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
   or w<round((ref->>'width_mm')::numeric*scale,3) or d<round((ref->>'depth_mm')::numeric*scale,3) or (part->>'h')::numeric<round((ref->>'height_mm')::numeric*scale,3) then raise exception 'Scaled figures/support envelopes do not fit the approved build volume';end if;
  for other in select * from jsonb_array_elements(layout) where value->>'part'<>part->>'part' and (value->>'plate')::integer=plate loop
   if x<(other->>'x')::numeric+(other->>'w')::numeric and x+w>(other->>'x')::numeric
    and y<(other->>'y')::numeric+(other->>'d')::numeric and y+d>(other->>'y')::numeric then raise exception 'Plate envelopes overlap; review the arrangement';end if;
  end loop;
 end loop;
end $$;

create function public.pricing_preview(p_variant uuid,p_height text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare e jsonb;begin e:=private.height_estimate(p_variant,private.pricing_number(p_height,1,2000));return jsonb_build_object('estimate',e,'cost',private.height_cost(p_variant,e));end $$;
revoke all on function public.pricing_preview(uuid,text) from public,anon,authenticated;
grant execute on function public.pricing_preview(uuid,text) to service_role;
