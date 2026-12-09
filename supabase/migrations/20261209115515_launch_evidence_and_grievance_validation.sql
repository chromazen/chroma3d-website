-- Keep formal designation separate from ownership, planning and publication.
-- Existing service-only configuration RPC retains administrator/audit checks.
alter function public.commercial_configure(text,jsonb,uuid,text) rename to commercial_configure_before_grievance;
create function public.commercial_configure(p_area text,p_data jsonb,p_actor uuid,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare g jsonb; k text;
begin
 if p_area='planning_defaults' and p_data ? 'grievance_officer' then
  g:=p_data->'grievance_officer';
  if g='"pending owner designation"'::jsonb then
   g:='{"status":"pending_designation","name":null,"email":null,"phone":null,"designation_reference":null}'::jsonb;
   p_data:=jsonb_set(p_data,'{grievance_officer}',g);
  end if;
  if jsonb_typeof(g) is distinct from 'object' or coalesce(g->>'status','') not in ('pending_designation','designated') then
   raise exception 'Grievance configuration requires an explicit designation status';
  end if;
  foreach k in array array['name','email','phone','designation_reference'] loop
   if g->k is not null and g->k<>'null'::jsonb and jsonb_typeof(g->k)<>'string' then
    raise exception 'Grievance contact fields must be text';
   end if;
  end loop;
  if length(coalesce(g->>'name',''))>160 or length(coalesce(g->>'email',''))>254
   or length(coalesce(g->>'phone',''))>40 or length(coalesce(g->>'designation_reference',''))>2000 then
   raise exception 'Grievance contact or evidence is too long';
  end if;
  if g->>'status'='designated' and (length(trim(coalesce(g->>'name','')))<2
   or coalesce(g->>'email','') !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
   or length(trim(coalesce(g->>'designation_reference','')))<10) then
   raise exception 'Formal grievance designation needs a name, contact email and designation evidence';
  end if;
 end if;
 return public.commercial_configure_before_grievance(p_area,p_data,p_actor,p_reason);
end $$;
revoke all on function public.commercial_configure(text,jsonb,uuid,text),public.commercial_configure_before_grievance(text,jsonb,uuid,text) from public,anon,authenticated;
grant execute on function public.commercial_configure(text,jsonb,uuid,text) to service_role;

-- Preserve the premium engine and all its existing validation. The explicit
-- owner policy allocates one overhead per job and contingency only to material
-- and machine costs. No stored retail price is recalculated by this function.
alter function private.cost_price(jsonb) rename to cost_price_before_owner_allocation;
create function private.cost_price(p_estimate jsonb) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare r jsonb; parts jsonb; c private.cost_parameters; overhead numeric; contingency numeric; direct numeric; markup integer;
begin
 r:=private.cost_price_before_owner_allocation(p_estimate);
 if not exists(select 1 from private.commerce_settings where singleton
  and planning_defaults->>'manufacturing_allocation'='owner_order_v1'
  and planning_defaults->>'owner_proposal_approved'='true') then return r;end if;
 select * into strict c from private.cost_parameters where singleton;
 parts:=r->'components';overhead:=c.overhead_minor;
 contingency:=ceil(((parts->>'material')::numeric+(parts->>'depreciation')::numeric
  +(parts->>'maintenance')::numeric+(parts->>'consumables')::numeric)*c.failure_bps/10000);
 direct:=(r->>'base_cost_minor')::numeric-(parts->>'overhead')::numeric-(parts->>'failure')::numeric+overhead+contingency;
 markup:=coalesce((p_estimate->>'markup_bps')::integer,c.markup_bps);
 return r||private.premium_retail(direct,markup,c.rounding_minor,
  case when c.payment_fee_policy='pretax_percentage' then c.payment_fee_bps else 0 end,
  case when c.payment_fee_policy='pretax_percentage' then c.payment_fee_fixed_minor else 0 end)
  ||jsonb_build_object('allocation_basis','owner_order_v1','components',parts||jsonb_build_object('overhead',overhead,'failure',contingency));
end $$;
revoke all on function private.cost_price(jsonb),private.cost_price_before_owner_allocation(jsonb) from public,anon,authenticated;
