-- Existing notification worker authenticates its internal token or owner AAL2
-- before claiming. It performs the Vercel fetch; pg_net is no longer the hook client.
create function public.catalogue_worker_claim() returns jsonb language plpgsql security definer set search_path='' as $$
declare s private.catalog_publication; hook text;
begin
 select * into s from private.catalog_publication where singleton for update skip locked;
 if not found or not s.enabled or s.hook_secret_id is null then return null;end if;
 if s.state='worker_dispatching' then
  if s.requested_at<now()-interval '2 minutes' then update private.catalog_publication set state='reconciliation_required' where singleton;end if;
  return null;
 end if;
 if s.revision<=s.dispatched_revision then return null;end if;
 select decrypted_secret into hook from vault.decrypted_secrets where id=s.hook_secret_id;
 if hook is null or hook !~ '^https://api\.vercel\.com/v1/integrations/deploy/prj_D2Ln8B0ll10T9JqVhTAs6HCwqMZK/[A-Za-z0-9]+$' then
  update private.catalog_publication set state='configuration_pending' where singleton;return null;end if;
 update private.catalog_publication set dispatched_revision=revision,requested_at=now(),request_id=null,state='worker_dispatching' where singleton;
 return jsonb_build_object('revision',s.revision,'url',hook);
end $$;
create function public.catalogue_worker_finish(p_revision bigint,p_status integer) returns boolean language plpgsql security definer set search_path='' as $$
declare s private.catalog_publication; next_state text;
begin
 select * into strict s from private.catalog_publication where singleton for update;
 if s.dispatched_revision<>p_revision then return false;end if;
 if s.state<>'worker_dispatching' then return s.last_http is not distinct from p_status;end if;
 if p_status is not null and p_status not between 100 and 599 then raise exception 'Invalid HTTP acknowledgement';end if;
 next_state:=case when p_status between 200 and 299 then case when s.revision>p_revision then 'rebuild_pending' else 'build_requested' end else 'reconciliation_required' end;
 update private.catalog_publication set last_http=p_status,request_id=null,state=next_state where singleton;
 insert into private.commercial_audit(area,record_id,after_data,reason)
 values('catalogue_dispatch',p_revision::text,jsonb_build_object('http_status',p_status,'state',next_state),'Authenticated worker acknowledgement; unknown outcomes never automatically resend the same revision');
 return true;
end $$;
create or replace function private.dispatch_catalog_rebuild() returns void language plpgsql security definer set search_path='' as $$
begin
 if exists(select 1 from private.catalog_publication where singleton and enabled and revision>dispatched_revision) then
  perform private.kick_notification_worker();
 end if;
end $$;
-- Retire only the obsolete direct-hook scheduler. The existing authenticated
-- notification-worker schedule handles both queues and checks every minute.
do $$begin
 if to_regprocedure('cron.unschedule(text)') is not null then perform cron.unschedule('chroma-catalogue-rebuild');end if;
end$$;
update private.catalog_publication set request_id=null,state='reconciliation_required' where request_id is not null;
revoke all on function public.catalogue_worker_claim(),public.catalogue_worker_finish(bigint,integer) from public,anon,authenticated;
grant execute on function public.catalogue_worker_claim(),public.catalogue_worker_finish(bigint,integer) to service_role;
