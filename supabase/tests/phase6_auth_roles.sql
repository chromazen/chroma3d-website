-- Read-only development checks using the existing confirmed QA identities.
-- PostgreSQL role/claim simulation complements, but does not replace, browser JWT acceptance.
begin;
do $$ declare uid uuid; begin
  select id into strict uid from auth.users where lower(email)='chromazen.zen@gmail.com';
  perform set_config('request.jwt.claim.sub',uid::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated','aal','aal1')::text,true);
end $$;
set local role authenticated;
do $$ begin
  if public.admin_access() <> 'mfa_required' then raise exception 'Owner AAL1 did not require MFA'; end if;
  if exists(select 1 from public.digital_assets) then raise exception 'AAL1 exposed private STL metadata'; end if;
  if exists(select 1 from public.products where status<>'published') then raise exception 'AAL1 exposed draft products'; end if;
end $$;
reset role;
do $$ declare uid uuid; begin
  select id into strict uid from auth.users where lower(email)='chromazen.zen+customer2@gmail.com' and email_confirmed_at is not null;
  perform set_config('request.jwt.claim.sub',uid::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated','aal','aal1')::text,true);
end $$;
set local role authenticated;
do $$ begin
  if public.admin_access() <> 'denied' then raise exception 'Customer gained admin access'; end if;
  if not exists(select 1 from public.orders where id='d4635fd0-e731-4b12-90e2-28c6a721a884') then raise exception 'Customer cannot see their controlled order'; end if;
  if not exists(select 1 from public.requests where id='b367d37f-9b8e-412e-a8a9-63f4207ed80e' and owner_id=auth.uid())
    or not exists(select 1 from public.request_files where request_id='b367d37f-9b8e-412e-a8a9-63f4207ed80e')
    then raise exception 'Customer cannot see their authenticated print request and input metadata'; end if;
  if exists(select 1 from public.orders where owner_id is distinct from auth.uid())
    or exists(select 1 from public.requests where owner_id is distinct from auth.uid())
    then raise exception 'Cross-customer or guest records exposed'; end if;
  if exists(select 1 from public.request_files f join public.requests r on r.id=f.request_id where r.owner_id is distinct from auth.uid())
    or exists(select 1 from public.digital_assets)
    then raise exception 'Private file metadata exposed'; end if;
  if has_table_privilege(current_user,'private.admin_members','insert')
    or has_function_privilege(current_user,'public.authorize_download(uuid,uuid)','execute')
    or has_function_privilege(current_user,'public.commercial_quote_issue(uuid,jsonb,uuid)','execute')
    then raise exception 'Customer has privileged mutation/RPC grant'; end if;
end $$;
reset role;
do $$ declare uid uuid; begin
  select id into strict uid from auth.users where lower(email)='chromazen.zen+customer1@gmail.com' and email_confirmed_at is not null;
  perform set_config('request.jwt.claim.sub',uid::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated','aal','aal1')::text,true);
end $$;
set local role authenticated;
do $$ begin
  if exists(select 1 from public.requests where id='b367d37f-9b8e-412e-a8a9-63f4207ed80e')
    or exists(select 1 from public.request_files where request_id='b367d37f-9b8e-412e-a8a9-63f4207ed80e')
    or exists(select 1 from public.orders where id='d4635fd0-e731-4b12-90e2-28c6a721a884')
    then raise exception 'Unrelated customer can see another customer request, file or order'; end if;
end $$;
reset role;
select 'PASS: owner AAL1 requires MFA; Customer 2 can read own order/request/input metadata; Customer 1 cannot; no administrator or private-source privileges' as result;
rollback;
