import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createLocalDatabase} from './local_database.mjs';
test('catalogue worker scheduling is independent of the email queue and email gate',async t=>{
 const {db}=await createLocalDatabase();
 const one=async(sql)=>(await db.query(sql)).rows[0]?.v;
 try{
  await db.exec(`create temp table worker_wakeups(url text,worker_authenticated boolean);
   create or replace function net.http_post(url text,body jsonb default '{}',params jsonb default '{}',headers jsonb default '{}',timeout_milliseconds integer default 5000)
   returns bigint language plpgsql as $$begin insert into pg_temp.worker_wakeups values(url,headers ? 'x-chroma-worker');return 1;end$$;
   insert into vault.secrets(name,secret) values('chroma_notification_worker',repeat('e',64));
   update private.commerce_settings set email_enabled=false,worker_token_hash=encode(extensions.digest(repeat('e',64),'sha256'),'hex');
   update private.catalog_publication set enabled=false;
   select private.kick_notification_worker();`);
  assert.equal(await one('select count(*)::int as v from worker_wakeups'),0);
  await t.test('a price-only publication wakes the worker with mail paused and no pending email',async()=>{
   await db.exec(`update private.catalog_publication set enabled=true,hook_secret_id=vault.create_secret('https://api.vercel.com/v1/integrations/deploy/prj_D2Ln8B0ll10T9JqVhTAs6HCwqMZK/TESTONLY','synthetic-test-hook','Local only'),revision=10,dispatched_revision=9,state='rebuild_pending';
    select private.kick_notification_worker();`);
   assert.equal(await one('select count(*)::int as v from worker_wakeups'),1);
   assert.equal(await one("select public.notification_worker_access(repeat('e',64)) as v"),true);
   assert.equal(await one("select worker_authenticated and url='https://mbilemzzpoxdwujyswfk.supabase.co/functions/v1/chroma-notifications' as v from worker_wakeups"),true);
   const job=await one('select public.catalogue_worker_claim() as v');assert.equal(job.revision,10);
   await db.query('select public.catalogue_worker_finish($1,201)',[job.revision]);
   await db.exec('select private.kick_notification_worker();');
   assert.equal(await one('select count(*)::int as v from worker_wakeups'),1);
  });
  await t.test('stalled claims become reconciliation-required without repeatedly waking or rebuilding',async()=>{
   await db.exec("update private.catalog_publication set revision=11,state='rebuild_pending'; select public.catalogue_worker_claim(); update private.catalog_publication set requested_at=now()-interval '3 minutes'; select private.kick_notification_worker();");
   assert.equal(await one('select count(*)::int as v from worker_wakeups'),2);
   assert.equal(await one('select public.catalogue_worker_claim() as v'),null);
   await db.exec('select private.kick_notification_worker();');
   assert.equal(await one('select count(*)::int as v from worker_wakeups'),2);
   assert.equal(await one('select state as v from private.catalog_publication'),'reconciliation_required');
  });
  await t.test('normal notification scheduling still obeys email approval and uses worker authentication',async()=>{
   await db.exec(`update private.catalog_publication set enabled=false;
    insert into public.requests(id,kind,name,email,title,specification) values(gen_random_uuid(),'print','Synthetic worker test','chromazen.zen+customer2@gmail.com','Synthetic worker test','{}');
    insert into private.notifications(entity_id,event) select id,'print.submitted' from public.requests where title='Synthetic worker test';
    update private.commerce_settings set email_enabled=true;
    select private.kick_notification_worker();`);
   assert.equal(await one('select count(*)::int as v from worker_wakeups'),3);
   await db.exec('update private.commerce_settings set email_enabled=false; select private.kick_notification_worker();');
   assert.equal(await one('select count(*)::int as v from worker_wakeups'),3);
  });
 }finally{await db.close();}
});
