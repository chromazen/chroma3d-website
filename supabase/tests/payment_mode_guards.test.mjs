import {test}from'node:test';import assert from'node:assert/strict';import{createLocalDatabase}from'./local_database.mjs';
test('saved Test orders and milestones cannot become live payment requests after cutover',async()=>{
 const{db}=await createLocalDatabase();const one=async(sql,args=[])=>(await db.query(sql,args)).rows[0]?.v;
 const deny=async(sql,args)=>{await db.exec('savepoint denied');try{await assert.rejects(db.query(sql,args),/mode|Test fixture/)}finally{await db.exec('rollback to savepoint denied')}};
 try{
  await db.exec('begin');const actor=await one('select user_id as v from private.admin_members');
  const order=await one("insert into public.orders(id,name,email,total_minor,commercial_snapshot) values(gen_random_uuid(),'PHASE6 QA','chromazen.zen+customer2@gmail.com',1000,'{\"mode\":\"test\",\"controlled_fixture\":true}') returning id as v");
  await deny("select public.commercial_payable($1,'live')",[order]);
  assert.equal(await one("select public.commercial_payable($1,'test') as v",[order]),true);
  const request=await one("insert into public.requests(id,kind,name,email,title,status,specification) values(gen_random_uuid(),'studio','PHASE6 QA','chromazen.zen+customer2@gmail.com','Synthetic manufacturing milestone','discussion','{}') returning id as v");
  const quote=await one("insert into private.request_quotes(request_id,revision,status,snapshot,valid_until,production,terms,created_by) values($1,1,'accepted','{\"mode\":\"test\",\"controlled_fixture\":true}',now()+interval '1 day','{}','Synthetic test terms only',$2) returning id as v",[request,actor]);
  const milestone=await one("insert into private.payment_milestones(quote_id,position,description,amount_minor,due_condition) values($1,1,'Synthetic advance',1000,'advance') returning id as v",[quote]);
  await deny("select public.commercial_service_order($1,$2,'live')",[request,milestone]);
  assert.equal(await one('select live_enabled as v from private.commerce_settings'),false);
  await db.exec('rollback');
 }finally{await db.close()}
});
