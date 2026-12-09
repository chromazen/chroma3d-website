import assert from 'node:assert/strict';
import {test,before,after,beforeEach,afterEach} from 'node:test';
import {readFile} from 'node:fs/promises';
import {stripTypeScriptTypes} from 'node:module';
import {runInNewContext} from 'node:vm';
import {createHash,webcrypto} from 'node:crypto';
import {createLocalDatabase} from './local_database.mjs';
import {Invalid} from '../functions/chroma-api/errors.ts';
import {challengeProof,newReceiptSecret,sealChallenge,verificationCode,openChallenge} from '../functions/chroma-api/receiptCrypto.ts';
import {renderQueuedNotification} from '../functions/chroma-notifications/messages.ts';
const owner='10000000-0000-4000-8000-000000000001', customer='10000000-0000-4000-8000-000000000002';
const email='chromazen.zen+customer1@gmail.com', key='a1'.repeat(32), now='2030-01-01T00:00:00.000Z';
const hash=value=>createHash('sha256').update(value).digest('hex');
const legacy='20000000-0000-4000-8000-000000000001', orphan='20000000-0000-4000-8000-000000000002';
let db,api,root,credential,context;
const source=await readFile(new URL('../functions/chroma-api/receiptRecovery.ts',import.meta.url),'utf8');
const compiled=stripTypeScriptTypes(source.replace(/^import[^\n]*\n/gm,'').replace(/^export /gm,''));
const runtime={Invalid,digest:async s=>hash(s),uuid:v=>{if(typeof v!=='string'||!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(v))throw new Invalid('Invalid identifier');return v;},
 challengeProof,newReceiptSecret,sealChallenge,verificationCode,crypto:webcrypto,performance,setTimeout};
api=runInNewContext(compiled+';receiptOperation',runtime);
async function rpc(name,args={}) {
 assert(/^[a-z_]+$/.test(name));
 const keys=Object.keys(args);assert(keys.every(k=>/^p_[a-z_]+$/.test(k)));
 try {const result=await db.query('select public.'+name+'('+keys.map((k,i)=>k+'=> $'+(i+1)).join(',')+') as data',keys.map(k=>args[k]!==null&&typeof args[k]==='object'?JSON.stringify(args[k]):args[k]));return {data:result.rows[0].data,error:null};}
 catch(error){return {data:null,error:{message:error.message,code:error.code}};}
}
async function direct(name,args){const result=await rpc(name,args);if(result.error)throw Error(result.error.message);return result.data;}
async function clock(time){assert(!Number.isNaN(Date.parse(time)));await db.exec(`create or replace function private.receipt_clock() returns timestamptz language sql volatile set search_path='' as $$select '${new Date(time).toISOString()}'::timestamptz$$;`);}
async function sqlFailure(sql,pattern){await db.exec('savepoint rejected');let failure;try{await db.exec(sql);}catch(error){failure=error;}await db.exec('rollback to rejected;release rejected');assert(failure&&pattern.test(failure.message),'Expected a protected SQL operation to fail');}
async function request(override={}){return api({command:'request',reference:root,email,...override},context);}
async function state(id=root,secret=credential){return direct('guest_receipt_status',{p_id:id,p_hash:hash(secret)});}
async function trust(action='verify_identity'){return direct('guest_receipt_admin',{p_id:root,p_actor:owner,p_action:action,p_reason:'Independent original correspondence and email ownership verified',p_verified:true});}
async function queuedCode(challenge){const row=(await db.query("select * from private.notifications where event='receipt.verification' and payload->>'challenge_id'=$1",[challenge])).rows[0];assert(row,'Expected one locally queued verification');return {row,code:await openChallenge(key,challenge,row.recipient,row.payload.sealed_challenge)};}
async function verify(challenge,code){return api({command:'verify',challenge_id:challenge,code},context);}
const rejected=error=>error.status===403;
before(async()=>{
 const local=await createLocalDatabase(async(db,file)=>{
  if(file.endsWith('_guest_receipt_lifecycle.sql'))await db.exec(`
   insert into public.requests(id,kind,name,email,title,specification,status,created_at) values('${legacy}','print','Local legacy','${email}','Legacy fixture','{}','submitted','2026-01-01Z');
   insert into private.receipts values('${legacy}','${hash('legacy fixture')}',repeat('b',64)),('${orphan}',repeat('c',64),repeat('d',64));
  `);
 });db=local.db;assert.equal(local.files.length,36);
});
after(async()=>{await db?.close();});
beforeEach(async()=>{
 await db.exec('begin');await clock(now);root=webcrypto.randomUUID();credential=newReceiptSecret();
 await db.query("insert into public.requests(id,kind,name,email,title,specification,status) values($1,'print','Local guest',$2,'Private local fixture','{\"material\":\"PLA\",\"quantity\":1}','submitted')",[root,email]);
 await db.query('insert into private.receipts(id,secret_hash,payload_hash) values($1,$2,$3)',[root,hash(credential),hash('fixture')]);
 context={db:{rpc},user:null,admin:false,network:hash('local test network'),secret:key,minimumMs:0,
 rate:async(k,n)=>{if(!await direct('workflow_rate',{p_key:k,p_limit:n}))throw new Invalid('Rate limited',429);}};
});
afterEach(async()=>{await db.exec('rollback');});

