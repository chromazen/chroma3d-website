-- Cost changes invalidate only unaccepted engineering quotations, never agreed amounts.
alter function public.commercial_quote_accept(uuid,uuid,uuid,uuid) rename to commercial_quote_accept_before_pricing;
create function public.commercial_quote_accept(p_id uuid,p_quote uuid,p_actor uuid,p_terms uuid) returns void language plpgsql security definer set search_path='' as $$
declare q private.request_quotes;revision bigint;
begin
 select c.revision into revision from private.cost_parameters c where singleton for share;
 perform 1 from public.requests where id=p_id for update;
 select * into strict q from private.request_quotes where id=p_quote and request_id=p_id for update;
 if q.status='issued' and q.engineering_cost is not null and (q.engineering_cost->>'cost_revision')::bigint is distinct from revision then
  raise exception 'Quotation cost approval changed. Request a reviewed revision before acceptance';
 end if;
 perform public.commercial_quote_accept_before_pricing(p_id,p_quote,p_actor,p_terms);
end $$;
create function private.freeze_accepted_quote() returns trigger language plpgsql set search_path='' as $$
begin
 if old.accepted_at is not null and (tg_op='DELETE' or new.snapshot is distinct from old.snapshot or new.engineering_cost is distinct from old.engineering_cost
 or new.production is distinct from old.production or new.terms is distinct from old.terms) then raise exception 'Accepted quotation amounts and manufacturing basis are immutable; issue an agreed revision';end if;
 if tg_op='DELETE' then return old;end if;return new;
end $$;
create trigger accepted_quote_snapshot before update or delete on private.request_quotes for each row execute function private.freeze_accepted_quote();
create function private.freeze_accepted_milestone() returns trigger language plpgsql set search_path='' as $$
begin
 if exists(select 1 from private.request_quotes where id=old.quote_id and accepted_at is not null) and
 (tg_op='DELETE' or new.amount_minor is distinct from old.amount_minor or new.quote_id is distinct from old.quote_id
 or new.description is distinct from old.description or new.due_condition is distinct from old.due_condition or new.position is distinct from old.position)
 then raise exception 'Accepted milestone financial terms are immutable';end if;
 if tg_op='DELETE' then return old;end if;return new;
end $$;
create trigger accepted_milestone_amount before update or delete on private.payment_milestones for each row execute function private.freeze_accepted_milestone();
revoke all on function public.commercial_quote_accept(uuid,uuid,uuid,uuid),public.commercial_quote_accept_before_pricing(uuid,uuid,uuid,uuid),
 private.freeze_accepted_quote(),private.freeze_accepted_milestone() from public,anon,authenticated;
grant execute on function public.commercial_quote_accept(uuid,uuid,uuid,uuid),public.commercial_quote_accept_before_pricing(uuid,uuid,uuid,uuid) to service_role;
