import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createLocalDatabase} from './local_database.mjs';

test('synthetic Test Mode entitlements are isolated, verified and revoked by processed full refund', async t=>{
 const {db}=await createLocalDatabase();
 const scalar=async(sql,args=[])=>(await db.query(sql,args)).rows[0]?.v;
 const admin=await scalar('select user_id as v from private.admin_members');
 const customer=await scalar("select id as v from auth.users where email='chromazen.zen+customer2@gmail.com'");
 const sourceHash='d9f7eaee72968fca51befad30f26dad9ec7d8bd13479ffefff14d49f06f3ea7e';
 const reject=async(sql,args,re)=>{await db.exec('savepoint deny');try{await assert.rejects(db.query(sql,args),re)}finally{await db.exec('rollback to savepoint deny')}};
 try{
  await db.exec('begin');
  const category=await scalar("insert into public.categories(name) values('PHASE6 PRIVATE QA') returning id as v");
  const product=await scalar("insert into public.products(slug,name,description,category_id) values('phase6-qa-synthetic','PHASE6 QA - never sell','Synthetic tetrahedron; no production inventory',$1) returning id as v",[category]);
  const variant=await scalar("insert into public.variants(product_id,format,sku,price_minor,available) values($1,'stl','PHASE6-QA-STL',1000,false) returning id as v",[product]);
  const asset=await scalar("insert into public.digital_assets(variant_id,path,filename,version,bytes,sha256) values($1,'phase6-acceptance/synthetic.stl','PHASE6-SYNTHETIC-TEST-ONLY.stl',1,284,$2) returning id as v",[variant,sourceHash]);
  const order=async(name,controlled=true)=>{
   const id=await scalar("insert into public.orders(id,owner_id,name,email,total_minor) values(gen_random_uuid(),$1,$2,'chromazen.zen+customer2@gmail.com',1000) returning id as v",[customer,name]);
   await db.query("insert into public.order_items(order_id,variant_id,product_name,sku,format,quantity,unit_minor) values($1,$2,'Synthetic QA asset','PHASE6-QA-STL','stl',1,1000)",[id,variant]);
   await db.query("update public.orders set commercial_snapshot=$2::jsonb where id=$1",[id,JSON.stringify({mode:'test',controlled_fixture:controlled,normal_checkout_accepted:false,total_minor:1000})]);return id;
  };
  await t.test('registration requires the known synthetic bytes, private path and owner membership',async()=>{
   await reject('insert into private.acceptance_assets(asset_id,path,sha256,bytes,registered_by) values($1,$2,$3,284,$4)',[asset,'genuine/source.stl',sourceHash,admin],/check constraint|Only an owner/);
   await reject('insert into private.acceptance_assets(asset_id,path,sha256,bytes,registered_by) values($1,$2,$3,284,$4)',[asset,'phase6-acceptance/synthetic.stl',sourceHash,customer],/Only an owner/);
   await db.query('insert into private.acceptance_assets(asset_id,path,sha256,bytes,registered_by) values($1,$2,$3,284,$4)',[asset,'phase6-acceptance/synthetic.stl',sourceHash,admin]);
  });
  const paid=await order('PHASE6 CONTROLLED QA');let entitlement;
  await t.test('unpaid fixture has no entitlement; server-recorded Test capture grants one synthetic file only',async()=>{
   assert.equal(await scalar('select count(*)::int as v from public.order_downloads($1)',[paid]),0);
   await db.query("select public.record_gateway_capture('test',$1,'pay_QASynthetic',1000,'INR',0)",[paid]);
   entitlement=await scalar('select id as v from public.order_downloads($1)',[paid]);assert.ok(entitlement);
   assert.equal(await scalar('select mode as v from private.entitlements where id=$1',[entitlement]),'test');
   assert.equal(await scalar('select public.authorize_download($1,$2) as v',[paid,entitlement]),'phase6-acceptance/synthetic.stl');
   assert.equal(await scalar('select payment_status as v from public.orders where id=$1',[paid]),'unpaid');
  });
  await t.test('unregistered ordinary Test purchases still grant no genuine downloads',async()=>{
   const ordinary=await order('PHASE6 ORDINARY QA',false);
   await db.query("select public.record_gateway_capture('test',$1,'pay_QAOrdinary',1000,'INR',0)",[ordinary]);
   assert.equal(await scalar('select count(*)::int as v from public.order_downloads($1)',[ordinary]),0);
  });
  await t.test('duplicate captures do not duplicate entitlement; partial refund preserves access',async()=>{
   await db.query("select public.record_gateway_capture('test',$1,'pay_QASynthetic',1000,'INR',0)",[paid]);
   assert.equal(await scalar('select count(*)::int as v from public.order_downloads($1)',[paid]),1);
   await db.exec("select public.record_gateway_refund('test','rfnd_QASyntheticPartial','pay_QASynthetic',200,'INR',1000,200)");
   assert.equal(await scalar('select count(*)::int as v from public.order_downloads($1)',[paid]),1);
  });
  const other=await order('PHASE6 SECOND PURCHASE');
  await db.query("select public.record_gateway_capture('test',$1,'pay_QASyntheticOther',1000,'INR',0)",[other]);
  await t.test('full refund denies future links without revoking an unrelated purchase',async()=>{
   await db.exec("select public.record_gateway_refund('test','rfnd_QASyntheticFull','pay_QASynthetic',800,'INR',1000,1000)");
   assert.equal(await scalar('select count(*)::int as v from public.order_downloads($1)',[paid]),0);
   await reject('select public.authorize_download($1,$2)',[paid,entitlement],/no rows/);
   assert.equal(await scalar('select count(*)::int as v from public.order_downloads($1)',[other]),1);
  });
  await t.test('expiry, changed source identity and mode prevent access; customers cannot manage registry',async()=>{
   for(const role of ['anon','authenticated'])assert.equal(await scalar("select has_table_privilege($1,'private.acceptance_assets','insert') as v",[role]),false);
   await db.exec('savepoint identity');await db.query("update public.digital_assets set sha256=repeat('b',64) where id=$1",[asset]);
   assert.equal(await scalar('select count(*)::int as v from public.order_downloads($1)',[other]),0);await db.exec('rollback to savepoint identity');
   await db.query("update private.acceptance_assets set expires_at=now()-interval '1 second' where asset_id=$1",[asset]);
   assert.equal(await scalar('select count(*)::int as v from public.order_downloads($1)',[other]),0);
  });
  await db.exec('rollback');
 }finally{await db.close()}
});
