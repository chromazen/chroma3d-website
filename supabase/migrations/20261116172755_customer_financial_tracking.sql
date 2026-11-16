create function public.commercial_order_read(p_id uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object('documents',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'number',d.number,'kind',d.kind,'mode',d.mode)) from private.financial_documents d where d.order_id=p_id or d.quote_id=(select nullif(commercial_snapshot->>'quote_id','')::uuid from public.orders where id=p_id)),'[]'::jsonb),
 'production',coalesce((select jsonb_agg(jsonb_build_object('mode',j.mode,'status',j.status,'qc_status',j.qc_status,'courier',f.courier,'tracking',f.tracking,'dispatched_at',f.dispatched_at,'delivered_at',f.delivered_at)) from private.production_jobs j left join private.fulfilments f on f.job_id=j.id where j.order_id=p_id or j.quote_id=(select nullif(commercial_snapshot->>'quote_id','')::uuid from public.orders where id=p_id)),'[]'::jsonb))
$$;
revoke all on function public.commercial_order_read(uuid) from public,anon,authenticated;
grant execute on function public.commercial_order_read(uuid) to service_role;
