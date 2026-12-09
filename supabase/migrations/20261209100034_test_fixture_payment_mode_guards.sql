-- Preserve Test-labelled financial records across the eventual separate live cutover.
-- Validate immutable snapshot mode before any provider request can be created.
create or replace function public.commercial_payable(p_order uuid,p_mode text) returns boolean language plpgsql stable security definer set search_path='' as $$
declare o public.orders; q private.request_quotes;
begin
 select * into strict o from public.orders where id=p_order;
 if o.commercial_snapshot is null then raise exception 'This legacy order needs a fresh commercially reviewed checkout';end if;
 if (o.commercial_snapshot->>'mode' is not null and o.commercial_snapshot->>'mode' is distinct from p_mode)
 or (o.commercial_snapshot->>'controlled_fixture'='true' and p_mode is distinct from 'test') then raise exception 'Saved payment mode mismatch; Test fixtures cannot create live payments';end if;
 perform private.check_gateway_mode(p_mode);
 if o.request_id is not null then
  select * into strict q from private.request_quotes where id=(o.commercial_snapshot->>'quote_id')::uuid;
  if q.status<>'accepted' or o.commercial_snapshot->>'mode' is distinct from p_mode
   or (q.snapshot->>'mode' is not null and q.snapshot->>'mode' is distinct from p_mode) then raise exception 'Quotation changed or payment mode mismatched';end if;
 end if;
 return true;
end $$;
alter function public.commercial_service_order(uuid,uuid,text) rename to commercial_service_order_before_mode_guard;
create function public.commercial_service_order(p_id uuid,p_milestone uuid,p_mode text) returns uuid language plpgsql security definer set search_path='' as $$
declare snapshot jsonb;
begin
 select q.snapshot into strict snapshot from private.request_quotes q join private.payment_milestones m on m.quote_id=q.id where q.request_id=p_id and m.id=p_milestone;
 if (snapshot->>'mode' is not null and snapshot->>'mode' is distinct from p_mode)
 or (snapshot->>'controlled_fixture'='true' and p_mode is distinct from 'test') then raise exception 'Quotation payment mode mismatch; Test fixtures cannot create live payments';end if;
 return public.commercial_service_order_before_mode_guard(p_id,p_milestone,p_mode);
end $$;
revoke all on function public.commercial_service_order(uuid,uuid,text),public.commercial_service_order_before_mode_guard(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.commercial_service_order(uuid,uuid,text) to service_role;
