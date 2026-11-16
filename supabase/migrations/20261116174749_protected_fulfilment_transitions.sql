-- Prevent the older order-status endpoint bypassing payment-gated production/QC.
create or replace function public.advance_order(p_id uuid,p_status text) returns void language plpgsql security definer set search_path='' as $$
declare o public.orders;begin
 if p_status<>'cancelled' then raise exception 'Use the payment-gated production and fulfilment controls';end if;
 select * into strict o from public.orders where id=p_id for update;
 if o.status<>'pending' or o.payment_status<>'unpaid' then raise exception 'Paid orders require a reviewed cancellation/refund';end if;
 update public.orders set status='cancelled' where id=p_id;
 insert into private.notifications(entity_id,event) values(p_id,'order.cancelled');
end $$;
create function private.sync_order_fulfilment() returns trigger language plpgsql security definer set search_path='' as $$
declare state text;
begin
 if new.mode<>'live' then return new;end if;
 state:=case when new.status in ('queued','printing','post_processing','quality_check','ready_dispatch','rework') then 'processing'
 when new.status='dispatched' then 'shipped' when new.status='delivered' then 'completed' end;
 if state is not null then
  update public.orders set status=state where (id=new.order_id or id in(select order_id from private.payment_milestones where quote_id=new.quote_id))
    and payment_status in ('verified','partially_refunded') and status<>'cancelled';
 end if;return new;
end $$;
revoke all on function private.sync_order_fulfilment() from public,anon,authenticated;
create trigger sync_commercial_order_status after insert or update of status on private.production_jobs for each row execute function private.sync_order_fulfilment();
