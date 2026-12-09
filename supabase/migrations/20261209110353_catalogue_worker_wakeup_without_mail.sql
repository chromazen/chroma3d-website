-- Catalogue changes must wake the existing authenticated worker even when no mail
-- is pending or SMTP delivery is paused. Sending mail still requires its own gate.
create or replace function private.kick_notification_worker() returns void
language plpgsql security definer set search_path='' as $$
declare token text; catalogue_pending boolean; mail_pending boolean;
begin
 select exists(select 1 from private.catalog_publication where singleton and enabled and hook_secret_id is not null
  and ((revision>dispatched_revision and state<>'configuration_pending')
   or (state='worker_dispatching' and requested_at<now()-interval '2 minutes'))) into catalogue_pending;
 select exists(select 1 from private.commerce_settings where singleton and email_enabled)
  and exists(select 1 from private.notifications where
   (status in ('pending','retry') and next_attempt_at<=now())
   or (status='sending' and claimed_at<now()-interval '10 minutes')) into mail_pending;
 if not catalogue_pending and not mail_pending then return;end if;
 select decrypted_secret into token from vault.decrypted_secrets where name='chroma_notification_worker';
 if token is null then return;end if;
 perform net.http_post(url:='https://mbilemzzpoxdwujyswfk.supabase.co/functions/v1/chroma-notifications',
  headers:=jsonb_build_object('content-type','application/json','x-chroma-worker',token),body:='{}'::jsonb,timeout_milliseconds:=60000);
end $$;
revoke all on function private.kick_notification_worker() from public,anon,authenticated;
