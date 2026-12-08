-- Append after commercial_configuration.sql's DO block, before its rollback.
-- All identifiers, classifications, financial documents and live-mode simulations are rolled back.
do $ops$
#variable_conflict use_variable
declare actor uuid; customer uuid; variant uuid; terms uuid; rule uuid; order_id uuid:=gen_random_uuid(); request_id uuid:=gen_random_uuid();
 quote_id uuid; milestone uuid; balance uuid; payment_order uuid; balance_order uuid; job uuid; doc uuid; credit uuid; line jsonb; snapshot jsonb; data jsonb;
 live_request uuid:=gen_random_uuid(); live_quote uuid; live_order uuid; live_job uuid; other_order uuid:=gen_random_uuid(); other_job uuid; dispatch_id uuid; n integer; print_request uuid:=gen_random_uuid(); print_quote uuid;
begin
 select user_id into strict actor from private.admin_members;
 select id into strict customer from auth.users where lower(email)='chromazen.zen+customer2@gmail.com';
 select v.id into strict variant from public.variants v join public.products p on p.id=v.product_id where p.slug='mahalakshmi' and v.format='print';
 select id into strict terms from private.policy_documents where slug='terms' and version=900000;
 data:=jsonb_build_object('kind','order','name','ROLLBACK ONLY','email','chromazen.zen+customer2@gmail.com',
  'items',jsonb_build_array(jsonb_build_object('variant_id',variant,'quantity',2)),
  'billing',jsonb_build_object('address','QA delivery address','city','QA','pin','600033','state_code','33','country','IN'),
  'shipping',jsonb_build_object('pin','600033','address','QA delivery address','city','QA'),'terms_id',terms);
 perform public.submit_work(order_id,repeat('a',64),repeat('b',64),customer,data,'[]');
 perform public.submit_work(order_id,repeat('a',64),repeat('b',64),customer,data,'[]');
 if (select total_minor from public.orders where id=order_id)<>33600 then raise exception 'Authoritative order total failed';end if;
 begin update public.orders set total_minor=1 where id=order_id;raise exception 'Mutable order';
 exception when others then if sqlerrm not like 'The accepted order financial%' then raise;end if;end;
 begin update public.order_items set unit_minor=1 where order_items.order_id=order_id;raise exception 'Mutable items';
 exception when others then if sqlerrm not like 'Accepted order items%' then raise;end if;end;
 perform public.record_gateway_capture('test',order_id,'pay_QAStoreOps',33600,'INR',0);
 select id into strict job from private.production_jobs where production_jobs.order_id=order_id and mode='test';
 doc:=public.commercial_invoice(order_id,'test',actor);
 if doc is distinct from public.commercial_invoice(order_id,'test',actor) then raise exception 'Invoice is not idempotent';end if;
 if not exists(select 1 from private.financial_documents where id=doc and body->>'test_document'='true' and body->>'title' like 'TEST DOCUMENT%' and length(number)<=16) then raise exception 'Test document gate failed';end if;
 begin update private.financial_documents set body='{}' where id=doc;raise exception 'Mutable invoice';
 exception when others then if sqlerrm not like 'Issued financial documents%' then raise;end if;end;
 perform public.record_gateway_refund('test','rfnd_QAOpsPartial','pay_QAStoreOps',10000,'INR',33600,10000);
 begin perform public.commercial_invoice(order_id,'test',actor,'rfnd_QAOpsPartial','[{"index":0,"amount_minor":5000},{"index":0,"amount_minor":5000}]');raise exception 'Duplicate credit allocation accepted';
 exception when others then if sqlerrm not like 'Each invoice line%' then raise;end if;end;
 credit:=public.commercial_invoice(order_id,'test',actor,'rfnd_QAOpsPartial','[{"index":0,"amount_minor":10000}]');
 perform public.record_gateway_refund('test','rfnd_QAOpsFull','pay_QAStoreOps',23600,'INR',33600,33600);
 perform public.commercial_invoice(order_id,'test',actor,'rfnd_QAOpsFull','[{"index":0,"amount_minor":13600},{"index":1,"amount_minor":10000}]');
 if (select sum((body->>'total_minor')::bigint) from private.financial_documents where original_id=doc)<>33600 then raise exception 'Credit total reconciliation failed';end if;
 if (select sum((x->>'taxable_minor')::bigint) from private.financial_documents d cross join lateral jsonb_array_elements(d.body->'lines') x where original_id=doc)
  <> (select sum((x->>'taxable_minor')::bigint) from private.financial_documents d cross join lateral jsonb_array_elements(d.body->'lines') x where d.id=doc) then raise exception 'Credit tax rounding failed';end if;
 insert into private.tax_rules(code,category,hsn_sac,rate_bps,price_inclusive,place_basis,effective_from,approved)
 values('QA-rollback-design','design','0000',1800,true,'recipient_address',current_date,true) returning id into rule;
 insert into public.requests(id,owner_id,kind,name,email,title,specification,status)
 values(request_id,customer,'studio','ROLLBACK ONLY','chromazen.zen+customer2@gmail.com','QA private studio','{}','discussion');
 insert into private.receipts values(request_id,repeat('c',64),repeat('d',64));
 perform public.commercial_request_billing(request_id,data->'billing',customer);
 data:=jsonb_build_object('amount_minor',10000,'tax_rule_id',rule,'valid_until',now()+interval '1 day','reviewed',true,
 'terms','QA reviewed milestone terms, not a real contract.','delivery_required',false,
 'production',jsonb_build_object('verified',true,'material_g',100,'hours',2,'evidence','QA synthetic estimate only','material','PLA'));
 quote_id:=public.commercial_quote_issue(request_id,data,actor);
 select id into strict milestone from private.payment_milestones where payment_milestones.quote_id=quote_id and position=1;
 select id into strict balance from private.payment_milestones where payment_milestones.quote_id=quote_id and position=2;
 if (select amount_minor from private.payment_milestones where id=milestone)<>5000 then raise exception 'Default advance split failed';end if;
 begin perform public.commercial_service_order(request_id,milestone,'test');raise exception 'Unaccepted quote paid';
 exception when others then if sqlerrm not like 'A current accepted%' then raise;end if;end;
 update private.request_quotes set valid_until=now()-interval '1 minute' where id=quote_id;
 begin perform public.commercial_quote_accept(request_id,quote_id,customer,terms);raise exception 'Expired offer accepted';exception when others then if sqlerrm not like 'Quotation expired%' then raise;end if;end;
 update private.request_quotes set valid_until=now()+interval '1 day' where id=quote_id;
 perform public.commercial_quote_accept(request_id,quote_id,customer,terms);
 payment_order:=public.commercial_service_order(request_id,milestone,'test');
 if exists(select 1 from private.production_jobs where production_jobs.request_id=request_id) then raise exception 'Queue before verified payment';end if;
 perform public.record_gateway_capture('test',payment_order,'pay_QAStudioAdvance',5000,'INR',0);
 select id into strict job from private.production_jobs where production_jobs.quote_id=quote_id and mode='test';
 if private.final_delivery_ready(request_id) then raise exception 'Sandbox advance released final files';end if;
 update private.request_quotes set valid_until=now()-interval '1 minute' where id=quote_id;
 balance_order:=public.commercial_service_order(request_id,balance,'test');
 perform public.commercial_payable(balance_order,'test');
 perform public.record_gateway_capture('test',balance_order,'pay_QAStudioBalance',5000,'INR',0);
 if private.final_delivery_ready(request_id) then raise exception 'Sandbox full payment released final files';end if;
 begin perform public.advance_work(request_id,actor,true,'manufacturing','QA',null,null,null,false);raise exception 'Legacy payment gate bypass';
 exception when others then if sqlerrm not like 'Use the payment-gated%' then raise;end if;end;
 begin perform public.commercial_production(jsonb_build_object('id',job,'status','ready_dispatch','qc_status','pending','reason','QA guard test'),actor);raise exception 'QC bypass';
 exception when others then if sqlerrm not like 'All milestones and quality%' then raise;end if;end;
 update private.commerce_settings set live_enabled=true where singleton;
 insert into public.requests(id,owner_id,kind,name,email,title,specification,status)
 values(live_request,customer,'studio','ROLLBACK ONLY','chromazen.zen+customer2@gmail.com','QA verified studio','{}','discussion');
 insert into private.receipts values(live_request,repeat('e',64),repeat('f',64));
 perform public.commercial_request_billing(live_request,(select commercial_details->'billing' from public.requests where id=request_id),customer);
 live_quote:=public.commercial_quote_issue(live_request,data,actor);
 perform public.commercial_quote_accept(live_request,live_quote,customer,terms);
 select id into milestone from private.payment_milestones where payment_milestones.quote_id=live_quote and position=1;
 select id into balance from private.payment_milestones where payment_milestones.quote_id=live_quote and position=2;
 live_order:=public.commercial_service_order(live_request,milestone,'live');
 perform public.record_gateway_capture('live',live_order,'pay_QALiveAdvanceOps',5000,'INR',0);
 select id into strict live_job from private.production_jobs where production_jobs.quote_id=live_quote and mode='live';
 data:=jsonb_build_object('id',live_job,'status','queued','qc_status','pending','reason','QA reviewed schedule',
 'estimated_hours',2,'estimated_material_g',100,'estimates_verified',true,'setup_minutes',10,
 'planned_start',now()+interval '1 hour','planned_completion',now()+interval '4 hours');
 perform public.commercial_production(data,actor);
 begin perform public.advance_order(live_order,'completed');raise exception 'Legacy order fulfilment bypass';exception when others then if sqlerrm not like 'Use the payment-gated%' then raise;end if;end;
 insert into public.orders(id,name,email,total_minor) values(other_order,'ROLLBACK ONLY','chromazen.zen+customer2@gmail.com',1000);
 insert into private.production_jobs(order_id,mode,title) values(other_order,'live','QA conflicting schedule') returning id into other_job;
 insert into private.payments(id,order_id,amount_minor) values('razorpay:pay_QAOverlap',other_order,1000);
 begin perform public.commercial_production(data||jsonb_build_object('id',other_job),actor);raise exception 'Overlapping capacity allowed';
 exception when exclusion_violation then null;end;
 perform public.commercial_production(data||jsonb_build_object('status','printing'),actor);
 begin perform public.commercial_production(data||jsonb_build_object('id',other_job,'status','printing','planned_start',now()+interval '1 day','planned_completion',now()+interval '2 days'),actor);raise exception 'Two live jobs printing simultaneously';
 exception when unique_violation then null;end;
 data:=data||jsonb_build_object('status','quality_check','qc_status','passed');perform public.commercial_production(data,actor);
 if private.final_delivery_ready(live_request) then raise exception 'Advance alone released final delivery';end if;
 live_order:=public.commercial_service_order(live_request,balance,'live');perform public.record_gateway_capture('live',live_order,'pay_QALiveBalanceOps',5000,'INR',0);
 if not private.final_delivery_ready(live_request) then raise exception 'Verified balance/QC did not release final delivery';end if;
 begin perform public.commercial_invoice(live_order,'live',actor);raise exception 'Live invoice activated';
 exception when others then if sqlerrm not like 'Live invoicing requires%' then raise;end if;end;
 perform public.commercial_production(data||jsonb_build_object('status','ready_dispatch'),actor);
 dispatch_id:=public.commercial_dispatch(jsonb_build_object('job_id',live_job,'package_details',jsonb_build_object('weight_g',200),
 'courier','QA courier fixture','tracking','QA-TRACK','dispatched_at',now()),actor);
 if (select status from private.production_jobs where id=live_job)<>'dispatched' then raise exception 'Dispatch state failed';end if;
 if (select delivered_at from private.fulfilments where id=dispatch_id) is not null then raise exception 'Tracking falsely means delivered';end if;
 perform public.commercial_dispatch(jsonb_build_object('job_id',live_job,'delivered',true,'delivery_evidence','QA proof, rollback-only'),actor);
 if (select status from private.production_jobs where id=live_job)<>'delivered' then raise exception 'Explicit delivery confirmation failed';end if;
 if has_function_privilege('authenticated','public.commercial_operations()','execute') or has_function_privilege('anon','public.commercial_invoice(uuid,text,uuid,text,jsonb)','execute') then raise exception 'Operational RPC exposed';end if;
 insert into private.tax_rules(code,category,hsn_sac,rate_bps,price_inclusive,place_basis,effective_from,approved)
 values('QA-rollback-printing','printing','0000',1800,true,'recipient_address',current_date,true) returning id into rule;
 insert into public.requests(id,owner_id,kind,name,email,title,specification,status)
 values(print_request,customer,'print','ROLLBACK ONLY','chromazen.zen+customer2@gmail.com','QA private print','{"material":"PLA","quantity":1}','review');
 perform public.commercial_request_billing(print_request,(select commercial_details->'billing' from public.requests where id=request_id),customer);
 print_quote:=public.commercial_quote_issue(print_request,jsonb_build_object('amount_minor',10000,'tax_rule_id',rule,'reviewed',true,'valid_until',now()+interval '1 day',
 'terms','QA rollback-only manufacturing terms','shipping_reviewed',true,'production',jsonb_build_object('material','PLA','quantity',1,'estimate_basis','whole_job','plate_count',1,'verified',true,'hours',2,'material_g',100,'mass_includes_waste',false,'package_weight_g',200,'package_longest_mm',100,'evidence','QA rollback-only whole-job review')),actor);
 if (select engineering_cost->>'target_pretax_minor' from private.request_quotes where id=print_quote)<>'23720' then raise exception 'Print quote did not use premium engineering costs';end if;
 if public.commercial_request_read(print_request)::text like '%engineering_cost%' then raise exception 'Internal manufacturing costs exposed to customer';end if;
 begin
  update private.cost_parameters set markup_bps=9000;
  perform public.commercial_quote_accept(print_request,print_quote,customer,terms);raise exception 'Stale engineering offer accepted';
 exception when others then if sqlerrm not like 'Quotation cost approval changed%' then raise;end if;end;
 perform public.commercial_quote_accept(print_request,print_quote,customer,terms);
 begin update private.request_quotes set snapshot='{}' where id=print_quote;raise exception 'Accepted quotation changed';exception when others then if sqlerrm not like 'Accepted quotation amounts%' then raise;end if;end;
 begin update private.payment_milestones set amount_minor=1 where payment_milestones.quote_id=print_quote;raise exception 'Accepted milestone changed';exception when others then if sqlerrm not like 'Accepted milestone financial%' then raise;end if;end;
 if (select count(*) from private.payment_milestones where payment_milestones.quote_id=print_quote)<>1
 or (select amount_minor from private.payment_milestones where payment_milestones.quote_id=print_quote)<>(select (snapshot->>'total_minor')::bigint from private.request_quotes where id=print_quote) then raise exception 'Standard print payment must be 100 percent of the reviewed total';end if;
 perform set_config('chroma.commercial_ops_tests','passed',true);
end $ops$;
select current_setting('chroma.commercial_ops_tests') as commercial_operations;
