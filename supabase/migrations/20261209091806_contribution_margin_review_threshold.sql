create or replace function private.planning_cost(p jsonb) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare c jsonb; g numeric; h numeric; active numeric; finish numeric; packs integer; packaging numeric;
 material numeric; machine numeric; labour numeric; finishing numeric; contingency numeric; allocated numeric;
 fee numeric:=0; net_fee numeric; denominator numeric; target bigint; result jsonb; rate numeric; margin numeric; reference_net numeric; reference_margin numeric; variable_machine numeric; variable_contingency numeric; variable_cost numeric; contribution_target bigint; contribution_fee numeric; contribution_margin numeric;
begin
 select planning_defaults into c from private.commerce_settings where singleton;
 g:=private.pricing_number(p->>'material_g',0.001,1000000);
 h:=private.pricing_number(p->>'machine_hours',0.001,100000);
 active:=private.pricing_number(p->>'active_minutes',0,100000);
 finish:=private.pricing_number(p->>'finishing_minutes',0,100000);
 packs:=private.pricing_number(p->>'packages',1,1000);
 if g is null or h is null or active is null or finish is null or packs is null
 or (p->>'packages')::numeric<>packs or not coalesce(c ? 'target_margin_bps',false)
 or not (c->'packaging_minor' ? coalesce(p->>'packaging','')) then raise exception 'Whole-job slice, active labour, finishing and packaging selection are required';end if;
 packaging:=(c#>>array['packaging_minor',p->>'packaging'])::numeric*packs;
 rate:=(c->>'machine_depreciation_minor_per_hour')::numeric+(c->>'machine_maintenance_minor_per_hour')::numeric;
 material:=ceil(g*(c->>'pla_minor_per_g')::numeric); machine:=ceil(h*rate);
 labour:=ceil(active*(c->>'labour_minor_per_hour')::numeric/60);
 finishing:=ceil(finish*(c->>'finishing_minor_per_hour')::numeric/60);
 if p->>'sliced_contingency_included' is null then raise exception 'Declare whether the slice already includes the waste/reprint contingency';end if;
 -- Support/purge already present in total sliced grams is not added a second time.
 contingency:=case when (p->>'sliced_contingency_included')::boolean then 0
 else ceil((material+machine)*(c->>'contingency_bps')::numeric/10000) end;
 allocated:=material+machine+labour+finishing+packaging+(c->>'overhead_minor_per_order')::numeric+contingency;
 margin:=(c->>'target_margin_bps')::numeric/10000;
 if coalesce((p->>'include_gateway_fee')::boolean,false) then
  -- Razorpay fee is assumed on the GST-inclusive receipt. Recoverable fee GST is
  -- excluded from cost only when explicitly selected, never assumed as an ITC.
  if p->>'output_gst_bps' is null or p->>'fee_gst_recoverable' is null then raise exception 'State the provisional output GST and fee input-credit treatment';end if;
  fee:=(c->>'gateway_fee_bps')::numeric/10000;
  fee:=fee*(1+private.pricing_number(p->>'output_gst_bps',0,10000)/10000);
  if not (p->>'fee_gst_recoverable')::boolean then
   fee:=fee*(1+(c->>'gateway_fee_gst_bps')::numeric/10000);
  end if;
 end if;
 denominator:=1-margin-fee;
 if denominator is null or denominator<=0 or denominator>1 then raise exception 'Invalid margin/fee allocation';end if;
 target:=ceil(allocated/denominator);net_fee:=ceil(target*fee);
 -- Ceiling the processing cost must not leave the integer-paisa margin below target.
 while target-allocated-net_fee<target*margin loop
  target:=ceil((allocated+net_fee)/(1-margin));net_fee:=ceil(target*fee);
 end loop;
 result:=jsonb_build_object('provisional',true,'payable',false,'basis','whole_job',
 'base_cost_minor',allocated,'allocated_cost_minor',allocated+net_fee,'gateway_fee_minor',net_fee,
 'target_margin_bps',round(margin*10000),'target_pretax_minor',target,
 'components',jsonb_build_object('material',material,'machine',machine,'labour',labour,'finishing',finishing,
 'packaging',packaging,'overhead',(c->>'overhead_minor_per_order')::numeric,'contingency',contingency),
 'note','Planning comparison only. Existing premium prices, quote approval and production gates are unchanged.');
 if p->>'reference_price_minor' is not null then
  reference_net:=private.pricing_number(p->>'reference_price_minor',1,1000000000);
  rate:=private.pricing_number(p->>'output_gst_bps',0,10000);
  if rate is null then raise exception 'An explicit working GST rate is required for a price comparison';end if;
  reference_net:=round(reference_net*10000/(10000+rate));
  if reference_net is null or reference_net<=0 then raise exception 'Invalid price comparison';end if;
  reference_margin:=(reference_net-allocated-ceil(reference_net*fee))/reference_net*10000;
  result:=result||jsonb_build_object('reference_revenue_ex_gst_minor',reference_net,
   'reference_margin_bps',round(reference_margin,2),'price_review_required',reference_margin<margin*10000);
 end if;
 variable_machine:=ceil(h*(c->>'machine_maintenance_minor_per_hour')::numeric);
 variable_contingency:=case when (p->>'sliced_contingency_included')::boolean then 0
  else ceil((material+variable_machine)*(c->>'contingency_bps')::numeric/10000) end;
 -- Proposed variable-expense classification: depreciation and general order
 -- overhead are fixed allocations, not contribution expenses. No premium price changes.
 variable_cost:=material+variable_machine+labour+finishing+packaging+variable_contingency;
 contribution_target:=ceil(variable_cost/denominator);contribution_fee:=ceil(contribution_target*fee);
 while contribution_target-variable_cost-contribution_fee<contribution_target*margin loop
  contribution_target:=ceil((variable_cost+contribution_fee)/(1-margin));contribution_fee:=ceil(contribution_target*fee);
 end loop;
 result:=result||jsonb_build_object('premium_engine','retained_80_100_markup',
  'contribution_variable_cost_minor',variable_cost,'contribution_threshold_bps',4000,
  'contribution_reference_pretax_minor',contribution_target,
  'variable_cost_basis','Proposed: sliced material, maintenance/consumables, active labour, finishing, packaging and their contingency. Excludes depreciation and general overhead.',
  'gateway_expenses_included',coalesce((p->>'include_gateway_fee')::boolean,false),
  'contribution_review_complete',false,
  'note','Planning review only. The 40% minimum contribution threshold does not replace premium pricing or automatically change catalogue prices. Actual expense classification, merchant fees and approvals remain pending.');
 if reference_net is not null then
  contribution_margin:=(reference_net-variable_cost-ceil(reference_net*fee))/reference_net*10000;
  result:=result||jsonb_build_object('reference_contribution_margin_bps',round(contribution_margin,2),'contribution_review_required',contribution_margin<4000);
 end if;
 return result;
end $$;
update private.commerce_settings set planning_defaults=planning_defaults||jsonb_build_object(
 'pricing_reconciliation','Owner confirmed: retain Phase 4 premium 80–100% markup. 40% is a separate minimum contribution-margin planning/review threshold after applicable variable expenses; never automatically reprice.',
 'contribution_threshold_bps',4000,'contribution_cost_classification_status','proposed; actual variable expenses require review') where singleton and planning_defaults ? 'pla_minor_per_g';
insert into private.commercial_audit(area,after_data,reason) values('pricing_policy',
 '{"premium_markup_retained":true,"minimum_contribution_threshold_bps":4000,"automatic_repricing":false}',
 'Owner-authorized technical release: preserve premium pricing; distinguish contribution review from allocated-cost reference');
