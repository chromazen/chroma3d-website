import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createLocalDatabase} from './local_database.mjs';

test('customer quotation decline is request-bound, idempotent and cannot cancel accepted work',async t=>{
 const {db}=await createLocalDatabase();
 const one=async(sql,args=[])=>(await db.query(sql,args)).rows[0]?.v;
 const deny=async(sql,args,re)=>{await db.exec('savepoint expected');try{await assert.rejects(db.query(sql,args),re)}finally{await db.exec('rollback to savepoint expected')}};
 try{
  await db.exec('begin');const admin=await one('select user_id as v from private.admin_members');
  const customer=await one("select id as v from auth.users where email='chromazen.zen+customer2@gmail.com'");
  const request=await one("insert into public.requests(id,owner_id,kind,name,email,title,specification,status) values(gen_random_uuid(),$1,'print','PHASE6 QA','chromazen.zen+customer2@gmail.com','Synthetic quote decline','{}','quoted') returning id as v",[customer]);
  const quote=async(rev,status='issued',expiry='1 day')=>one("insert into private.request_quotes(request_id,revision,status,snapshot,valid_until,production,terms,created_by) values($1,$2,$3,'{}',now()+$4::interval,'{}','Synthetic quotation, not a contract',$5) returning id as v",[request,rev,status,expiry,admin]);
  let q=await quote(1);
  await t.test('ordinary users cannot call the privileged RPC directly',async()=>{
   for(const role of ['anon','authenticated'])assert.equal(await one("select has_function_privilege($1,'public.commercial_quote_decline(uuid,uuid,uuid,text)','execute') as v",[role]),false);
  });
  await t.test('wrong request, short reason and expired offer fail without state change',async()=>{
   await deny('select public.commercial_quote_decline(gen_random_uuid(),$1,$2,$3)',[q,customer,'Changes requested'],/no rows/);
   await deny('select public.commercial_quote_decline($1,$2,$3,$4)',[request,q,customer,'No'],/Describe/);
   await db.query("update private.request_quotes set valid_until=now()-interval '1 second' where id=$1",[q]);
   await deny('select public.commercial_quote_decline($1,$2,$3,$4)',[request,q,customer,'Change the size'],/unexpired/);
   await db.query("update private.request_quotes set valid_until=now()+interval '1 day' where id=$1",[q]);
  });
  await t.test('decline withdraws once, audits once and prevents later acceptance',async()=>{
   for(let i=0;i<2;i++)await db.query('select public.commercial_quote_decline($1,$2,$3,$4)',[request,q,customer,'Please review the requested finish']);
   assert.equal(await one('select status as v from private.request_quotes where id=$1',[q]),'withdrawn');
   assert.equal(await one("select count(*)::int as v from private.commercial_audit where area='quote_declined' and record_id=$1",[q]),1);
   assert.equal(await one("select count(*)::int as v from private.notifications where dedupe_key=$1",['quote:declined:'+q]),1);
   await deny('select public.commercial_quote_accept($1,$2,$3,null)',[request,q,customer],/expired or superseded/);
  });
  await t.test('accepted quotation remains immutable and is not withdrawn',async()=>{
   q=await quote(2,'accepted');
   await deny('select public.commercial_quote_decline($1,$2,$3,$4)',[request,q,customer,'Please cancel paid work'],/unaccepted/);
   assert.equal(await one('select status as v from private.request_quotes where id=$1',[q]),'accepted');
  });
  await db.exec('rollback');
 }finally{await db.close()}
});