test('server issuance is exactly 90 UTC days; opening access does not extend it',async()=>{
 const first=await state();assert.equal(first.status,'active');assert.equal(Date.parse(first.issued_at),Date.parse(now));assert.equal(Date.parse(first.expires_at)-Date.parse(first.issued_at),90*86400000);
 for(let i=0;i<4;i++)await state();
 const row=(await db.query('select * from private.receipts where id=$1',[root])).rows[0];assert.equal(new Date(row.expires_at).getTime(),Date.parse(first.expires_at));
 const audits=(await db.query("select count(*)::integer n from private.commercial_audit where record_id=$1 and after_data->>'event'='receipt_accessed'",[root])).rows[0];assert.equal(audits.n,1);
});
test('exact expiry rejects access, while the millisecond before expiry remains valid',async()=>{
 const expiry=(await state()).expires_at;await clock(new Date(Date.parse(expiry)-1));assert.equal((await state()).status,'active');
 await clock(expiry);assert.equal((await state()).status,'expired');await clock(new Date(Date.parse(expiry)+1));assert.equal((await state()).status,'expired');
 assert((await db.query('select id from public.requests where id=$1',[root])).rows.length===1);
});
test('legacy creation timestamps are preserved and unknown origins fail closed',async()=>{
 const row=(await db.query('select issued_at,expires_at from private.receipts where id=$1',[legacy])).rows[0];
 assert.equal(new Date(row.issued_at).toISOString(),'2026-01-01T00:00:00.000Z');assert.equal(new Date(row.expires_at)-new Date(row.issued_at),90*86400000);
 assert.equal(await direct('receipt_matches',{p_id:orphan,p_hash:'c'.repeat(64)}),false);
});
test('valid or stolen receipt alone cannot authorize renewal; untrusted identity gets a generic response',async()=>{
 const result=await request({receipt:credential});assert(result.message.includes('If this request is eligible'));
 assert.equal((await db.query('select count(*)::integer n from private.receipt_challenges where request_id=$1',[root])).rows[0].n,0);
 await assert.rejects(verify(result.challenge_id,'12345678'),rejected);
});
test('wrong email, nonexistent reference and restricted recipient cannot redirect recovery',async()=>{
 await trust();const a=await request({email:'attacker@example.invalid'}),b=await request({reference:webcrypto.randomUUID()}),c=await request();
 assert.equal(a.message,b.message);assert.equal(b.message,c.message);
 const row=(await queuedCode(c.challenge_id)).row;assert.equal(row.recipient,email);
 assert.equal((await db.query('select count(*)::integer n from private.receipt_challenges where request_id=$1',[root])).rows[0].n,1);
});
test('verified recovery works without the old receipt and after its expiry; rotation invalidates the old generation',async()=>{
 await trust();await clock((await state()).expires_at);const challenge=await request();const {code}=await queuedCode(challenge.challenge_id);
 const next=await verify(challenge.challenge_id,code);assert.equal(next.generation,2);assert.equal(Date.parse(next.expires_at)-Date.parse(next.issued_at),90*86400000);
 assert.equal((await state()).status,'unavailable');assert.equal((await state(root,next.receipt)).status,'active');
 const stored=(await db.query('select secret_hash from private.receipts where id=$1',[root])).rows[0];assert(stored.secret_hash===hash(next.receipt)&&stored.secret_hash!==next.receipt);
 await assert.rejects(verify(challenge.challenge_id,code),rejected);
});
test('five wrong or malformed attempts lock a challenge even when the correct code is later presented',async()=>{
 await trust();const challenge=await request(),{code}=await queuedCode(challenge.challenge_id);
 for(let i=0;i<5;i++)await assert.rejects(verify(challenge.challenge_id,i===0?'malformed':(code==='00000000'?'11111111':'00000000')),rejected);
 await assert.rejects(verify(challenge.challenge_id,code),rejected);
 const row=(await db.query('select attempts,invalidated_at from private.receipt_challenges where id=$1',[challenge.challenge_id])).rows[0];assert.equal(row.attempts,5);assert(row.invalidated_at);
});
test('default challenge lasts ten minutes, allows five attempts and fails at its exact deadline',async()=>{
 await trust();const challenge=await request(),{code}=await queuedCode(challenge.challenge_id);
 const row=(await db.query('select issued_at,expires_at,max_attempts from private.receipt_challenges where id=$1',[challenge.challenge_id])).rows[0];
 assert.equal(new Date(row.expires_at)-new Date(row.issued_at),600000);assert.equal(row.max_attempts,5);
 await clock(row.expires_at);await assert.rejects(verify(challenge.challenge_id,code),rejected);
});
test('revocation blocks reads, child order credentials and self-service recovery; restoration never reactivates old credentials',async()=>{
 await trust();const challenge=await request(),{code}=await queuedCode(challenge.challenge_id);
 const child=webcrypto.randomUUID();await db.query("insert into public.orders(id,name,email,total_minor,request_id) values($1,'Local child',$2,100,$3)",[child,email,root]);
 await db.query('insert into private.receipts(id,secret_hash,payload_hash) values($1,$2,$3)',[child,hash(credential),hash('child')]);assert.equal((await state(child)).status,'active');
 await direct('guest_receipt_admin',{p_id:root,p_actor:owner,p_action:'revoke',p_reason:'Local authorized administrator revocation',p_verified:false});
 assert.equal((await state()).status,'unavailable');assert.equal((await state(child)).status,'unavailable');await assert.rejects(verify(challenge.challenge_id,code),rejected);
 const denied=await request();assert.equal((await db.query('select count(*)::integer n from private.receipt_challenges where id=$1',[denied.challenge_id])).rows[0].n,0);
 await trust('restore');assert.equal((await state()).status,'unavailable');
 const recovery=await request(),fresh=await queuedCode(recovery.challenge_id),next=await verify(recovery.challenge_id,fresh.code);
 assert.equal((await state(child,credential)).status,'unavailable');assert.equal((await state(child,next.receipt)).status,'active');
});
test('single-engine simultaneous verification calls produce one usable replacement (not independent connections)',async()=>{
 await trust();const challenge=await request(),{code}=await queuedCode(challenge.challenge_id);
 const outcomes=await Promise.allSettled([verify(challenge.challenge_id,code),verify(challenge.challenge_id,code)]);
 const successes=outcomes.filter(v=>v.status==='fulfilled');assert.equal(successes.length,1);assert.equal(successes[0].value.generation,2);
 assert.equal((await state(root,successes[0].value.receipt)).status,'active');assert.equal((await state()).status,'unavailable');
});
test('a new challenge supersedes old messages and is strictly bound to its own request',async()=>{
 await trust();const a=await request(),old=await queuedCode(a.challenge_id),b=await request(),fresh=await queuedCode(b.challenge_id);
 await assert.rejects(verify(a.challenge_id,old.code),rejected);
 // Bind the proof to the old challenge even if randomly generated codes happen to match.
 assert.equal((await direct('guest_receipt_verify',{p_challenge:b.challenge_id,p_proof:await challengeProof(key,a.challenge_id,old.code),p_new_hash:hash(newReceiptSecret()),p_network:context.network})).ok,false);
 assert.equal(await direct('guest_receipt_mail_current',{p_id:webcrypto.randomUUID(),p_challenge:b.challenge_id}),false);
 await assert.rejects(renderQueuedNotification(old.row,true,key,(id,c)=>direct('guest_receipt_mail_current',{p_id:id,p_challenge:c})),/UNAVAILABLE/);
 const unrelated=webcrypto.randomUUID();
 const next=await api({command:'verify',challenge_id:b.challenge_id,code:fresh.code,id:unrelated,owner_id:customer},context);assert.equal(next.id,root);
 assert.equal((await state(unrelated,next.receipt)).status,'unavailable');
});
test('queued mail encrypts the code, mock SMTP receives the branded verification, and audit excludes all credentials',async()=>{
 await trust();const challenge=await request(),{row,code}=await queuedCode(challenge.challenge_id);
 assert(!JSON.stringify(row).includes('"'+code+'"'));const inbox=[];const transport={sendMail:async m=>{inbox.push(m);return {accepted:[m.to]};}};
 const message=await renderQueuedNotification(row,true,key,(id,c)=>direct('guest_receipt_mail_current',{p_id:id,p_challenge:c}));
 const result=await transport.sendMail(message);assert.equal(result.accepted[0],email);assert(message.text.includes(code)&&message.subject.startsWith('[TEST]'));
 const next=await verify(challenge.challenge_id,code);
 const audit=JSON.stringify((await db.query("select * from private.commercial_audit where area='guest_receipt'")).rows);
 assert(!audit.includes(credential)&&!audit.includes(next.receipt)&&!audit.includes(code));assert.equal(inbox.length,1);
 const publicState=await api({command:'status',id:root,receipt:next.receipt},context);assert(!JSON.stringify(publicState).includes('hash'));
});
test('recovery issuance throttles by request, identity and network without changing public response shape',async()=>{
 await trust();const results=[];for(let i=0;i<4;i++)results.push(await request());assert(results.every(r=>r.message===results[0].message));
 assert.equal((await db.query('select count(*)::integer n from private.receipt_challenges where request_id=$1',[root])).rows[0].n,3);
 assert.equal((await db.query('select count(*)::integer n from private.receipt_challenges where request_id=$1 and consumed_at is null and invalidated_at is null',[root])).rows[0].n,1);
});
test('admin actions require MFA context and privileged RPCs/audit rows remain closed to customers',async()=>{
 for(const user of [null,customer,owner])await assert.rejects(api({command:'admin',id:root,operation:'revoke',reason:'Local attempted privilege escalation'}, {...context,user,admin:false}),e=>e.status===403);
 await sqlFailure(`select public.guest_receipt_admin('${root}','${customer}','revoke','Unrelated customer must never administer',false)`,/Owner required/);
 await db.exec('set local role anon');await sqlFailure(`select public.guest_receipt_status('${root}','${hash(credential)}')`,/permission denied/);await db.exec('reset role');
 await db.exec('set local role authenticated');await sqlFailure('select * from private.receipt_challenges',/permission denied/);await sqlFailure('delete from private.commercial_audit',/permission denied/);await db.exec('reset role');
 await sqlFailure("update private.commercial_audit set reason='edited' where area='guest_receipt'",/append-only/);
 const adminState=await api({command:'admin-status',id:root},{...context,user:owner,admin:true});assert(!JSON.stringify(adminState).includes(hash(credential)));
});

