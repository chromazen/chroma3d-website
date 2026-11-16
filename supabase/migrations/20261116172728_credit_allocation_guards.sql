create or replace function public.commercial_invoice(p_order uuid,p_mode text,p_actor uuid,p_refund text default null,p_allocations jsonb default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare b private.business_profile; o public.orders; invoice private.financial_documents; refund private.gateway_refunds; snap jsonb; lines jsonb; line jsonb;
 id uuid; fy integer; series text; sequence bigint; number text; payrefs jsonb; amount bigint; sum_credit bigint:=0; a jsonb; idx integer; credited bigint;
taxable bigint; tax bigint; cgst bigint; sgst bigint; igst bigint; old_taxable bigint; old_cgst bigint; old_sgst bigint; old_igst bigint;
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) then raise exception 'Owner required';end if;
 perform private.check_gateway_mode(p_mode);select * into strict b from private.business_profile where singleton for share;
 select * into strict o from public.orders where orders.id=p_order for update;snap:=o.commercial_snapshot;
 if snap is null or not b.tax_approved or b.legal_name is null or b.gstin is null or b.address is null then raise exception 'Complete reviewed legal/tax and order snapshots first';end if;
 if p_mode='live' and (not b.invoice_approved or not b.fiscal_requirements_reviewed) then raise exception 'Live invoicing requires owner/accountant approval';end if;
 if p_refund is null and o.request_id is not null and exists(select 1 from private.payment_milestones where quote_id=(snap->>'quote_id')::uuid
  and case when p_mode='test' then test_status else live_status end not in ('paid','partially_refunded')) then raise exception 'Service final invoice requires all milestones; advance receipt/tax timing remains an accountant launch gate';end if;
 if p_mode='test' then select jsonb_agg(capture_id) into payrefs from private.test_payment_captures where order_id=o.id or order_id in(select order_id from private.payment_milestones where quote_id=nullif(snap->>'quote_id','')::uuid);
 else select jsonb_agg(payments.id) into payrefs from private.payments where order_id=o.id or order_id in(select order_id from private.payment_milestones where quote_id=nullif(snap->>'quote_id','')::uuid);end if;
 if payrefs is null then raise exception 'Verified provider payment required';end if;
 perform pg_advisory_xact_lock(hashtextextended('invoice:'||coalesce(snap->>'quote_id',o.id::text)||p_mode,0));
 if p_refund is null then
  select financial_documents.id into id from private.financial_documents where mode=p_mode and kind='invoice' and (order_id=o.id or (quote_id is not null and quote_id=(snap->>'quote_id')::uuid));
  if found then return id;end if;
  lines:=snap->'lines';amount:=(snap->>'total_minor')::bigint;
 else
  select * into strict invoice from private.financial_documents where mode=p_mode and kind='invoice' and (order_id=o.id or quote_id=nullif(snap->>'quote_id','')::uuid);
  select * into strict refund from private.gateway_refunds where mode=p_mode and refund_id=p_refund;
  if not exists(select 1 from private.payments p where (p.order_id=o.id or p.order_id in(select order_id from private.payment_milestones where quote_id=invoice.quote_id)) and p.id='razorpay:'||refund.payment_id)
   and not exists(select 1 from private.test_payment_captures where (order_id=o.id or order_id in(select order_id from private.payment_milestones where quote_id=invoice.quote_id)) and capture_id=refund.payment_id) then raise exception 'Refund does not belong to this invoice';end if;
  select financial_documents.id into id from private.financial_documents where mode=p_mode and refund_id=p_refund;if found then return id;end if;
  if jsonb_typeof(p_allocations) is distinct from 'array' or jsonb_array_length(p_allocations)<1 then raise exception 'Allocate the processed refund to original invoice lines';end if;
  if (select count(distinct (x->>'index')::integer) from jsonb_array_elements(p_allocations) x)<>jsonb_array_length(p_allocations) then raise exception 'Each invoice line may appear only once per credit note';end if;
  lines:='[]';
  for a in select * from jsonb_array_elements(p_allocations) loop
   idx:=(a->>'index')::integer;amount:=(a->>'amount_minor')::bigint;line:=invoice.body->'lines'->idx;
   if idx is null or idx<0 or idx>=jsonb_array_length(invoice.body->'lines') or line is null or amount is null or amount<=0 then raise exception 'Invalid credit line';end if;
   select coalesce(sum((x->>'total_minor')::bigint),0),coalesce(sum((x->>'taxable_minor')::bigint),0),coalesce(sum((x->>'cgst_minor')::bigint),0),
    coalesce(sum((x->>'sgst_minor')::bigint),0),coalesce(sum((x->>'igst_minor')::bigint),0) into credited,old_taxable,old_cgst,old_sgst,old_igst
    from private.financial_documents d cross join lateral jsonb_array_elements(d.body->'lines') x
    where d.original_id=invoice.id and (x->>'original_index')::integer=idx;
   if amount+credited>(line->>'total_minor')::bigint or exists(select 1 from jsonb_array_elements(lines) x where (x->>'original_index')::integer=idx) then raise exception 'Credit exceeds uncredited original value';end if;
   if amount+credited=(line->>'total_minor')::bigint then
    taxable:=(line->>'taxable_minor')::bigint-old_taxable;cgst:=(line->>'cgst_minor')::bigint-old_cgst;
    sgst:=(line->>'sgst_minor')::bigint-old_sgst;igst:=(line->>'igst_minor')::bigint-old_igst;tax:=cgst+sgst+igst;
   else
    taxable:=round(amount::numeric*(line->>'taxable_minor')::bigint/(line->>'total_minor')::bigint);tax:=amount-taxable;
    if (line->>'igst_minor')::bigint>0 then igst:=tax;cgst:=0;sgst:=0;else igst:=0;cgst:=tax/2;sgst:=tax-cgst;end if;
   end if;
   lines:=lines||jsonb_build_array(line||jsonb_build_object('original_index',idx,'total_minor',amount,'taxable_minor',taxable,'tax_minor',tax,'cgst_minor',cgst,'sgst_minor',sgst,'igst_minor',igst));sum_credit:=sum_credit+amount;
  end loop;
  if sum_credit<>refund.amount_minor then raise exception 'Credit allocations must equal the processed refund amount';end if;amount:=sum_credit;
 end if;
 fy:=extract(year from timezone('Asia/Kolkata',now()))::integer-case when extract(month from timezone('Asia/Kolkata',now()))<4 then 1 else 0 end;
 series:=b.invoice_prefix||case when p_mode='test' then 'T' else 'I' end||right(fy::text,2)||case when p_refund is null then '-' else 'C' end;
 insert into private.invoice_counters values(series,2) on conflict on constraint invoice_counters_pkey do update set next_number=invoice_counters.next_number+1 returning next_number-1 into sequence;
 number:=series||lpad(sequence::text,8,'0');
 insert into private.financial_documents(order_id,quote_id,mode,kind,number,original_id,refund_id,created_by,body)
 values(o.id,nullif(snap->>'quote_id','')::uuid,p_mode,case when p_refund is null then 'invoice' else 'credit_note' end,number,invoice.id,p_refund,p_actor,
 jsonb_build_object('test_document',p_mode='test','title',case when p_mode='test' then 'TEST DOCUMENT — NOT A TAX INVOICE' else case when p_refund is null then 'Tax Invoice' else 'Credit Note' end end,
 'number',number,'date',timezone('Asia/Kolkata',now())::date,'seller',jsonb_build_object('legal_name',b.legal_name,'trade_name',b.trade_name,'gstin',b.gstin,'address',b.address),
 'customer',jsonb_build_object('name',o.name,'billing',o.billing),'place_of_supply',snap->'place_of_supply','lines',lines,'total_minor',amount,
 'payment_references',payrefs,'original_invoice',invoice.number,'refund_reference',p_refund,'currency','INR')) returning financial_documents.id into id;
 return id;
end $$;
