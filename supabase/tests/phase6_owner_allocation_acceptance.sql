-- Dedicated development only. Synthetic timings; no orders, emails or payments.
-- Uncommitted cost settings are invisible to other sessions and always roll back.
begin;
do $$ declare result jsonb; request_id uuid:=gen_random_uuid(); customer uuid;
begin
 if not exists(select 1 from private.commerce_settings where singleton and not live_enabled and email_test_mode
  and planning_defaults->>'manufacturing_allocation'='owner_order_v1') then raise exception 'Chroma3D Test allocation baseline required';end if;
 update private.cost_parameters set approved=true,preparation_minutes=20,postprocess_minutes=0,finishing_minor=100,
  other_minor=0,rounding_minor=1,payment_fee_policy='excluded';
 result:=private.cost_price('{"category":"customer_print","estimate_basis":"whole_job","quantity":3,"material":"PLA","material_g":100,"machine_hours":2,"plate_count":1,"estimate_verified":true}');
 if (result#>>'{components,material}')::numeric<>10000
  or (result#>>'{components,overhead}')::numeric<>5000
  or (result#>>'{components,failure}')::numeric<>1600
  or (result->>'base_cost_minor')::numeric<>50400
  or (result->>'target_pretax_minor')::numeric<>100800
  or (result->>'markup_bps')::integer<>10000 then raise exception 'Owner allocation, rounding or premium markup regression';end if;
 select id into strict customer from auth.users where lower(email)='chromazen.zen+customer2@gmail.com';
 insert into public.requests(id,owner_id,kind,name,email,title,specification,status)
 values(request_id,customer,'print','Synthetic cost check','chromazen.zen+customer2@gmail.com','Rollback-only whole-job allocation','{"material":"PLA","quantity":3}','submitted');
 result:=private.print_request_cost(request_id,'{"material":"PLA","quantity":3,"estimate_basis":"whole_job","material_g":100,"hours":2,"plate_count":1,"mass_includes_waste":true,"verified":true,"evidence":"Synthetic rollback-only manufacturing inputs","package_weight_g":300,"package_longest_mm":100}',null);
 if (result->>'base_cost_minor')::numeric<>50400 or (result#>>'{components,overhead}')::numeric<>5000 then
  raise exception 'The existing request-cost caller bypassed the owner allocation correction';end if;
 if has_function_privilege('anon','public.commercial_configure(text,jsonb,uuid,text)','execute')
  or has_function_privilege('authenticated','public.commercial_configure_before_grievance(text,jsonb,uuid,text)','execute')
  then raise exception 'A customer can invoke protected configuration';end if;
end $$;
select 'PASS: hosted native PostgreSQL whole-job allocation, material/machine-only contingency, premium markup and customer configuration denial; synthetic calculations only' as result;
rollback;
