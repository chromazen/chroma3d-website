-- Customer may withdraw an unaccepted offer through the existing owned-request API.
-- Lock order matches acceptance/issuance: request first, quotation second.
create function public.commercial_quote_decline(p_id uuid,p_quote uuid,p_actor uuid,p_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare r public.requests; q private.request_quotes; next_status text;
begin
 if length(trim(coalesce(p_reason,''))) not between 5 and 1000 then raise exception 'Describe the requested change in 5 to 1000 characters';end if;
 select * into strict r from public.requests where id=p_id for update;
 select * into strict q from private.request_quotes where id=p_quote and request_id=p_id for update;
 if q.status='withdrawn' then return;end if;
 if q.status<>'issued' or q.valid_until<=now() then raise exception 'Only the current unexpired, unaccepted quotation can be declined';end if;
 if exists(select 1 from private.payment_milestones where quote_id=q.id and order_id is not null) then raise exception 'An ordered quotation requires administrator review';end if;
 update private.request_quotes set status='withdrawn' where id=q.id;
 next_status:=case when r.kind='print' then 'review' else 'discussion' end;
 update public.requests set status=next_status where id=p_id;
 insert into public.request_history(request_id,status,note,actor_id) values(p_id,next_status,'Quotation declined: '||trim(p_reason),p_actor);
 insert into private.commercial_audit(actor_id,area,record_id,before_data,after_data,reason)
 values(p_actor,'quote_declined',q.id::text,'{"status":"issued"}','{"status":"withdrawn"}',trim(p_reason));
 insert into private.notifications(entity_id,event,mode,dedupe_key)
 values(p_id,r.kind||'.quotation_declined',null,'quote:declined:'||q.id);
end $$;
revoke all on function public.commercial_quote_decline(uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.commercial_quote_decline(uuid,uuid,uuid,text) to service_role;
