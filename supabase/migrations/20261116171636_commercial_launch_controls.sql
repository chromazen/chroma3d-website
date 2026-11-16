create function public.commercial_cost_preview(p_data jsonb) returns jsonb language sql stable security definer set search_path='' as $$ select private.cost_price(p_data) $$;
create function public.commercial_document_read(p_order uuid,p_document uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select d.body from private.financial_documents d join public.orders o on o.id=p_order
 where d.id=p_document and (d.order_id=o.id or (d.quote_id is not null and d.quote_id=nullif(o.commercial_snapshot->>'quote_id','')::uuid))
$$;
create function public.commercial_enquiry_status(p_id uuid,p_status text,p_actor uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) then raise exception 'Owner required';end if;
 update private.contact_enquiries set status=p_status where id=p_id;
 insert into private.commercial_audit(actor_id,area,record_id,after_data,reason) values(p_actor,'enquiry',p_id::text,jsonb_build_object('status',p_status),'Enquiry triage');
end $$;
alter function public.commercial_configure(text,jsonb,uuid,text) rename to commercial_configure_base;
create function public.commercial_configure(p_area text,p_data jsonb,p_actor uuid,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb; target bigint; rate private.tax_rules; v public.variants;
begin
 result:=public.commercial_configure_base(p_area,p_data,p_actor,p_reason);
 if p_area='variant' and coalesce((p_data->>'apply_target')::boolean,false) then
  select * into strict v from public.variants where id=(p_data->>'variant_id')::uuid for update;
  if v.format<>'print' or result->>'price_approval'<>'cost_verified' or result->'cost_snapshot' is null then raise exception 'Only verified physical cost estimates can set a target selling price';end if;
  select * into rate from private.tax_rules where id=(result->>'tax_rule_id')::uuid and approved and effective_from<=current_date and (effective_until is null or effective_until>=current_date);
  if not found or not exists(select 1 from private.business_profile where singleton and tax_approved) then raise exception 'Approve tax treatment before applying the gross selling price';end if;
  target:=(result#>>'{cost_snapshot,target_pretax_minor}')::bigint;
  if rate.price_inclusive then target:=target+round(target::numeric*rate.rate_bps/10000)::bigint;end if;
  if target>100000000 then raise exception 'Target price requires a manual commercial quotation';end if;
  update public.variants set price_minor=target,attributes=attributes||jsonb_strip_nulls(jsonb_build_object('height_mm',result->'reference_height_mm')) where id=v.id;
  insert into private.commercial_audit(actor_id,area,record_id,before_data,after_data,reason)
  values(p_actor,'target_price',v.id::text,jsonb_build_object('price_minor',v.price_minor),jsonb_build_object('price_minor',target),p_reason);
  result:=result||jsonb_build_object('applied_price_minor',target);
 end if;return result;
end $$;
create table private.catalog_publication (
 singleton boolean primary key default true check(singleton), revision bigint not null default 0, dispatched_revision bigint not null default 0,
 enabled boolean not null default false, branch text, hook_secret_id uuid, request_id bigint, requested_at timestamptz,
 last_http integer, state text not null default 'configuration_pending', updated_at timestamptz not null default now()
);
insert into private.catalog_publication(singleton) values(true);
create function private.dispatch_catalog_rebuild() returns void language plpgsql security definer set search_path='' as $$
declare s private.catalog_publication; hook text; response_code integer; pending_request bigint;
begin
 select * into strict s from private.catalog_publication where singleton for update;
 if s.request_id is not null then
  select status_code into response_code from net._http_response where id=s.request_id;
  if found then
   update private.catalog_publication set last_http=response_code,request_id=null,
    state=case when response_code between 200 and 299 then 'build_requested' else 'retry_pending' end,
    dispatched_revision=case when response_code between 200 and 299 then dispatched_revision else 0 end where singleton;
  elsif s.requested_at<now()-interval '2 minutes' then
   update private.catalog_publication set request_id=null,dispatched_revision=0,state='retry_pending' where singleton;
  else return;end if;
 end if;
 select * into strict s from private.catalog_publication where singleton;
 if not s.enabled or s.hook_secret_id is null or s.revision<=s.dispatched_revision or s.requested_at>now()-interval '1 minute' then return;end if;
 select decrypted_secret into hook from vault.decrypted_secrets where id=s.hook_secret_id;
 if hook !~ '^https://api\.vercel\.com/v1/integrations/deploy/prj_D2Ln8B0ll10T9JqVhTAs6HCwqMZK/[A-Za-z0-9]+$' then raise exception 'Deployment hook does not match the testing project';end if;
 pending_request:=net.http_post(url:=hook,headers:='{"Content-Type":"application/json"}'::jsonb,body:='{}'::jsonb,timeout_milliseconds:=10000);
 update private.catalog_publication set request_id=pending_request,requested_at=now(),dispatched_revision=revision,state='request_queued' where singleton;
end $$;
create function private.queue_catalog_rebuild() returns trigger language plpgsql security definer set search_path='' as $$
declare relevant boolean:=false; product uuid;
begin
 if tg_table_name='products' then
  relevant:=coalesce(to_jsonb(new)->>'status'='published',false) or coalesce(to_jsonb(old)->>'status'='published',false);
 elsif tg_table_name='policy_documents' then relevant:=coalesce((to_jsonb(new)->>'approved')::boolean,false);
 else
  product:=coalesce((to_jsonb(new)->>'product_id')::uuid,(to_jsonb(old)->>'product_id')::uuid);
  relevant:=exists(select 1 from public.products where id=product and status='published');
 end if;
 if relevant then update private.catalog_publication set revision=revision+1,updated_at=now(),state=case when enabled then 'rebuild_pending' else 'configuration_pending' end where singleton;end if;
 return case when tg_op='DELETE' then old else new end;
end $$;
create trigger product_auto_rebuild after insert or update or delete on public.products for each row execute function private.queue_catalog_rebuild();
create trigger edition_auto_rebuild after insert or update or delete on public.variants for each row execute function private.queue_catalog_rebuild();
create trigger media_auto_rebuild after insert or update or delete on public.product_media for each row execute function private.queue_catalog_rebuild();
create trigger policy_auto_rebuild after insert on private.policy_documents for each row execute function private.queue_catalog_rebuild();
select cron.schedule('chroma-catalogue-rebuild','* * * * *','select private.dispatch_catalog_rebuild();');
create function public.commercial_rebuild() returns jsonb language plpgsql security definer set search_path='' as $$
begin
 update private.catalog_publication set revision=revision+1,state=case when enabled then 'rebuild_pending' else 'configuration_pending' end where singleton;
 perform private.dispatch_catalog_rebuild();
 return (select jsonb_build_object('state',state,'revision',revision,'dispatched_revision',dispatched_revision,'last_http',last_http) from private.catalog_publication where singleton);
end $$;
create function public.commercial_hook(p_url text,p_branch text,p_actor uuid,p_release_verified boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare secret_id uuid;
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) or not p_release_verified then raise exception 'Verify the released source branch and testing project before enabling rebuilds';end if;
 if p_url !~ '^https://api\.vercel\.com/v1/integrations/deploy/prj_D2Ln8B0ll10T9JqVhTAs6HCwqMZK/[A-Za-z0-9]+$'
 or p_branch is null or p_branch !~ '^(main|codex/[a-z0-9-]+)$' then raise exception 'Only a verified Chroma3D testing-project hook is allowed';end if;
 select hook_secret_id into secret_id from private.catalog_publication where singleton;
 if secret_id is null then secret_id:=vault.create_secret(p_url,'chroma_catalogue_deploy_hook','Testing project catalogue rebuild');
 else perform vault.update_secret(secret_id,p_url);end if;
 update private.catalog_publication set enabled=true,branch=p_branch,hook_secret_id=secret_id,state='rebuild_pending',revision=revision+1 where singleton;
 insert into private.commercial_audit(actor_id,area,after_data,reason) values(p_actor,'seo_hook',jsonb_build_object('branch',p_branch,'configured',true),'Owner verified testing project and released branch');
 return jsonb_build_object('configured',true,'branch',p_branch);
end $$;
create table private.operational_evidence (
 kind text primary key check(kind in ('backup','restore','accountant','legal')), evidence text not null check(length(trim(evidence))>=20),
 recorded_by uuid not null references auth.users, recorded_at timestamptz not null default now()
);
create function public.commercial_evidence(p_kind text,p_evidence text,p_actor uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from private.admin_members where user_id=p_actor) then raise exception 'Owner required';end if;
 insert into private.operational_evidence(kind,evidence,recorded_by) values(p_kind,p_evidence,p_actor)
 on conflict(kind) do update set evidence=excluded.evidence,recorded_by=p_actor,recorded_at=now();
 insert into private.commercial_audit(actor_id,area,record_id,reason) values(p_actor,'owner_evidence',p_kind,p_evidence);
end $$;
create function public.commercial_readiness() returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('business_identity',b.legal_name is not null and b.gstin is not null and b.address is not null,
 'tax_approved',b.tax_approved,'invoice_approved',b.invoice_approved and b.fiscal_requirements_reviewed,
 'costs_approved',(select approved and waste_bps is not null and machine_minor_per_hour is not null and labour_minor_per_hour is not null and finishing_minor is not null
   and packaging_minor is not null and overhead_minor is not null and other_minor is not null from private.cost_parameters where singleton),
 'shipping_ready',exists(select 1 from private.shipping_pins p join private.shipping_zones z on z.id=p.zone_id where p.approved and p.serviceable and z.approved and z.rate_minor>0),
 'policies_approved',(select count(distinct slug)=5 from private.policy_documents where approved),
 'unpriced_editions',(select count(*) from public.variants v join public.products p on p.id=v.product_id where p.status='published' and (v.price_minor<=0 or not v.available)),
 'unreviewed_licences',(select count(*) from public.variants v join public.products p on p.id=v.product_id left join private.variant_commercial c on c.variant_id=v.id
  where p.status='published' and v.format='stl' and (not coalesce(c.rights_verified,false) or not exists(select 1 from private.policy_documents where id=c.licence_id and approved))),
 'emails_test_only',(select email_test_mode from private.commerce_settings where singleton),'live_disabled',not(select live_enabled from private.commerce_settings where singleton),
 'publishing',(select to_jsonb(s)-'hook_secret_id' from private.catalog_publication s where singleton),
 'owner_evidence',coalesce((select jsonb_agg(to_jsonb(e)) from private.operational_evidence e),'[]'::jsonb),
 'notes',jsonb_build_array('Single manufacturing resource. Schedules are estimates, not delivery guarantees.','NIC is not HSN/SAC. Tax rates and advance-payment tax timing require accountant approval.','MSME GSTIN record may require updating.','Free-plan database exports and separate Storage object backups require a tested recovery procedure.'))
 from private.business_profile b where singleton
$$;
do $$ declare f record;begin
 alter table private.catalog_publication enable row level security;alter table private.operational_evidence enable row level security;
 revoke all on private.catalog_publication,private.operational_evidence from public,anon,authenticated;
 for f in select p.oid::regprocedure as identity,n.nspname as s from pg_proc p join pg_namespace n on n.oid=p.pronamespace where
 (n.nspname='private' and p.proname in ('dispatch_catalog_rebuild','queue_catalog_rebuild')) or
 (n.nspname='public' and p.proname in ('commercial_cost_preview','commercial_document_read','commercial_enquiry_status','commercial_configure_base','commercial_configure','commercial_rebuild','commercial_hook','commercial_evidence','commercial_readiness')) loop
  execute format('revoke all on function %s from public,anon,authenticated',f.identity);
  if f.s='public' then execute format('grant execute on function %s to service_role',f.identity);end if;
 end loop;
end $$;
