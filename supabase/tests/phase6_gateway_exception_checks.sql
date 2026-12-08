-- Read/rolled-back handler checks after the real Test Mode bank decline.
-- Duplicate-handler and wrong-amount tests are not provider HTTP resends.
begin;
do $$
declare
  fixture_order uuid := '99d85b96-1103-414a-a98b-21f435680172';
  failed_id text := 'pay_U9XTj0t4akTHxp';
  rejected boolean := false;
  gates jsonb := public.commercial_readiness();
begin
  if (gates->>'live_disabled') is distinct from 'true' or not exists(select 1 from public.orders o where o.id=fixture_order and o.commercial_snapshot->>'controlled_fixture'='true' and o.commercial_snapshot->>'mode'='test' and o.total_minor=59900)
    then raise exception 'Expected controlled development fixture is absent'; end if;
  if (select count(*) from private.gateway_failures where mode='test' and payment_id=failed_id and amount_minor=59900) <> 1
    then raise exception 'Actual provider decline was not recorded exactly once'; end if;
  perform public.record_gateway_failure('test',failed_id,59900,'INR');
  perform public.record_gateway_failure('test',failed_id,59900,'INR');
  if (select count(*) from private.gateway_failures where mode='test' and payment_id=failed_id) <> 1
    then raise exception 'Failure handler retry created duplicates'; end if;
  begin
    perform public.record_gateway_capture('test',fixture_order,'pay_Phase6WrongAmount',59901,'INR',0);
  exception when others then
    if sqlstate='P0001' and position('amount' in lower(sqlerrm))>0 then rejected:=true; else raise; end if;
  end;
  if not rejected then raise exception 'Incorrect capture amount was accepted'; end if;
  if exists(select 1 from private.test_payment_captures c where c.order_id=fixture_order)
    or exists(select 1 from private.payments p where p.order_id=fixture_order)
    or exists(select 1 from private.entitlements e join public.order_items i on i.id=e.item_id where i.order_id=fixture_order)
    or exists(select 1 from private.notifications n where n.entity_id=fixture_order and n.event like 'payment.%')
    or not exists(select 1 from public.orders o where o.id=fixture_order and o.payment_status='unpaid' and o.status='pending')
    then raise exception 'Decline/dismissal or mismatched amount created settlement, entitlement or paid notification'; end if;
  if public.commercial_readiness() is distinct from gates then raise exception 'Handler tests changed commercial approvals'; end if;
end $$;
select 'PASS: one provider-confirmed Test failure, idempotent handler retries, mismatched capture rejected, unpaid order/no captures/no paid email/no entitlements; approvals unchanged' as result;
rollback;
