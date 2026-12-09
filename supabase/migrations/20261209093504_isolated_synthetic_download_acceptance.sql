-- Explicit QA-only entitlement path. No genuine paid STL is made available in Test Mode.
-- Only the known 284-byte synthetic tetrahedron can be registered, on a draft QA product.
alter table private.entitlements add column mode text not null default 'live' check(mode in ('live','test'));
create table private.acceptance_assets (
 asset_id uuid primary key references public.digital_assets,
 path text not null check(path like 'phase6-acceptance/%'),
 sha256 text not null check(sha256='d9f7eaee72968fca51befad30f26dad9ec7d8bd13479ffefff14d49f06f3ea7e'),
 bytes bigint not null check(bytes=284),
 registered_by uuid not null references auth.users,
 created_at timestamptz not null default now(), expires_at timestamptz not null default now()+interval '7 days'
);
alter table private.acceptance_assets enable row level security;
revoke all on private.acceptance_assets from public,anon,authenticated;
create function private.acceptance_asset_guard() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from private.commerce_settings where live_enabled)
 or not exists(select 1 from private.admin_members where user_id=new.registered_by)
 or new.expires_at>now()+interval '7 days' or new.expires_at>new.created_at+interval '7 days' or new.created_at>now()
 or not exists(select 1 from public.digital_assets a join public.variants v on v.id=a.variant_id join public.products p on p.id=v.product_id
  where a.id=new.asset_id and a.path=new.path and a.sha256=new.sha256 and a.bytes=new.bytes
  and v.format='stl' and p.status='draft' and p.slug like 'phase6-qa-%') then raise exception 'Only an owner-registered synthetic asset on a private QA product is eligible';end if;
 insert into private.commercial_audit(actor_id,area,record_id,after_data,reason)
 values(new.registered_by,'acceptance_asset',new.asset_id::text,jsonb_build_object('synthetic',true,'expires_at',new.expires_at),'Owner-registered temporary synthetic download acceptance fixture');
 return new;
end $$;
create trigger acceptance_asset_validation before insert or update on private.acceptance_assets for each row execute function private.acceptance_asset_guard();
create function private.sync_acceptance_entitlements() returns trigger language plpgsql security definer set search_path='' as $$
declare o public.orders; recipient text;
begin
 select * into strict o from public.orders where id=new.order_id;
 select lower(email) into recipient from auth.users where id=o.owner_id and email_confirmed_at is not null;
 if exists(select 1 from private.commerce_settings where live_enabled) or recipient not in ('chromazen.zen+customer1@gmail.com','chromazen.zen+customer2@gmail.com')
 or recipient is null or o.commercial_snapshot->>'mode' is distinct from 'test'
 or o.commercial_snapshot->>'controlled_fixture' is distinct from 'true'
 or o.commercial_snapshot->>'normal_checkout_accepted' is distinct from 'false'
 or new.provider<>'razorpay' then return new;end if;
 if new.refunded_minor>=new.amount_minor then
  update private.entitlements e set expires_at=least(coalesce(expires_at,now()),now())
   from public.order_items i where e.item_id=i.id and i.order_id=o.id and e.mode='test';
 else
  insert into private.entitlements(item_id,asset_id,mode)
  select i.id,a.id,'test' from public.order_items i join public.digital_assets a on a.variant_id=i.variant_id
   join private.acceptance_assets q on q.asset_id=a.id and q.path=a.path and q.sha256=a.sha256 and q.bytes=a.bytes
   join public.variants v on v.id=i.variant_id join public.products p on p.id=v.product_id
  where i.order_id=o.id and i.format='stl' and q.expires_at>now() and p.status='draft' and p.slug like 'phase6-qa-%'
  on conflict(item_id,asset_id) do nothing;
 end if;
 return new;
end $$;
create trigger acceptance_payment_entitlements after insert or update on private.test_payment_captures for each row execute function private.sync_acceptance_entitlements();

create or replace function public.order_downloads(p_id uuid) returns table(id uuid,filename text,version int)
language sql stable security definer set search_path='' as $$
 select e.id,a.filename,a.version from private.entitlements e join public.order_items i on i.id=e.item_id
 join public.digital_assets a on a.id=e.asset_id join public.orders o on o.id=i.order_id
 where o.id=p_id and e.mode='live' and o.payment_status in ('verified','partially_refunded') and (e.expires_at is null or e.expires_at>now())
 union all
 select e.id,a.filename,a.version from private.entitlements e join public.order_items i on i.id=e.item_id
 join public.digital_assets a on a.id=e.asset_id join public.orders o on o.id=i.order_id
 join private.acceptance_assets q on q.asset_id=a.id and q.path=a.path and q.sha256=a.sha256 and q.bytes=a.bytes
 join public.variants v on v.id=i.variant_id join public.products p on p.id=v.product_id
 join private.test_payment_captures paid on paid.order_id=o.id
 join auth.users u on u.id=o.owner_id
 where o.id=p_id and e.mode='test' and not exists(select 1 from private.commerce_settings where live_enabled)
 and o.commercial_snapshot->>'mode'='test' and o.commercial_snapshot->>'controlled_fixture'='true'
 and o.commercial_snapshot->>'normal_checkout_accepted'='false'
 and paid.provider='razorpay' and paid.refunded_minor<paid.amount_minor and paid.amount_minor=o.total_minor
 and lower(u.email) in ('chromazen.zen+customer1@gmail.com','chromazen.zen+customer2@gmail.com') and u.email_confirmed_at is not null
 and q.expires_at>now() and (e.expires_at is null or e.expires_at>now()) and p.status='draft' and p.slug like 'phase6-qa-%'
$$;
revoke all on function private.acceptance_asset_guard(),private.sync_acceptance_entitlements() from public,anon,authenticated;
-- Existing public.order_downloads/authorize_download remain service-role RPCs behind
-- the Edge Function's verified ownership/admin-MFA and receipt lifecycle checks.
