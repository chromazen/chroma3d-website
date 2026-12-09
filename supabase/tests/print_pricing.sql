-- All synthetic approvals and amounts below exist only in an isolated, rolled-back test.
begin;
create function pg_temp.reject(sql text, expected text) returns void language plpgsql as $$
begin
 begin execute sql;exception when others then
  if sqlerrm not like expected then raise exception 'Expected %, got %',expected,sqlerrm;end if;return;
 end;
 raise exception 'Unexpectedly accepted: %',sql;
end $$;
select pg_temp.reject($$select private.cost_price('{"material_g":100,"machine_hours":2}')$$,'Approved cost parameters%');
do $qa$
#variable_conflict use_variable
declare actor uuid:='10000000-0000-4000-8000-000000000001'; customer uuid:='10000000-0000-4000-8000-000000000002';
 request_id uuid:=gen_random_uuid();studio_id uuid:=gen_random_uuid(); cost jsonb;single_cost jsonb; production jsonb; data jsonb; rule uuid;terms uuid;zone uuid;q uuid;q2 uuid;input_file uuid;milestone uuid;payment_order uuid;
 quote_total bigint; initial_readiness jsonb; original_prices jsonb;
begin
 initial_readiness:=public.commercial_readiness();
 if initial_readiness->>'live_disabled'<>'true' then raise exception 'Live payment gate changed';end if;
 select jsonb_agg(to_jsonb(v) order by id) into original_prices from public.variants v;
 perform public.commercial_configure('costs','{"equipment_basis_minor":100000,"productive_life_hours":1000,"maintenance_minor_per_hour":0,"consumables_minor_per_hour":0,"preparation_minutes":3,"postprocess_minutes":2,"labour_minor_per_hour":6000,"waste_bps":0,"failure_bps":0,"finishing_minor":40,"packaging_minor":50,"overhead_minor":60,"other_minor":70,"rounding_minor":1,"payment_fee_policy":"excluded","allocation_note":"Isolated QA per-unit costs and whole-job sliced estimates","approved":true}',actor,'Isolated QA cost configuration');
 insert into public.requests(id,owner_id,kind,name,email,title,specification,status) values
 (request_id,customer,'print','QA','qa@example.invalid','QA quantity three','{"material":"PLA","quantity":3}','submitted'),
 (studio_id,customer,'studio','QA','qa@example.invalid','QA studio','{}','submitted');
 insert into private.receipts values(request_id,repeat('a',64),repeat('b',64)),(studio_id,repeat('c',64),repeat('d',64));
 production:='{"material":"PLA","quantity":3,"estimate_basis":"whole_job","material_g":100,"hours":2,"plate_count":2,"mass_includes_waste":true,"verified":true,"evidence":"Whole-job synthetic slice, not manufacturing proof","package_weight_g":300,"package_longest_mm":100}';
 cost:=private.print_request_cost(request_id,production,null);
 if (cost->>'base_cost_minor')::bigint<>12060 or (cost->>'target_pretax_minor')::bigint<>24120 then raise exception 'PLA whole-job quantity allocation failed: %',cost;end if;
 single_cost:=private.cost_price(production||'{"category":"customer_print","quantity":1,"machine_hours":2}');
 if (single_cost->>'base_cost_minor')::bigint<>11220 then raise exception 'Single-unit cost changed';end if;
 if (cost->'components'->>'depreciation')::bigint<>200 then raise exception 'Whole-job hours were multiplied by quantity';end if;
 if (cost->'components'->>'material')::bigint<>10000 then raise exception 'Sliced mass was multiplied by quantity';end if;
 perform pg_temp.reject(format('select private.print_request_cost(%L,%L,null)',request_id,production||'{"quantity":2}'),'Confirm the requested material%');
 perform pg_temp.reject(format('select private.print_request_cost(%L,%L,null)',request_id,production||'{"quantity":3.5}'),'Confirm the requested material%');
 perform pg_temp.reject(format('select private.print_request_cost(%L,%L,null)',request_id,production||'{"material":"PETG"}'),'Confirm the requested material%');
 perform pg_temp.reject(format('select private.print_request_cost(%L,%L,null)',request_id,production||'{"estimate_basis":"per_unit"}'),'Confirm the requested material%');
 perform pg_temp.reject($$select private.cost_price('{"category":"customer_print","quantity":0,"estimate_basis":"whole_job","material":"PLA"}')$$,'Numeric value%');
 perform pg_temp.reject($$select private.cost_price('{"category":"customer_print","quantity":100001,"estimate_basis":"whole_job","material":"PLA"}')$$,'Numeric value%');
 perform pg_temp.reject($$select private.cost_price('{"category":"customer_print","quantity":3.5,"estimate_basis":"whole_job","material":"PLA"}')$$,'Review the whole-job%');
 update public.requests set specification='{"material":"PETG","quantity":3}' where id=request_id;
 production:=production||'{"material":"PETG"}';
 perform pg_temp.reject(format('select private.print_request_cost(%L,%L,null)',request_id,production),'This material requires an approved rate%');
 perform pg_temp.reject(format('select public.commercial_configure(''material_rate'',''{"material":"PETG","cost_minor_per_kg":200000,"approved":true}'',%L,''Synthetic QA owner rate'')',customer),'Owner membership%');
 perform public.commercial_configure('material_rate','{"material":"PETG","cost_minor_per_kg":200000,"approved":false}',actor,'Synthetic QA unapproved PETG');
 perform pg_temp.reject(format('select private.print_request_cost(%L,%L,null)',request_id,production),'This material requires an approved rate%');
 perform public.commercial_configure('material_rate','{"material":"petg","cost_minor_per_kg":200000,"approved":true}',actor,'Synthetic QA approved PETG');
 cost:=private.print_request_cost(request_id,production,null);
 if (cost->>'base_cost_minor')::bigint<>22060 or (cost->'components'->>'material')::bigint<>20000 then raise exception 'PETG rate failed';end if;
 if public.commercial_cost_preview(jsonb_build_object('category','customer_print','request_id',request_id,'production',production))<>cost then raise exception 'Preview and issuing cost disagree';end if;
 if (private.print_request_cost(request_id,production,'500')->>'base_cost_minor')::bigint<>22560 then raise exception 'Repair was multiplied by quantity';end if;
 perform pg_temp.reject(format('select public.commercial_configure(''material_rate'',''{"material":"ABS","cost_minor_per_kg":0,"approved":true}'',%L,''Synthetic QA zero rate'')',actor),'Numeric value%');
 perform public.commercial_request_billing(request_id,'{"address":"QA only","city":"QA","pin":"600033","state_code":"33","country":"IN"}',customer);
 insert into private.tax_rules(code,category,hsn_sac,rate_bps,price_inclusive,place_basis,effective_from,approved)
 values('QA-printing','printing','0000',1800,false,'recipient_address',current_date,true) returning id into rule;
 data:=jsonb_build_object('amount_minor',1,'tax_rule_id',rule,'valid_until',now()+interval '1 day','reviewed',true,
 'terms','Isolated QA quotation terms, not a real contract.','shipping_reviewed',true,'production',production);
 perform pg_temp.reject(format('select public.commercial_quote_issue(%L,%L,%L)',request_id,data,actor),'Terms await owner approval');
 insert into private.policy_documents(slug,version,title,body,approved) values('terms',900001,'QA','Isolated QA policy, not a real approved policy.',true) returning id into terms;
 perform pg_temp.reject(format('select public.commercial_quote_issue(%L,%L,%L)',request_id,data,actor),'Approved effective tax classification%');
 update private.business_profile set legal_name='LOCAL QA ONLY',gstin='33ABCDE1234F1Z5',state_code='33',tax_approved=true,shipping_tax_treatment='allocate';
 perform pg_temp.reject(format('select public.commercial_quote_issue(%L,%L,%L)',request_id,data,actor),'Quotation destination needs approved courier serviceability');
 insert into private.shipping_zones(name,rate_minor,price_inclusive,approved,max_weight_g,max_longest_mm,max_quantity,evidence)
 values('QA',1000,false,true,1000,250,10,'Synthetic QA explicit PIN rate') returning id into zone;
 insert into private.shipping_pins(pin,zone_id,state_code,serviceable,approved,evidence) values('600033',zone,'33',true,true,'Synthetic QA explicit PIN serviceability');
 update private.shipping_zones set max_quantity=2 where id=zone;
 perform pg_temp.reject(format('select public.commercial_quote_issue(%L,%L,%L)',request_id,data,actor),'Quantity exceeds approved shipping capacity%');
 update private.shipping_zones set max_quantity=10 where id=zone;
 perform pg_temp.reject(format('select public.commercial_quote_issue(%L,%L,%L)',request_id,jsonb_set(data,'{production,verified}','false'),actor),'Review printability%');
 q:=public.commercial_quote_issue(request_id,data,actor);
 select (snapshot->>'total_minor')::bigint into quote_total from private.request_quotes where id=q;
 if quote_total<>53242 then raise exception 'Authoritative total incl tax/shipping failed: %',quote_total;end if;
 if (select count(*) from private.payment_milestones where quote_id=q)<>1 or (select amount_minor from private.payment_milestones where quote_id=q)<>quote_total then raise exception 'Print full-payment milestone failed';end if;
 if (select rq.production->>'quantity' from private.request_quotes rq where rq.id=q)<>'3' then raise exception 'Quoted quantity was not retained';end if;
 update public.requests set specification=jsonb_set(specification,'{quantity}','4') where id=request_id;
 perform pg_temp.reject(format('select public.commercial_quote_accept(%L,%L,%L,%L)',request_id,q,customer,terms),'Requested material or quantity changed%');
 update public.requests set specification=jsonb_set(specification,'{quantity}','3') where id=request_id;
 -- Dimensions, files and arrangement changes invalidate the previously reviewed manufacturing basis.
 update public.requests set specification=specification||'{"requested_dimensions":"A different finished size"}' where id=request_id;
 perform pg_temp.reject(format('select public.commercial_quote_accept(%L,%L,%L,%L)',request_id,q,customer,terms),'Manufacturing inputs or plate arrangement changed%');
 perform pg_temp.reject(format('select public.commercial_quote_issue(%L,%L,%L)',request_id,data,actor),'Manufacturing inputs or plate arrangement changed%');
 update public.requests set specification=specification-'requested_dimensions' where id=request_id;
 insert into public.request_files(request_id,path,filename,bytes,purpose) values(request_id,'QA/new-input.stl','new-input.stl',123,'input') returning id into input_file;
 perform pg_temp.reject(format('select public.commercial_quote_accept(%L,%L,%L,%L)',request_id,q,customer,terms),'Manufacturing inputs or plate arrangement changed%');
 delete from public.request_files where id=input_file;
 update private.request_quotes set production=jsonb_set(rq.production,'{plate_count}','3') from private.request_quotes rq where private.request_quotes.id=rq.id and rq.id=q;
 perform pg_temp.reject(format('select public.commercial_quote_accept(%L,%L,%L,%L)',request_id,q,customer,terms),'Manufacturing inputs or plate arrangement changed%');
 update private.request_quotes set production=data->'production' where id=q;
 perform pg_temp.reject(format('select public.commercial_quote_issue(%L,%L,%L)',request_id,jsonb_set(data,'{production,plate_count}','3'),actor),'Manufacturing inputs or plate arrangement changed%');
 perform pg_temp.reject(format('select public.commercial_quote_issue(%L,%L,%L)',request_id,jsonb_set(data,'{production,layout}','[{"plate":1,"rotation":90}]'),actor),'Manufacturing inputs or plate arrangement changed%');
 -- A genuinely re-reviewed arrangement may keep numerically identical estimates; no fabricated scaling is required.
 production:=jsonb_set(production,'{plate_count}','3')||'{"evidence":"Updated QA slice for changed plate arrangement"}';
 data:=data||jsonb_build_object('production',production);
 q2:=public.commercial_quote_issue(request_id,data,actor);
 update private.request_quotes set valid_until=now()-interval '1 minute' where id=q2;
 perform pg_temp.reject(format('select public.commercial_quote_accept(%L,%L,%L,%L)',request_id,q2,customer,terms),'Quotation expired or superseded');
 update private.request_quotes set valid_until=now()+interval '1 day' where id=q2;
 perform pg_temp.reject(format('select public.commercial_quote_accept(%L,%L,%L,%L)',request_id,q,customer,terms),'Quotation expired or superseded');
 update private.cost_parameters set overhead_minor=overhead_minor where singleton;
 perform pg_temp.reject(format('select public.commercial_quote_accept(%L,%L,%L,%L)',request_id,q2,customer,terms),'Quotation cost approval changed%');
 q:=public.commercial_quote_issue(request_id,data,actor);
 perform public.commercial_configure('material_rate','{"material":"PETG","cost_minor_per_kg":210000,"approved":true}',actor,'Synthetic QA material rate revision');
 perform pg_temp.reject(format('select public.commercial_quote_accept(%L,%L,%L,%L)',request_id,q,customer,terms),'Quotation material approval changed%');
 q2:=public.commercial_quote_issue(request_id,data,actor);
 select id into strict milestone from private.payment_milestones where quote_id=q2;
 perform pg_temp.reject(format('select public.commercial_service_order(%L,%L,''test'')',request_id,milestone),'A current accepted quotation is required');
 perform public.commercial_quote_accept(request_id,q2,customer,terms);
 payment_order:=public.commercial_service_order(request_id,milestone,'test');
 if (select commercial_snapshot->>'mode' from public.orders where id=payment_order)<>'test' or exists(select 1 from private.production_jobs where private.production_jobs.request_id=request_id) then raise exception 'Unpaid test print entered production';end if;
 perform pg_temp.reject(format('select public.commercial_payable(%L,''live'')',payment_order),'Saved payment mode mismatch%');
 perform pg_temp.reject(format('update private.request_quotes set production=''{}'' where id=%L',q2),'Accepted quotation amounts%');
 -- Studio projects retain reviewed 50/50 milestones and never use material-price shortcuts.
 perform public.commercial_request_billing(studio_id,'{"address":"QA only","city":"QA","pin":"600033","state_code":"33","country":"IN"}',customer);
 insert into private.tax_rules(code,category,hsn_sac,rate_bps,price_inclusive,place_basis,effective_from,approved)
 values('QA-design','design','0000',1800,false,'recipient_address',current_date,true) returning id into rule;
 data:=data||jsonb_build_object('tax_rule_id',rule,'amount_minor',10000,'delivery_required',false,'production',production-'material'-'quantity'-'estimate_basis');
 q:=public.commercial_quote_issue(studio_id,data,actor);
 if (select count(*) from private.payment_milestones where quote_id=q)<>2 or exists(select 1 from private.payment_milestones where quote_id=q and amount_minor<>5900) then raise exception 'Studio 50/50 split changed';end if;
 perform public.commercial_quote_accept(studio_id,q,customer,terms);
 select id into strict milestone from private.payment_milestones where quote_id=q and position=2;
 perform pg_temp.reject(format('select public.commercial_service_order(%L,%L,''test'')',studio_id,milestone),'Complete earlier milestones first');
 if public.commercial_final_access(studio_id) then raise exception 'Unpaid studio released final files';end if;
 perform pg_temp.reject(format('select public.commercial_quote_issue(%L,%L,%L)',studio_id,data||'{"reviewed":false}',actor),'Review printability%');
 perform pg_temp.reject(format('select public.commercial_quote_issue(%L,%L,%L)',studio_id,data||jsonb_build_object('valid_until',now()-interval '1 day'),actor),'A future quotation expiry%');
 -- Catalog prices and global release gates were never changed by the new pricing path.
 if original_prices is distinct from (select jsonb_agg(to_jsonb(v) order by id) from public.variants v) then raise exception 'Existing edition prices changed';end if;
 if exists(select 1 from private.commerce_settings where live_enabled) then raise exception 'Payment/email release gate changed';end if;
