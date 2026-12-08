import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {test} from 'node:test';
import {createLocalDatabase} from './local_database.mjs';

test('Phase 6 catalogue update preserves existing prices, source files and approval gates', async()=>{
 const {db}=await createLocalDatabase();
 try {
  const snapshot=async()=>(await db.query(`select jsonb_build_object('variants',(select jsonb_agg(to_jsonb(v) order by id) from public.variants v where product_id in(select id from public.products where slug in('mahalakshmi','bhuvaneshwari','adiyogi'))),'sources',(select count(*) from public.digital_assets),'business',(select to_jsonb(b) from private.business_profile b),'commerce',(select to_jsonb(c) from private.commerce_settings c)) as value`)).rows[0].value;
  const before=await snapshot();
  const sql=await readFile(new URL('../../scripts/phase6-catalogue.sql',import.meta.url),'utf8');
  await db.exec(sql);
  assert.deepEqual(await snapshot(),before);
  const result=await db.query(`select p.slug,p.status,p.sample,count(distinct v.id)::int as editions,count(distinct m.id)::int as media,bool_and(v.price_minor=0 and not v.available) as gated from public.products p join public.variants v on v.product_id=p.id join public.product_media m on m.product_id=p.id where p.slug in('lakshmi-narasimha','venkateshwara') group by p.id order by p.slug`);
  assert.equal(result.rows.length,2);
  for(const row of result.rows){assert.equal(row.status,'published');assert.equal(row.sample,false);assert.equal(row.editions,2);assert.equal(row.media,3);assert.equal(row.gated,true);}
  assert.equal((await db.query(`select status from public.products where slug='adiyogi'`)).rows[0].status,'draft');
  await assert.rejects(db.exec(sql),/already exists/);
  await db.exec('rollback');
  assert.deepEqual(await snapshot(),before);
 } finally {await db.close();}
});
