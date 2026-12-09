// Isolated SQL verification only: no provider requests, emails or hosted mutations.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {createLocalDatabase} from './local_database.mjs';
test('owner-approved fixed prices preserve availability, Mahalakshmi, GST and release gates',async t=>{
 const {db}=await createLocalDatabase();
 const one=async(sql)=>(await db.query(sql)).rows[0]?.v;
 try{
  await db.exec(`update auth.users set email='chromazen.zen@gmail.com' where id='10000000-0000-4000-8000-000000000001';
   update private.business_profile set state_code='33';
   insert into public.categories(name) values('Sculpture') on conflict(name) do nothing;
   insert into public.products(slug,name,description,category_id,status)
    select slug,slug,'Synthetic price-approval fixture only',c.id,'draft' from public.categories c cross join unnest(array['mahalakshmi','bhuvaneshwari','ram-darbar','lakshmi-narasimha','venkateshwara']) slug where c.name='Sculpture' on conflict(slug) do nothing;
   insert into public.variants(product_id,format,sku,price_minor,available)
    select p.id,f,p.slug||'-'||f,case when p.slug='mahalakshmi' then case f when 'print' then 219900 else 59900 end else 0 end,p.slug='mahalakshmi'
    from public.products p cross join unnest(array['print','stl']) f where not exists(select 1 from public.variants v where v.product_id=p.id and v.format=f);
   insert into public.digital_assets(variant_id,path,filename,version,bytes,sha256)
    select v.id,'owner-price-test/source.stl','Synthetic SQL metadata only.stl',1,284,repeat('a',64) from public.variants v join public.products p on p.id=v.product_id
    where p.slug='mahalakshmi' and v.format='stl' and not exists(select 1 from public.digital_assets a where a.variant_id=v.id);
   update public.variants v set price_minor=case when p.slug='mahalakshmi' then case v.format when 'print' then 219900 else 59900 end else 0 end,available=p.slug='mahalakshmi'
    from public.products p where p.id=v.product_id and p.slug in ('mahalakshmi','bhuvaneshwari','ram-darbar','lakshmi-narasimha','venkateshwara');
   insert into public.product_media(product_id,kind,path,alt,is_primary)
    select p.id,'photo','owner-price-test/'||p.id||'/placeholder.webp','Synthetic SQL metadata only; never rendered',true from public.products p
    where not exists(select 1 from public.product_media m where m.product_id=p.id and m.kind='photo' and m.is_primary);
   update public.products set status='published',sample=false where slug in ('mahalakshmi','bhuvaneshwari','ram-darbar','lakshmi-narasimha','venkateshwara');
   insert into private.variant_commercial(variant_id) select id from public.variants on conflict(variant_id) do nothing;
   update private.variant_commercial set price_approval='owner_approved',approval_note='Existing approved fixture price' where variant_id in(select v.id from public.variants v join public.products p on p.id=v.product_id where p.slug='mahalakshmi');`);
  await db.exec(await readFile(new URL('../../scripts/phase6-commercial-config.sql',import.meta.url),'utf8'));
  const sql=await readFile(new URL('../../scripts/phase6-owner-approved-prices.sql',import.meta.url),'utf8');
  const baseline=await one("select jsonb_build_object('gates',public.commercial_readiness()-'publishing'-'owner_evidence','costs',(select to_jsonb(c) from private.cost_parameters c)) as v");
  await t.test('sets exactly eight prices and fixed-price approvals without opening any other gate',async()=>{
   await db.exec(sql);
   const rows=(await db.query("select p.slug,v.format,v.price_minor,v.available,c.price_approval from public.variants v join public.products p on p.id=v.product_id join private.variant_commercial c on c.variant_id=v.id where p.slug in ('mahalakshmi','bhuvaneshwari','ram-darbar','lakshmi-narasimha','venkateshwara')")).rows;
   const expected={'mahalakshmi':[219900,59900],'bhuvaneshwari':[249900,69900],'ram-darbar':[499900,129900],'lakshmi-narasimha':[299900,89900],'venkateshwara':[279900,79900]};
   for(const r of rows){assert.equal(r.price_minor,expected[r.slug][r.format==='print'?0:1]);assert.equal(r.available,r.slug==='mahalakshmi');assert.equal(r.price_approval,'owner_approved');}
   assert.deepEqual(await one("select jsonb_build_object('gates',public.commercial_readiness()-'publishing'-'owner_evidence','costs',(select to_jsonb(c) from private.cost_parameters c)) as v"),baseline);
   assert.equal(await one("select count(*)::int as v from private.tax_rules where rate_bps=1800 and not approved"),2);
   assert.equal(await one("select count(*)::int as v from private.operational_evidence where kind in ('backup','restore')"),2);
  });
  await t.test('repeating the reviewed script creates no duplicate approvals or audit events',async()=>{
   const count=await one('select count(*)::int as v from private.commercial_audit');
   await db.exec(sql);assert.equal(await one('select count(*)::int as v from private.commercial_audit'),count);
  });
  await t.test('changed approved prices cause complete rollback instead of overwriting later work',async()=>{
   await db.exec("update public.variants v set price_minor=250000 from public.products p where p.id=v.product_id and p.slug='bhuvaneshwari' and v.format='print';");
   const count=await one('select count(*)::int as v from private.commercial_audit');
   await assert.rejects(db.exec(sql),/differs from the owner-approved proposal/);await db.exec('rollback');
   assert.equal(await one("select v.price_minor as v from public.variants v join public.products p on p.id=v.product_id where p.slug='bhuvaneshwari' and v.format='print'"),250000);
   assert.equal(await one('select count(*)::int as v from private.commercial_audit'),count);
  });
 }finally{await db.close();}
});
