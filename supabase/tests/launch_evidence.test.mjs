import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {createLocalDatabase} from './local_database.mjs';
import {buildLaunchEvidenceSql} from '../../scripts/phase6-launch-evidence.mjs';
test('launch evidence, owner allocation and protected designation preserve release boundaries',async t=>{
 const {db,files}=await createLocalDatabase();const actor='10000000-0000-4000-8000-000000000001';
 const one=async sql=>(await db.query(sql)).rows[0]?.v;
 const evidence=JSON.parse(await readFile(new URL('./phase6-manufacturing-evidence.json',import.meta.url),'utf8'));
 try{
  assert.equal(files.length,38);
  await db.exec(`update auth.users set email='chromazen.zen@gmail.com' where id='${actor}';
   insert into public.categories(name) values('Sculpture') on conflict(name) do nothing;
   insert into public.products(slug,name,description,category_id) select slug,slug,'Synthetic launch configuration fixture',c.id from public.categories c cross join unnest(array['mahalakshmi','bhuvaneshwari','ram-darbar','lakshmi-narasimha','venkateshwara']) slug where c.name='Sculpture' on conflict(slug) do nothing;
   insert into public.variants(product_id,format,sku,price_minor) select p.id,f,p.slug||'-'||f,100 from public.products p cross join unnest(array['print','stl']) f where not exists(select 1 from public.variants v where v.product_id=p.id and v.format=f);
   insert into private.variant_commercial(variant_id) select id from public.variants on conflict do nothing;`);
  await db.exec(await readFile(new URL('../../scripts/phase6-commercial-config.sql',import.meta.url),'utf8'));
  const sql=buildLaunchEvidenceSql(evidence);
  const snapshot=async()=>one("select jsonb_build_object('editions',(select jsonb_agg(to_jsonb(v) order by id) from public.variants v),'gates',public.commercial_readiness()-'publishing'-'owner_evidence') as v");
  const baseline=await snapshot();
  await t.test('records recovered evidence and approved assumptions without changing prices or opening gates',async()=>{
   await db.exec(sql);assert.deepEqual(await snapshot(),baseline);
   assert.equal(await one("select planning_defaults->>'manufacturing_allocation' as v from private.commerce_settings"),'owner_order_v1');
   assert.equal(await one("select approved as v from private.cost_parameters"),false);
   assert.equal(await one("select maintenance_minor_per_hour+consumables_minor_per_hour+machine_minor_per_hour as v from private.cost_parameters"),3000);
   assert.equal(await one("select count(*)::int as v from private.variant_commercial where estimate_verified"),0);
   assert.equal(await one("select planning_defaults#>>'{grievance_officer,status}' as v from private.commerce_settings"),'pending_designation');
  });
  await t.test('repeat import cannot duplicate policy versions, audits or cost revisions',async()=>{
   const before=await one("select jsonb_build_array((select count(*) from private.policy_documents),(select count(*) from private.commercial_audit),(select revision from private.cost_parameters)) as v");
   await db.exec(sql);
   assert.deepEqual(await one("select jsonb_build_array((select count(*) from private.policy_documents),(select count(*) from private.commercial_audit),(select revision from private.cost_parameters)) as v"),before);
  });
  await t.test('official local quote evidence cannot activate the PIN or broaden serviceability',async()=>{
   const postal=await readFile(new URL('../../scripts/phase6-postage-evidence.sql',import.meta.url),'utf8');
   await db.exec(postal);await db.exec(postal);
   assert.equal(await one("select count(*)::int as v from private.shipping_pins"),1);
   assert.equal(await one("select serviceable and not approved as v from private.shipping_pins where pin='600033'"),true);
   assert.equal(await one("select (public.commercial_readiness()->>'shipping_ready')::boolean as v"),false);
   assert.equal(await one("select count(*)::int as v from private.commercial_audit where area='courier_evidence'"),1);
  });
  await t.test('designation needs typed contact data, evidence and trusted administrator membership',async()=>{
   const configure=async(g,who=actor)=>db.query("select public.commercial_configure('planning_defaults',$1,$2,'Synthetic designation validation only')",[{grievance_officer:g},who]);
   await assert.rejects(configure({status:'designated',email:'qa@example.invalid'}),/Formal grievance/);
   await assert.rejects(configure({status:'designated',name:false,email:'qa@example.invalid',designation_reference:'Synthetic explicit designation'}),/must be text/);
   await assert.rejects(configure({status:'pending_designation'},'10000000-0000-4000-8000-000000000002'),/Owner membership/);
   await configure({status:'designated',name:'Synthetic Officer',email:'qa@example.invalid',designation_reference:'Synthetic local-only explicit designation'});
   assert.equal(await one("select planning_defaults#>>'{grievance_officer,status}' as v from private.commerce_settings"),'designated');
   assert.equal(await one("select has_function_privilege('anon','public.commercial_configure(text,jsonb,uuid,text)','execute') or has_function_privilege('authenticated','public.commercial_configure_before_grievance(text,jsonb,uuid,text)','execute') as v"),false);
  });
  await t.test('native success below the bed or from a different source cannot be imported',async()=>{
   const bad=structuredClone(evidence),slug='bhuvaneshwari';
   assert.ok(bad[slug].generated_slice?.objects?.length,'Native slice evidence required for this executed check');
   bad[slug].generated_slice.objects[0].minimum_z_mm=-40;
   assert.throws(()=>buildLaunchEvidenceSql(bad),/Invalid slice binding/);
   bad[slug].generated_slice.objects[0].minimum_z_mm=0;bad[slug].generated_slice.source_sha256='0'.repeat(64);
   assert.throws(()=>buildLaunchEvidenceSql(bad),/Invalid slice binding/);
  });
  await t.test('whole-job overhead occurs once and contingency excludes labour and finishing',async()=>{
   await db.exec(`update private.cost_parameters set approved=true,preparation_minutes=20,postprocess_minutes=0,finishing_minor=100,other_minor=0,rounding_minor=1,payment_fee_policy='excluded';`);
   const r=await one(`select private.cost_price('{"category":"customer_print","estimate_basis":"whole_job","quantity":3,"material":"PLA","material_g":100,"machine_hours":2,"plate_count":1,"estimate_verified":true}') as v`);
   assert.equal(r.components.material,10000);assert.equal(r.components.depreciation+r.components.maintenance+r.components.consumables,6000);
   assert.equal(r.components.overhead,5000);assert.equal(r.components.failure,1600);
   assert.equal(r.base_cost_minor,50400);assert.equal(r.target_pretax_minor,100800);
   assert.equal(r.markup_bps,10000);
   const rid=await one("insert into public.requests(id,kind,name,email,title,specification) values('10000000-0000-4000-8000-000000000099','print','Synthetic quote caller','qa@example.invalid','Synthetic caller','{\"material\":\"PLA\",\"quantity\":3}') returning id as v");
   const called=(await db.query("select private.print_request_cost($1,'{\"material\":\"PLA\",\"quantity\":3,\"estimate_basis\":\"whole_job\",\"material_g\":100,\"hours\":2,\"plate_count\":1,\"mass_includes_waste\":true,\"verified\":true,\"evidence\":\"Synthetic local caller\",\"package_weight_g\":300,\"package_longest_mm\":100}',null) as v",[rid])).rows[0].v;
   assert.equal(called.base_cost_minor,50400);assert.equal(called.components.overhead,5000);
  });
 }finally{await db.close();}
});