end $qa$;
-- Sensitive request and file rows are visible only to the owning customer or an AAL2 administrator.
insert into public.request_files(request_id,path,filename,bytes,purpose)
 select id,'QA/isolation/'||id||'.stl','private-input.stl',123,'input' from public.requests where email='qa@example.invalid';
set local role anon;
select pg_temp.reject('select * from public.requests','permission denied%');
select pg_temp.reject('select public.receipt_matches(gen_random_uuid(),repeat(''a'',64))','permission denied%');
reset role;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',true);
select set_config('request.jwt.claims','{"aal":"aal1"}',true);
set local role authenticated;
do $$begin
 if exists(select 1 from public.requests) or exists(select 1 from public.request_files) or exists(select 1 from public.request_history) then
 raise exception 'Unrelated customer accessed private submissions';end if;
end $$;
select pg_temp.reject('select * from private.receipts','permission denied%');
select pg_temp.reject('select public.commercial_request_read(gen_random_uuid())','permission denied%');
select pg_temp.reject('select private.print_estimate_signature(gen_random_uuid(),''{}'')','permission denied%');
reset role;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);
set local role authenticated;
do $$begin
 if (select count(*) from public.requests where email='qa@example.invalid')<>2 or (select count(*) from public.request_files)<>2 then
 raise exception 'Owner cannot access their own print/studio submissions';end if;
end $$;
reset role;
-- Anonymous and authenticated customers cannot call privileged pricing RPCs or write rates.
set local role anon;
select pg_temp.reject($$select public.commercial_cost_preview('{}')$$,'permission denied%');
reset role;
set local role authenticated;
select pg_temp.reject($$insert into public.pricing_settings(material,cost_minor_per_kg,approved,approval_note) values('ABS',100000,true,'Unauthorized customer rate')$$,'%row-level security%');
select pg_temp.reject($$select public.commercial_configure('material_rate','{}','10000000-0000-4000-8000-000000000002','Unauthorized approval attempt')$$,'permission denied%');
reset role;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"aal":"aal1"}',true);
set local role authenticated;
select pg_temp.reject($$insert into public.pricing_settings(material,cost_minor_per_kg,approved,approval_note) values('ABS',100000,true,'Owner without MFA cannot approve')$$,'%row-level security%');
reset role;
rollback;