test('server clock and issuance trigger ignore client-provided dates and generations',async()=>{
 const id=webcrypto.randomUUID();await db.query("insert into private.receipts(id,secret_hash,payload_hash,issued_at,expires_at,generation) values($1,$2,$3,'2050-01-01Z','2050-04-01Z',99)",[id,hash(newReceiptSecret()),hash('fixture')]);
 const row=(await db.query('select issued_at,expires_at,generation from private.receipts where id=$1',[id])).rows[0];assert.equal(new Date(row.issued_at).getTime(),Date.parse(now));assert.equal(Number(row.generation),1);
});
test('authenticated requests retain UUID ownership instead of acquiring a guest recovery grant',async()=>{
 await db.query('update public.requests set owner_id=$1 where id=$2',[customer,root]);
 const result=await request();assert.equal((await db.query('select count(*)::integer n from private.receipt_challenges where id=$1',[result.challenge_id])).rows[0].n,0);
 const admin=await api({command:'admin-status',id:root},{...context,user:owner,admin:true});assert.equal(admin.account_owned,true);
});
test('restoration and trust changes require an independent ownership attestation',async()=>{
 await sqlFailure(`select public.guest_receipt_admin('${root}','${owner}','verify_identity','No independent ownership proof was supplied',false)`,/Independently verify/);
 await trust();await direct('guest_receipt_admin',{p_id:root,p_actor:owner,p_action:'revoke',p_reason:'Local deliberate security revocation',p_verified:false});
 await sqlFailure(`select public.guest_receipt_admin('${root}','${owner}','verify_identity','Trying to skip an explicit restoration',true)`,/Explicit administrator restoration/);
});
test('identity and network quotas apply across multiple request references',async()=>{
 const seed=async(address)=>{root=webcrypto.randomUUID();await db.query("insert into public.requests(id,kind,name,email,title,specification,status) values($1,'studio','Local guest',$2,'Quota fixture','{}','submitted')",[root,address]);await db.query('insert into private.receipts(id,secret_hash,payload_hash) values($1,$2,$3)',[root,hash(newReceiptSecret()),hash('quota')]);await trust();};
 for(let i=0;i<6;i++){await seed(email);await request();}
 assert.equal((await db.query('select count(*)::integer n from private.receipt_challenges')).rows[0].n,5);
 // Start a separate synthetic network window; previous identity is already throttled.
 context.network=hash('another local network');
 await db.exec('update private.receipt_policy set identity_hour_limit=20');
 const addresses=['chromazen.zen@gmail.com','chromazen.zen+customer2@gmail.com'];
 for(let i=0;i<11;i++){const address=addresses[i%2];await seed(address);await request({email:address});}
 assert.equal((await db.query("select count(*)::integer n from private.receipt_challenges c join public.requests r on r.id=c.request_id where email<>$1",[email])).rows[0].n,10);
});
test('reviewed challenge policy is configurable without changing the 90-day credential lifetime',async()=>{
 await api({command:'policy',reason:'Local reviewed challenge policy for security tests',data:{challenge_seconds:120,max_attempts:2,request_hour_limit:2,identity_hour_limit:4,network_hour_limit:6}},{...context,user:owner,admin:true});
 await trust();const a=await request(),{code}=await queuedCode(a.challenge_id);const row=(await db.query('select issued_at,expires_at,max_attempts from private.receipt_challenges where id=$1',[a.challenge_id])).rows[0];
 assert.equal(new Date(row.expires_at)-new Date(row.issued_at),120000);assert.equal(row.max_attempts,2);
 const next=await verify(a.challenge_id,code);assert.equal(Date.parse(next.expires_at)-Date.parse(next.issued_at),90*86400000);
});
test('single-engine revocation racing verification leaves no usable receipt',async()=>{
 await trust();const challenge=await request(),{code}=await queuedCode(challenge.challenge_id);
 const results=await Promise.allSettled([verify(challenge.challenge_id,code),api({command:'admin',id:root,operation:'revoke',reason:'Local revocation racing with an in-flight verification'},{...context,user:owner,admin:true})]);
 assert.equal((await state()).status,'unavailable');for(const result of results)if(result.status==='fulfilled'&&result.value.receipt)assert.equal((await state(root,result.value.receipt)).status,'unavailable');
});
test('verification ciphertext is identity-bound, tamper-resistant and never exposed by generic request responses',async()=>{
 await trust();const challenge=await request(),{row}=await queuedCode(challenge.challenge_id);
 await assert.rejects(openChallenge(key,challenge.challenge_id,'attacker@example.invalid',row.payload.sealed_challenge),/UNAVAILABLE/);
 await assert.rejects(openChallenge('b2'.repeat(32),challenge.challenge_id,email,row.payload.sealed_challenge),/UNAVAILABLE/);
 assert(!JSON.stringify(challenge).includes('sealed')&&!JSON.stringify(challenge).includes('proof'));
 const malformed=await request({reference:'../admin',email:'not-an-email'});assert.equal(malformed.message,challenge.message);
 const unconfigured=await api({command:'request',reference:root,email},{...context,secret:undefined});assert.equal(unconfigured.message,challenge.message);
});
test('lifecycle audits include all security transitions without raw credentials and cannot be edited',async()=>{
 await state();await clock((await state()).expires_at);await state();await request();await trust();
 const challenge=await request(),{code}=await queuedCode(challenge.challenge_id);await assert.rejects(verify(challenge.challenge_id,code==='00000000'?'11111111':'00000000'),rejected);
 await verify(challenge.challenge_id,code);await direct('guest_receipt_admin',{p_id:root,p_actor:owner,p_action:'revoke',p_reason:'Local security audit transition revocation',p_verified:false});await trust('restore');
 const rows=(await db.query("select after_data from private.commercial_audit where record_id=$1 and area='guest_receipt'",[root])).rows,events=rows.map(r=>r.after_data.event);
 for(const event of ['receipt_issued','receipt_accessed','receipt_expired','receipt_renewal_requested','receipt_verification_succeeded','receipt_verification_failed','receipt_renewed','receipt_replaced','receipt_revoked','receipt_recovery_denied','receipt_admin_restored'])assert(events.includes(event),'Missing audit event '+event);
 await sqlFailure("delete from private.commercial_audit where area='guest_receipt'",/append-only/);
});

