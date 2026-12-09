-- Synthetic costs, dimensions, tax and shipping exist only within this rolled-back test.
begin;
do $qa$
#variable_conflict use_variable
declare actor uuid;variant uuid;other_variant uuid;profile jsonb;parts jsonb;anchors jsonb:='[]';layout jsonb;
 p jsonb;item jsonb;q jsonb;q2 jsonb;cost jsonb;cart jsonb;snap jsonb;rule uuid;zone uuid;terms uuid;order_id uuid:=gen_random_uuid();
 h numeric;idx integer;f text;expected bigint;saved bigint;failures integer:=0;discontinuous jsonb;expired uuid;digital uuid;licence uuid;digital_rule uuid;digital_order uuid:=gen_random_uuid();digital_cart jsonb;
begin
 select user_id into strict actor from private.admin_members;
 select v.id into strict variant from public.variants v join public.products p on p.id=v.product_id where p.slug='ram-darbar' and v.format='print';
 select v.id into strict other_variant from public.variants v join public.products p on p.id=v.product_id where p.slug='mahalakshmi' and v.format='print';
 foreach h in array array[8000,9000,10000] loop
  cost:=private.premium_retail(200000,h::integer,1);
  if (cost->>'target_pretax_minor')::bigint<>200000*(1+h/10000) then raise exception 'Markup calculation failed';end if;
 end loop;
 if round(451*100+41*2579)<>150839 then raise exception 'Historical material/depreciation basis failed';end if;
 begin perform private.cost_price('{"material_g":451,"machine_hours":41}');raise exception 'Incomplete costs accepted';
 exception when others then if sqlerrm not like 'Approved cost parameters%' then raise;end if;failures:=failures+1;end;
 perform public.commercial_configure('costs','{"maintenance_minor_per_hour":0,"consumables_minor_per_hour":0,"preparation_minutes":0,"postprocess_minutes":0,"labour_minor_per_hour":0,"waste_bps":0,"failure_bps":0,"finishing_minor":0,"packaging_minor":0,"overhead_minor":0,"other_minor":0,"rounding_minor":1,"payment_fee_policy":"excluded","allocation_note":"Synthetic QA costs, never commercial approval","approved":true}',actor,'Rollback-only complete QA cost fixture');
 cost:=private.cost_price('{"material_g":451,"machine_hours":41,"estimate_verified":true}');
 if (cost->>'base_cost_minor')::bigint<>150839 or (cost->>'target_pretax_minor')::bigint<>301678 then raise exception 'Premium production cost failed';end if;
 cost:=private.premium_retail(200000,10000,1,200,100);
 if (cost->>'effective_markup_bps')::numeric<10000 then raise exception 'Percentage fee allocation failed';end if;
 begin perform private.pricing_number('NaN',1,2000);raise exception 'NaN accepted';exception when others then if sqlerrm not like 'A finite%' then raise;end if;failures:=failures+1;end;
 begin perform private.pricing_number('-1',1,2000);raise exception 'Negative height accepted';exception when others then if sqlerrm not like 'A finite%' then raise;end if;failures:=failures+1;end;
 select jsonb_agg(jsonb_build_object('name',a->>'name','width_mm',30,'depth_mm',30,'height_mm',165)) into parts from jsonb_array_elements(private.model_manifest(variant)) a;
 if jsonb_array_length(parts)<>4 then raise exception 'Ram Darbar source manifest must contain the full set';end if;
 foreach h in array array[110,165,220] loop
  layout:='[]';idx:=0;
  for item in select * from jsonb_array_elements(parts) loop
   layout:=layout||jsonb_build_array(jsonb_build_object('part',item->>'name','plate',1,'x',idx*50,'y',0,'z',0,'w',round(30*h/165,3)+0.01,'d',round(30*h/165,3)+0.01,'h',h+0.01));idx:=idx+1;
  end loop;
  anchors:=anchors||jsonb_build_array(jsonb_build_object('height_mm',h,'material_g',case h when 110 then 100 when 165 then 200 else 400 end,
   'hours',case h when 110 then 2 when 165 then 4 else 8 end,'segment','same orientation/supports/plate','plate_count',1,'layout',layout,'package_weight_g',600,'package_longest_mm',240,
   'source_digest',repeat('a',64),'evidence','Synthetic QA slice, not a real manufacturing estimate','mass_includes_waste',true,'quantity',1,'includes_supports_and_plate_overhead',true,'verified',true,'sliced_at',now()));
 end loop;
 p:=jsonb_build_object('variant_id',variant,'reference_height_mm',165,'min_height_mm',110,'max_height_mm',220,'model_revision','ROLLBACK-QA-ONLY',
 'slicer_version','Bambu Studio QA','printer_profile','Bambu X1 Carbon QA','nozzle_mm',0.4,'layer_mm',0.12,'walls',3,'supports','QA orientation/support configuration','infill',10,'reference_parts',parts,'anchors',anchors,'approved',true,
 'source_manifest',private.model_manifest(variant),'material','PLA','orientation','Upright QA fixture');
 profile:=public.commercial_configure('pricing_profile',p,actor,'Rollback-only model calibration fixture');
 begin perform public.commercial_configure('pricing_profile',p||jsonb_build_object('source_manifest',jsonb_set(p->'source_manifest','{0,sha256}',to_jsonb(repeat('f',64)))),actor,'Reject unrelated source bytes');raise exception 'Foreign source accepted';
 exception when others then if sqlerrm not like 'Imported calibration source%' then raise;end if;failures:=failures+1;end;
 begin perform public.commercial_configure('pricing_profile',p||'{"min_height_mm":100}',actor,'Reject missing lower boundary slice');raise exception 'Missing boundary accepted';
 exception when others then if sqlerrm not like 'Verify reference%' then raise;end if;failures:=failures+1;end;
 begin perform public.commercial_configure('pricing_profile',jsonb_set(p,'{anchors,2,layout,0,w}','256'),actor,'Reject overflowing build envelope');raise exception 'Oversize figure accepted';
 exception when others then if sqlerrm not like 'Scaled figures%' and sqlerrm not like 'Plate envelopes overlap%' then raise;end if;failures:=failures+1;end;
 perform public.commercial_configure('pricing_profile',p||'{"infill":15}',actor,'Rollback-only verified 15 percent profile');
 begin perform public.commercial_configure('pricing_profile',p||'{"infill":20}',actor,'Reject unsupported infill fixture');raise exception '20 percent infill accepted';
 exception when check_violation then failures:=failures+1;end;
 begin perform public.commercial_configure('pricing_product',jsonb_build_object('variant_id',other_variant,'active_profile_id',profile->>'id'),actor,'Reject unrelated model calibration');raise exception 'Wrong model accepted';
 exception when others then if sqlerrm not like 'Manufacturing profile belongs%' then raise;end if;failures:=failures+1;end;
 perform public.commercial_configure('pricing_product',jsonb_build_object('variant_id',variant,'active_profile_id',profile->>'id','development_minor',0,'expected_sales',10,'artistic_minor',0,'rights_minor',0,'customization_minor',0,'artwork_note','Synthetic QA allocations, no commercial approval','artwork_approved',true),actor,'Rollback-only artistic allocations');
 begin perform public.commercial_configure('pricing_product',jsonb_build_object('variant_id',variant,'active_profile_id',profile->>'id','development_minor',0,'expected_sales',10,'artistic_minor',0,'rights_minor',0,'customization_minor',0,'artwork_note','QA invalid curated-price override','artwork_approved',true,'override_height_mm',165,'override_pretax_minor',1),actor,'Reject unapproved outside-band price');raise exception 'Outside-band price accepted';
 exception when others then if sqlerrm not like 'Curated price outside%' then raise;end if;failures:=failures+1;end;
 discontinuous:=public.commercial_configure('pricing_profile',jsonb_set(p,'{anchors,2,segment}','"Different orientation and support regime"'),actor,'Rollback-only discontinuous slicing profile');
 update private.variant_commercial set active_profile_id=(discontinuous->>'id')::uuid where variant_id=variant;
 begin perform private.height_estimate(variant,190);raise exception 'Discontinuous interpolation accepted';exception when others then if sqlerrm not like 'Support, orientation%' then raise;end if;failures:=failures+1;end;
 update private.variant_commercial set active_profile_id=(profile->>'id')::uuid where variant_id=variant;
 cost:=private.height_cost(variant,private.height_estimate(variant,165));
 if cost#>>'{components,design}'<>'0' or cost#>>'{components,artistic}'<>'0' then raise exception 'Explicit QA artwork allocation failed';end if;
 if (private.height_estimate(variant,140)->>'material_g')::numeric not between 100 and 200 then raise exception 'Calibration interpolation failed';end if;
 if jsonb_array_length(private.height_estimate(variant,220)->'dimensions')<>4 or private.height_estimate(variant,220)#>>'{dimensions,0,height_mm}'<>'220.000' then raise exception 'Complete-set uniform scaling failed';end if;
 begin perform private.height_estimate(variant,221);raise exception 'Extrapolation accepted';exception when others then if sqlerrm not like 'Height is outside%' then raise;end if;failures:=failures+1;end;
 -- Reuse the isolated legal fixture from commercial_configuration.sql; never production approval.
 update private.business_profile set legal_name='ROLLBACK-ONLY QA',gstin='33ABCDE1234F1Z5',address='{"address":"QA only"}',state_code='33',tax_approved=true,shipping_tax_treatment='allocate';
 insert into private.tax_rules(code,category,hsn_sac,rate_bps,price_inclusive,place_basis,effective_from,approved)
 values('QA-P4-rollback','physical','0000',1800,true,'goods_delivery',current_date,true) returning id into rule;
 update private.variant_commercial set tax_rule_id=rule,manual_shipping=false,price_approval='owner_approved' where variant_id=variant;
 update public.variants set available=true,price_minor=100000 where id=variant;
 begin perform public.commercial_configure('pricing_activate',jsonb_build_object('variant_id',variant),actor,'Reject silent reference price replacement');raise exception 'Reference price changed without approval';exception when others then if sqlerrm not like 'The reference price would change%' then raise;end if;failures:=failures+1;end;
 perform public.commercial_configure('pricing_activate',jsonb_build_object('variant_id',variant,'apply_reference_price',true),actor,'Rollback-only height price activation');
 q:=public.height_quote(variant,'140');q2:=public.height_quote(variant,'140');
 insert into private.height_quotes(variant_id,profile_id,height_mm,fingerprint,unit_minor,public_data,estimate,cost_snapshot,valid_until)
 select variant_id,profile_id,height_mm,fingerprint,unit_minor,public_data,estimate,cost_snapshot,now()-interval '1 second' from private.height_quotes where id=(q->>'quote_id')::uuid returning id into expired;
 begin perform private.valid_height_quote(expired,variant,140);raise exception 'Expired quote accepted';exception when others then if sqlerrm not like 'Height price expired%' then raise;end if;failures:=failures+1;end;
 begin update public.digital_assets set sha256=repeat('f',64) where id=(private.model_manifest(variant)#>>'{0,asset_id}')::uuid;
 perform private.height_estimate(variant,140);raise exception 'Model source changed without revalidation';exception when others then if sqlerrm not like 'Requires revalidation%' then raise;end if;failures:=failures+1;end;
 if q->>'quote_id'<>q2->>'quote_id' then raise exception 'Quote cache failed';end if;
 if q::text ~ '(components|markup|infill|cost_revision|allocated_cost)' then raise exception 'Internal pricing exposed';end if;
 begin perform private.valid_height_quote((q->>'quote_id')::uuid,variant,141);raise exception 'Altered height accepted';exception when others then if sqlerrm not like 'Height price expired%' then raise;end if;failures:=failures+1;end;
 insert into private.policy_documents(slug,version,title,body,approved) select x,900004,'ROLLBACK-only policy','Synthetic test approval only',true from unnest(array['privacy-policy','terms','returns','shipping']) x;
 select id into terms from private.policy_documents where slug='terms' and version=900004;
 insert into private.shipping_zones(name,rate_minor,price_inclusive,approved,max_weight_g,max_longest_mm,max_quantity,evidence)
 values('QA-P4-rollback',10000,true,true,5000,256,10,'Synthetic QA only') returning id into zone;
 insert into private.shipping_pins(pin,state_code,zone_id,serviceable,approved,evidence) values('600033','33',zone,true,true,'QA only') on conflict(pin) do update set zone_id=zone,approved=true,serviceable=true;
 cart:=jsonb_build_object('kind','order','name','ROLLBACK QA','email','chromazen.zen+customer1@gmail.com','terms_id',terms,
 'items',jsonb_build_array(jsonb_build_object('variant_id',variant,'quantity',1,'height_mm',140,'pricing_quote_id',q->>'quote_id','unit_minor',1)),
 'billing',jsonb_build_object('address','QA rollback only','city','Chennai','pin','600033','state_code','33','country','IN'),
 'shipping',jsonb_build_object('pin','600033','address','QA rollback only','city','Chennai'));
 q2:=public.height_quote(variant,'165');
 -- A dynamic height quote does not prove dimensions of a packed shipping box.
 begin
  update private.shipping_zones set parcel_bands='[{"up_to_g":3000,"rate_minor":10000}]',
   parcel_limits='{"length_cm":40,"width_cm":30,"height_cm":30,"volumetric_divisor":5000,"rounding_step_g":1,"courier_verified":true}'
   where id=(select zone_id from private.shipping_pins where pin='600033');
  perform public.commercial_cart(cart);
  raise exception 'Height quote reused an unreviewed base-size parcel';
 exception when others then if sqlerrm not like 'Verified single-parcel packing%' then raise;end if;end;
 cart:=jsonb_set(cart,'{items}',(cart->'items')||jsonb_build_array(jsonb_build_object('variant_id',variant,'quantity',1,'height_mm',165,'pricing_quote_id',q2->>'quote_id','unit_minor',1)));
 snap:=public.commercial_cart(cart);expected:=(q->>'unit_minor')::bigint+(q2->>'unit_minor')::bigint+10000;
 if (snap->>'total_minor')::bigint<>expected then raise exception 'Authoritative height total failed';end if;
 perform public.submit_work(order_id,repeat('1',64),repeat('2',64),null,cart,'[]');
 select unit_minor into saved from public.order_items where order_items.order_id=order_id and preferences->>'height_mm'='140';
 if saved<>(q->>'unit_minor')::bigint then raise exception 'Checkout snapshot trusted client price';end if;
 if (select count(*) from public.order_items where order_items.order_id=order_id)<>2 then raise exception 'Different heights were merged';end if;
 perform public.record_gateway_capture('test',order_id,'pay_QAPremiumHeight',expected,'INR',0);
 if (select estimated_hours from private.production_jobs where production_jobs.order_id=order_id and mode='test')<>round((private.height_estimate(variant,140)->>'machine_hours')::numeric+4,3) then raise exception 'Sequential manufacturing occupancy failed';end if;
 select v.id into strict digital from public.variants v join public.products p on p.id=v.product_id where p.slug='mahalakshmi' and v.format='stl';
 insert into private.tax_rules(code,category,hsn_sac,rate_bps,price_inclusive,place_basis,effective_from,approved)
 values('QA-P4-digital','digital','0000',1800,true,'recipient_address',current_date,true) returning id into digital_rule;
 insert into private.policy_documents(slug,version,title,body,approved) values('licence',900004,'ROLLBACK-only digital licence','Synthetic QA licence solely for isolated rollback tests.',true) returning id into licence;
 update private.variant_commercial set tax_rule_id=digital_rule,rights_verified=true,licence_id=licence,price_approval='owner_approved' where variant_id=digital;
 digital_cart:=(cart-'shipping')||jsonb_build_object('items',jsonb_build_array(jsonb_build_object('variant_id',digital,'quantity',1,'unit_minor',1)),'digital_ack',jsonb_build_array(licence::text));
 perform public.submit_work(digital_order,repeat('3',64),repeat('4',64),null,digital_cart,'[]');
 if (select total_minor from public.orders where id=digital_order)<>59900 or not exists(select 1 from public.order_items where order_items.order_id=digital_order and unit_minor=59900 and pricing_quote_id is null) then raise exception 'Fixed digital checkout changed';end if;
 begin perform public.commercial_cart(jsonb_set(digital_cart,'{items,0,height_mm}','140'));raise exception 'Digital height pricing accepted';exception when others then if sqlerrm not like 'Height pricing does not apply%' then raise;end if;failures:=failures+1;end;
 update private.cost_parameters set markup_bps=9000;
 begin perform private.valid_height_quote((q->>'quote_id')::uuid,variant,140);raise exception 'Stale quote accepted';exception when others then if sqlerrm not like 'Height price expired%' then raise;end if;failures:=failures+1;end;
 perform public.submit_work(order_id,repeat('1',64),repeat('2',64),null,cart,'[]');
 if (select total_minor from public.orders where id=order_id)<>expected then raise exception 'Accepted order was repriced';end if;
 if has_function_privilege('anon','public.height_quote(uuid,text)','execute') or has_function_privilege('authenticated','public.pricing_admin_read()','execute') then raise exception 'Pricing RPC privilege leak';end if;
 if has_table_privilege('authenticated','private.height_quotes','select') then raise exception 'Internal cost snapshot exposed';end if;
 if failures<>17 then raise exception 'Negative cases did not execute: %',failures;end if;
 perform set_config('chroma.premium_pricing_tests','passed',true);
end $qa$;
select current_setting('chroma.premium_pricing_tests') as premium_pricing;
rollback;
