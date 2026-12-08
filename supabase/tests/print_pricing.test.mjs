// Replays the complete local history, then checks the unchanged commercial baseline.
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {createLocalDatabase} from './local_database.mjs';
let preserved;
const snapshot=async db=>(await db.query(`select jsonb_build_object('prices',(select jsonb_agg(to_jsonb(v) order by id) from public.variants v), 'gates',public.commercial_readiness()) as state`)).rows[0].state;
let db;
try {
 const local=await createLocalDatabase(async (db,file)=>{
  if(file.endsWith('_reviewed_print_material_quantity.sql')) {
      await db.exec(`
        insert into public.categories(name) values('LOCAL QA ONLY');
        insert into public.products(slug,name,description,category_id) select 'qa-price-preservation','LOCAL QA ONLY','Synthetic price preservation fixture',id from public.categories where name='LOCAL QA ONLY';
        insert into public.variants(product_id,format,sku,price_minor) select id,'print','QA-PRINT',219900 from public.products where slug='qa-price-preservation';
        insert into public.variants(product_id,format,sku,price_minor) select id,'stl','QA-STL',59900 from public.products where slug='qa-price-preservation';
      `);
   preserved=await snapshot(db);
  }
 });
 db=local.db;
 assert.equal(local.files.length,29);
 assert.deepEqual(await snapshot(db),preserved,'Migration changed existing prices or launch gates');
 console.log(`PASS replayed ${local.files.length} migrations on isolated PostgreSQL/WASM`);
 await db.exec(await readFile(new URL('./print_pricing.sql',import.meta.url),'utf8'));
 console.log('PASS material, quantity, quotation approval, payment gates and private-data isolation');
 console.log('Tested Phase 5 migration SHA-256 '+local.hashes['20261121163417_reviewed_print_material_quantity.sql']);
} catch(error) {console.error(error.message);if(error.where)console.error(error.where);process.exitCode=1;} finally {await db?.close();}
