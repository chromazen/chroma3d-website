-- Synthetic classifications and identifiers below exist only inside this rolled-back transaction.
begin;
do $qa$
declare price jsonb; tax jsonb; cart jsonb; p uuid; rule uuid; shipping uuid; actor uuid; variant uuid;
begin
 select user_id into strict actor from private.admin_members;
 begin perform private.cost_price('{"material_g":100,"machine_hours":2,"labour_minutes":60,"estimate_verified":true}');
 raise exception 'Unconfigured costs accepted';exception when others then if sqlerrm not like 'Approved cost parameters%' then raise;end if;end;
 update private.cost_parameters set approved=true,waste_bps=1000,machine_minor_per_hour=200,labour_minor_per_hour=300,
 finishing_minor=50,packaging_minor=75,overhead_minor=25,other_minor=10,
 maintenance_minor_per_hour=0,consumables_minor_per_hour=0,preparation_minutes=60,postprocess_minutes=0,failure_bps=0,
 payment_fee_policy='excluded',rounding_minor=1,allocation_note='Synthetic rollback-only explicit exclusions',allowance_note='Synthetic waste excludes sliced purge/support mass';
 price:=private.cost_price('{"material_g":100,"machine_hours":2,"labour_minutes":60,"estimate_verified":true,"mass_includes_waste":false}');
 if price->>'allocated_cost_minor'<>'11860' or price->>'target_pretax_minor'<>'23720' then raise exception 'Markup math failed';end if;
 update private.business_profile set legal_name='ROLLBACK-ONLY QA',gstin='33ABCDE1234F1Z5',address='{"address":"QA only"}',state_code='33',tax_approved=true,shipping_tax_treatment='allocate';
 insert into private.tax_rules(code,category,hsn_sac,rate_bps,price_inclusive,place_basis,effective_from,approved)
 values('QA-rollback-physical','physical','0000',1800,true,'goods_delivery',current_date,true) returning id into rule;
 tax:=private.tax_line(11800,rule,'33','QA',1);
 if tax->>'taxable_minor'<>'10000' or tax->>'cgst_minor'<>'900' or tax->>'sgst_minor'<>'900' or tax->>'igst_minor'<>'0' then raise exception 'Intra-state GST failed';end if;
 tax:=private.tax_line(11800,rule,'29','QA',1);
 if tax->>'igst_minor'<>'1800' or tax->>'cgst_minor'<>'0' then raise exception 'Inter-state GST failed';end if;
 begin update private.tax_rules set rate_bps=0 where id=rule;raise exception 'Issued tax version was editable';
 exception when others then if sqlerrm not like 'Approved version is immutable%' then raise;end if;end;
 select v.id into variant from public.variants v join public.products p on p.id=v.product_id where p.slug='mahalakshmi' and v.format='print';
 update public.variants set price_minor=11800,available=true where id=variant;
 insert into private.variant_commercial(variant_id,tax_rule_id,price_approval,package_weight_g,package_longest_mm,manual_shipping)
 values(variant,rule,'owner_approved',300,150,false) on conflict(variant_id) do update set tax_rule_id=rule,price_approval='owner_approved',package_weight_g=300,package_longest_mm=150,manual_shipping=false;
 insert into private.policy_documents(slug,version,title,body,approved)
 select x,900000,'ROLLBACK-only policy','Synthetic approval solely for isolated QA; never published.',true from unnest(array['privacy-policy','terms','returns','shipping']) x;
 cart:=jsonb_build_object('items',jsonb_build_array(jsonb_build_object('variant_id',variant,'quantity',2)),
 'billing',jsonb_build_object('address','QA delivery address','city','QA','pin','600033','state_code','33','country','IN'),
 'shipping',jsonb_build_object('pin','600033','address','QA delivery address','city','QA'));
 begin perform public.commercial_cart(cart);raise exception 'Unknown serviceability accepted';
 exception when others then if sqlerrm not like 'PIN is unsupported%' then raise;end if;end;
 insert into private.shipping_zones(name,rate_minor,price_inclusive,approved,max_weight_g,max_longest_mm,max_quantity,evidence)
 values('QA-rollback-zone',10000,true,true,1000,200,4,'Synthetic test fixture only') returning id into shipping;
 insert into private.shipping_pins(pin,state_code,zone_id,serviceable,approved,evidence)
 values('600033','33',shipping,true,true,'Synthetic QA rule only') on conflict(pin) do update set zone_id=shipping,approved=true,serviceable=true,state_code='33';
 price:=public.commercial_cart(cart);
 if price->>'shipping_rate_minor'<>'10000' or price->>'total_minor'<>'33600' or price->>'tax_minor'<>'5125' then raise exception 'Order-level shipping/tax total failed';end if;
 begin perform public.commercial_cart(jsonb_set(cart,'{items,0,quantity}','5'));raise exception 'Oversize package accepted';
 exception when others then if sqlerrm not like 'Package requires a manual%' then raise;end if;end;
 if has_function_privilege('anon','public.commercial_admin_read()','execute') or has_function_privilege('authenticated','public.commercial_configure(text,jsonb,uuid,text)','execute') then raise exception 'Private configuration exposed';end if;
 perform set_config('chroma.commercial_config_tests','passed',true);
end $qa$;
select current_setting('chroma.commercial_config_tests') as commercial_configuration;
rollback;