test('protected reads, private file grants and retry uploads are rejected immediately after revocation',async()=>{
 await direct('guest_receipt_admin',{p_id:root,p_actor:owner,p_action:'revoke',p_reason:'Local end-to-end request guard test',p_verified:false});
 const source=await readFile(new URL('../functions/chroma-api/index.ts',import.meta.url),'utf8');
 let handler,uploads=0,grants=0;
 const client={rpc,auth:{getUser:async()=>({data:{user:null}})},from:table=>({select:()=>({eq:(_field,id)=>({maybeSingle:async()=>({data:(await db.query('select * from public.'+table+' where id=$1',[id])).rows[0]??null,error:null})})})}),
  storage:{from:()=>({upload:async()=>{uploads++;throw Error('UNEXPECTED_UPLOAD');},createSignedUrl:async()=>{grants++;throw Error('UNEXPECTED_GRANT');}})}};
 const field=(v,max,label,required=true)=>{if(v==null&&!required)return '';if(typeof v!=='string'||v.length>max||required&&!v.trim())throw new Invalid('Invalid '+label);return v.trim();};
 runInNewContext(stripTypeScriptTypes(source.replace(/^import[\s\S]*?from ["'][^"']+["'];\s*/gm,'') ),{
  Deno:{env:{get:name=>({SUPABASE_URL:'https://local.invalid',SUPABASE_SERVICE_ROLE_KEY:'local-service-fixture',SUPABASE_ANON_KEY:'local-public-fixture'}[name])},serve:fn=>{handler=fn;}},
  createClient:()=>client,Invalid,receiptOperation:api,digest:async v=>hash(v),field,uuid:runtime.uuid,requireValue:(value,message)=>{if(!value)throw new Invalid(message);},
  inspectFile:async file=>({filename:file.name,hash:hash('local file'),bytes:file.size,ext:'pdf'}),
  paymentKeys:()=>null,crypto:webcrypto,Request,Response,TransformStream,FormData,File,URL,TextEncoder,Uint8Array,
 });
 for(const action of ['read','request-file']) {
  const response=await handler(new Request('https://local.invalid/functions/v1/chroma-api',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({action,id:root,kind:'print',receipt:credential,file_id:webcrypto.randomUUID()})}));
  assert.equal(response.status,404);assert.equal(response.headers.get('cache-control'),'no-store');
 }
 const form=new FormData();form.set('data',JSON.stringify({action:'submit',kind:'studio',id:root,receipt:credential,name:'Local fixture',email,title:'Local retry fixture',specification:{idea:'Local-only private design reference',reference:'',requirements:'',budget:'',timeline:''}}));
 form.append('file',new File(['Local fixture'],'reference.pdf',{type:'application/pdf'}));
 const response=await handler(new Request('https://local.invalid/functions/v1/chroma-api',{method:'POST',body:form}));
 assert.equal(response.status,404);assert.equal(uploads,0);assert.equal(grants,0);
});
