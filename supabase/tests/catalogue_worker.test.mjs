import assert from 'node:assert/strict';
import {test} from 'node:test';
import {dispatchCatalogue} from '../functions/chroma-notifications/catalogue.ts';
import {createLocalDatabase} from './local_database.mjs';

test('catalogue worker sends one request and retries only acknowledgement',async()=>{
 let posts=0,acks=0;
 const rpc=async name=>name==='catalogue_worker_claim'?{revision:3,url:'https://api.vercel.com/v1/integrations/deploy/prj_D2Ln8B0ll10T9JqVhTAs6HCwqMZK/TESTONLY'}:++acks===1?Promise.reject(Error('DB interrupted')):true;
 const r=await dispatchCatalogue(rpc,async()=>{posts++;return Response.json({job:{state:'PENDING'}})});
 assert.equal(posts,1);assert.equal(acks,2);assert.equal(r.state,'build_requested');assert.ok(!JSON.stringify(r).includes('TESTONLY'));
});
test('uncertain provider result is held for reconciliation without an automatic resend',async()=>{
 let posts=0;const states=[];
 const r=await dispatchCatalogue(async(name,args)=>name==='catalogue_worker_claim'?{revision:4,url:'https://api.vercel.com/v1/integrations/deploy/prj_D2Ln8B0ll10T9JqVhTAs6HCwqMZK/TESTONLY'}:(states.push(args),true),async()=>{posts++;throw Error('timeout')});
 assert.equal(posts,1);assert.equal(states[0].p_status,null);assert.equal(r.state,'reconciliation_required');
});
test('database claim prevents duplicate dispatch and never retries an unknown revision',async()=>{
 const{db}=await createLocalDatabase();
 const one=async(sql,args=[])=>(await db.query(sql,args)).rows[0]?.v;
 try{
  await db.exec('begin');
  const actor=await one('select user_id as v from private.admin_members');
  await db.query('select public.commercial_hook($1,$2,$3,true)',['https://api.vercel.com/v1/integrations/deploy/prj_D2Ln8B0ll10T9JqVhTAs6HCwqMZK/TESTONLY','codex/phase4-premium-pricing',actor]);
  const claim=await one('select public.catalogue_worker_claim() as v');assert.ok(claim);
  assert.equal(await one('select public.catalogue_worker_claim() as v'),null);
  assert.equal(await one('select public.catalogue_worker_finish($1,null) as v',[claim.revision]),true);
  assert.equal(await one('select public.catalogue_worker_claim() as v'),null);
  await db.exec('update private.catalog_publication set revision=revision+1;');
  const next=await one('select public.catalogue_worker_claim() as v');assert.equal(next.revision,claim.revision+1);
  await db.query('select public.catalogue_worker_finish($1,200)',[next.revision]);
  assert.equal(await one('select public.catalogue_worker_claim() as v'),null);
  for(const role of ['anon','authenticated'])assert.equal(await one("select has_function_privilege($1,'public.catalogue_worker_claim()','execute') as v",[role]),false);
  await db.exec('rollback');
 }finally{await db.close()}
});
