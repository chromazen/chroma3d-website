-- Explicit Phase 6 development acceptance only. No approval or financial writes.
-- Uses the existing synthetic request and refunded Test order. Always rolls back.
begin;
do $phase6$
<<phase6>>
declare
  request_id uuid := '70778345-97b7-4fd7-b06a-4d79aa421e14';
  order_id uuid := 'd4635fd0-e731-4b12-90e2-28c6a721a884';
  actor uuid;
  before_gates jsonb := public.commercial_readiness();
  production jsonb := '{"material":"PLA","quantity":2,"estimate_basis":"whole_job","hours":1,"material_g":10,"plate_count":1,"mass_includes_waste":true,"verified":true,"evidence":"Synthetic acceptance input only; do not manufacture"}';
  before_quotes bigint;
begin
  if not exists(select 1 from public.requests where id=request_id and kind='print' and title like 'PHASE6 QA%')
    then raise exception 'Required controlled request is absent'; end if;
  if before_gates->>'costs_approved' <> 'false' or before_gates->>'live_disabled' <> 'true'
    then raise exception 'Unexpected commercial baseline; review before running'; end if;
  select user_id into strict actor from private.admin_members;
  select count(*) into before_quotes from private.request_quotes where private.request_quotes.request_id=phase6.request_id;
  begin
    perform private.print_request_cost(request_id,production||'{"quantity":3}',null);
    raise exception 'Incorrect quantity accepted';
  exception when others then
    if sqlerrm <> 'Confirm the requested material and full quantity against a whole-job slice' then raise; end if;
  end;
  begin
    perform public.commercial_quote_issue(request_id,jsonb_build_object('production',production,'valid_until',now()+interval '1 day'),actor);
    raise exception 'Unapproved costing accepted';
  exception when others then
    if sqlerrm <> 'Approved cost parameters and measured manufacturing estimates are required' then raise; end if;
  end;
  begin
    perform public.commercial_quote_issue(request_id,'{}',gen_random_uuid());
    raise exception 'Unrelated identity issued a quote';
  exception when others then
    if sqlerrm <> 'Owner required' then raise; end if;
  end;
  if exists(select 1 from public.order_downloads(order_id)) then raise exception 'Test refund exposed purchased downloads'; end if;
  begin
    perform public.authorize_download(order_id,gen_random_uuid());
    raise exception 'Test order issued a download';
  exception when no_data_found then null;
  end;
  if has_function_privilege('anon','public.authorize_download(uuid,uuid)','execute')
    or has_function_privilege('authenticated','public.authorize_download(uuid,uuid)','execute')
    or has_function_privilege('anon','public.commercial_quote_issue(uuid,jsonb,uuid)','execute')
    or has_function_privilege('authenticated','public.commercial_quote_issue(uuid,jsonb,uuid)','execute')
    then raise exception 'Privileged RPC exposed'; end if;
  if public.commercial_readiness() is distinct from before_gates
    or before_quotes <> (select count(*) from private.request_quotes where private.request_quotes.request_id=phase6.request_id)
    then raise exception 'Acceptance changed approval state or created a quotation'; end if;
end $phase6$;
select 'PASS: quantity binding, cost approval, administrator authorization, Test download denial, RPC isolation; gates and quotations unchanged' as result;
rollback;
