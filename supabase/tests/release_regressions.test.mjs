// Local SQL only. Platform HTTP/Cron/SMTP are inert; all fixture data rolls back.
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {createLocalDatabase} from './local_database.mjs';

// Original-source identities checked against the four local STLs and hosted asset
// metadata during Phase 6 preflight. Geometry/slice estimates in the SQL remain
// explicitly synthetic; no calibration or commercial approval is made by this test.
const sources = [
 ['ram-darbar','Anjaneya.stl',25000084,'534dee974b3047713b0822159c2e55332c273c25fb6a031fa6ecc6686bd05d1d'],
 ['ram-darbar','Lakshmana.stl',24998284,'994f270ccf9cb6517a4a3c5bd64c2aba8b35a405a2ad97ab1189e0df2896d339'],
 ['ram-darbar','Rama.stl',24987084,'4f97c472fc7b75eb095b7d3afc18c751acde98824224beeb6ddd483bc1014518'],
 ['ram-darbar','Sita.stl',25000084,'ff3dd0a101bfd843cb5fcd6a9087ae1394b76f3de7e386ba853d719ed3e2e632'],
 ['mahalakshmi','Goddess Mahalakshmi.stl',24990384,'8314e176362ea5e97a635f49f86e0c466f7bc4fb908e5ef2fa9a3634988167fb'],
];
const {db}=await createLocalDatabase();
const state=async()=>(await db.query(`select jsonb_build_object('gates',public.commercial_readiness(),'prices',(select jsonb_agg(to_jsonb(v) order by id) from public.variants v),'assets',(select count(*) from public.digital_assets)) as value`)).rows[0].value;
const before=await state();
async function seed() {
 await db.exec(`insert into public.categories(name) values('PHASE 6 ROLLBACK ONLY');
 insert into public.products(slug,name,description,category_id)
 select 'ram-darbar','Ram Darbar QA fixture','Synthetic isolated regression fixture',id from public.categories where name='PHASE 6 ROLLBACK ONLY';
 insert into public.variants(product_id,format,sku,price_minor) select id,'print','PHASE6-RAM-PRINT',0 from public.products where slug='ram-darbar';
 insert into public.variants(product_id,format,sku,price_minor) select id,'stl','PHASE6-RAM-STL',0 from public.products where slug='ram-darbar';`);
 for(const [slug,filename,bytes,sha256] of sources)await db.query(`insert into public.digital_assets(variant_id,path,filename,version,bytes,sha256)
 select v.id,$2,$3,1,$4,$5 from public.variants v join public.products p on p.id=v.product_id where p.slug=$1 and v.format='stl'`,[slug,'phase6-rollback-only/'+slug+'/'+filename,filename,bytes,sha256]);
 await db.exec(`insert into public.product_media(product_id,kind,path,alt,is_primary)
 select id,'photo','3eba5127-86ba-40b0-823c-bf032cf4400d/5509b58c-7362-4ac1-b328-64deb161f8d1.webp','Existing Ram Darbar front render; rollback fixture only',true from public.products where slug='ram-darbar';
 update public.products set status='published',published_at=now(),sample=false where slug='ram-darbar';
 insert into private.variant_commercial(variant_id) select id from public.variants on conflict(variant_id) do nothing;
 update public.variants set price_minor=case format when 'print' then 219900 else 59900 end,available=true where product_id=(select id from public.products where slug='mahalakshmi');`);
}
try {
 for(const name of ['commercial_operations.sql','premium_pricing.sql']) {
  await db.exec('begin');
  try {
   await seed();
   let sql=await readFile(new URL('./'+(name==='commercial_operations.sql'?'commercial_configuration.sql':name),import.meta.url),'utf8');
   sql=sql.replace(/^begin;\s*$/m,'').replace(/rollback;\s*$/,'');
   if(name==='commercial_operations.sql')sql+='\n'+await readFile(new URL('./'+name,import.meta.url),'utf8');
   await db.exec(sql);
   console.log('PASS '+name+' with complete isolated source/manufacturing fixtures');
  } finally {await db.exec('rollback');}
  assert.deepEqual(await state(),before,'Fixture leaked a catalogue price, source asset or approval change');
 }
 console.log('PASS fixture rollback preserves catalogue prices and every launch approval gate');
} catch(error) {console.error(error.message);if(error.where)console.error(error.where);process.exitCode=1;} finally {await db.close();}
