// Isolated PostgreSQL/WASM only. No provider calls, mail, hosted writes or payments.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';
import { createLocalDatabase } from './local_database.mjs';

test('Phase 6 proposed commercial inputs, financial arithmetic and approval isolation', async t => {
  const { db, files } = await createLocalDatabase();
  const value = async (sql, args = []) => (await db.query(sql, args)).rows[0]?.value;
  const baseline = async () => value(`select jsonb_build_object('prices',(select jsonb_agg(jsonb_build_array(id,price_minor,available) order by id) from public.variants),
   'business',(select to_jsonb(b) from private.business_profile b),'live',(select live_enabled from private.commerce_settings),'costs',(select to_jsonb(c) from private.cost_parameters c)) as value`);
  const cost = p => value('select private.planning_cost($1::jsonb) as value', [JSON.stringify(p)]);
  const reject = async (sql, args, pattern) => { await db.exec('savepoint expected_failure');
    try { await assert.rejects(db.query(sql, args), pattern); } finally { await db.exec('rollback to savepoint expected_failure'); }
  };
  try {
    assert.equal(files.length, 38);
    await db.exec(await readFile(new URL('../../scripts/phase6-catalogue.sql', import.meta.url), 'utf8'));
    await db.exec(`insert into public.products(slug,name,description,category_id) select 'ram-darbar','Ram Darbar QA','Synthetic fixture',id from public.categories limit 1;
     insert into public.variants(product_id,format,sku,price_minor) select id,'print','QA-RAM-P',0 from public.products where slug='ram-darbar';
     insert into public.variants(product_id,format,sku,price_minor) select id,'stl','QA-RAM-S',0 from public.products where slug='ram-darbar';
     insert into public.digital_assets(variant_id,path,filename,version,bytes,sha256)
      select v.id,'phase6-isolated-fixture/source.stl','synthetic.stl',1,284,repeat('a',64) from public.variants v join public.products p on p.id=v.product_id where p.slug='mahalakshmi' and v.format='stl';
     update public.variants set price_minor=case format when 'print' then 219900 else 59900 end,available=true where product_id=(select id from public.products where slug='mahalakshmi');`);
    const before = await baseline();
    const config = await readFile(new URL('../../scripts/phase6-commercial-config.sql', import.meta.url), 'utf8');
    const drafts = await readFile(new URL('../../scripts/phase6-policy-drafts.sql', import.meta.url), 'utf8');
    await db.exec(config); await db.exec(drafts);
    const actor = await value('select user_id as value from private.admin_members');
    await t.test('all 38 migrations replay and configuration preserves every effective price and gate', async () => {
      assert.deepEqual(await baseline(), before);
      const c = await value('select planning_defaults as value from private.commerce_settings');
      assert.equal(c.production_approved, false); assert.equal(c.target_margin_bps, 4000);
      assert.equal(c.machine_depreciation_minor_per_hour + c.machine_maintenance_minor_per_hour, 3000);
      assert.equal(await value('select bool_and(not approved) as value from private.tax_rules'), true);
      assert.equal(await value('select count(*)::int as value from private.shipping_pins'), 0);
      assert.equal(await value('select bool_and(not approved) as value from private.policy_documents'), true);
    });
    await t.test('five products have independent physical/STL proposals and no invented validation', async () => {
      const rows = (await db.query(`select p.slug,v.format,c.release_review as r,c.reference_height_mm,c.material_g,c.estimate_verified,c.rights_verified
       from private.variant_commercial c join public.variants v on v.id=c.variant_id join public.products p on p.id=v.product_id where c.release_review<>'{}'`)).rows;
      assert.equal(rows.length, 10);
      const prices = { mahalakshmi: [219900,59900], bhuvaneshwari: [249900,69900], 'ram-darbar':[499900,129900], 'lakshmi-narasimha':[299900,89900], venkateshwara:[279900,79900] };
      for (const row of rows) { assert.equal(row.r.proposed_price_minor, prices[row.slug][row.format === 'print' ? 0 : 1]); assert.equal(row.r.commercial_approved,false);
        assert.equal(row.r.physical_rights_approved,false); assert.equal(row.r.digital_rights_approved,false); assert.equal(row.rights_verified,false);
        if(row.format==='print') { assert.equal(row.estimate_verified,false); assert.equal(row.material_g,null); assert.equal(row.reference_height_mm,null); }
      }
      assert.equal(rows.find(r=>r.slug==='ram-darbar'&&r.format==='print').r.historical_slice.verified,false);
      for(const slug of ['lakshmi-narasimha','venkateshwara']) assert.match(rows.find(r=>r.slug===slug&&r.format==='print').r.physical_validation,/owner_confirmed_complete/);
    });
    await t.test('repeat configuration does not overwrite edits or duplicate policies/audit', async () => {
      const snapshot = () => value(`select jsonb_build_object('reviews',(select jsonb_agg(to_jsonb(c) order by variant_id) from private.variant_commercial c),
       'audit',(select count(*) from private.commercial_audit),'policies',(select count(*) from private.policy_documents)) as value`);
      const state = await snapshot(); await db.exec(config); await db.exec(drafts); assert.deepEqual(await snapshot(),state);
    });
    await db.exec('begin');
    const job = { material_g:100, machine_hours:2, active_minutes:30, finishing_minutes:20, packages:1, packaging:'standard', sliced_contingency_included:false };
    await t.test('40% margin, whole-job mass/time, separate labour/finishing and one overhead', async () => {
      const r = await cost(job);
      assert.deepEqual(r.components,{ material:10000,machine:6000,labour:7500,finishing:5000,packaging:7500,overhead:5000,contingency:1600 });
      assert.equal(r.base_cost_minor,42600);assert.equal(r.target_pretax_minor,71000);assert.equal(r.provisional,true);assert.equal(r.payable,false);
      assert.equal(r.contribution_variable_cost_minor,31927);assert.equal(r.contribution_reference_pretax_minor,53212);
      assert.equal(r.premium_engine,'retained_80_100_markup');assert.equal(r.contribution_review_complete,false);
      const multi = await cost({...job,packages:3});assert.equal(multi.components.material,10000);assert.equal(multi.components.machine,6000);assert.equal(multi.components.overhead,5000);assert.equal(multi.components.packaging,22500);
      assert.equal((await cost({...job,sliced_contingency_included:true})).components.contingency,0);
      const low=await cost({...job,reference_price_minor:59000,output_gst_bps:1800});
      assert.equal(low.reference_revenue_ex_gst_minor,50000);assert.equal(low.price_review_required,true);
      assert.equal(low.reference_contribution_margin_bps,3614.6);assert.equal(low.contribution_review_required,true);
      assert.deepEqual(await baseline(),before);
    });
    await t.test('gateway fees solve gross-margin equation on GST-inclusive receipt with explicit ITC', async () => {
      for(const recoverable of [true,false]) {
        const r = await cost({...job,include_gateway_fee:true,output_gst_bps:1800,fee_gst_recoverable:recoverable});
        const fee=0.02*1.18*(recoverable?1:1.18);
        assert.ok(r.target_pretax_minor*0.60>=42600+Math.ceil(r.target_pretax_minor*fee));
        assert.ok((r.target_pretax_minor-1)*0.60<42600+Math.ceil((r.target_pretax_minor-1)*fee));
      }
      await reject('select private.planning_cost($1::jsonb)',[JSON.stringify({...job,include_gateway_fee:true})],/State the provisional output GST/);
    });
    await t.test('incomplete/nonfinite/invalid job inputs fail closed', async () => {
      for(const change of [{active_minutes:null},{machine_hours:-1},{packages:1.5},{packaging:'unknown'},{sliced_contingency_included:null},{material_g:'NaN'}])
        await reject('select private.planning_cost($1::jsonb)',[JSON.stringify({...job,...change})],/required|Declare|Numeric|invalid/i);
    });
    const zone = await value(`select id as value from private.shipping_zones where name='Chennai / local'`);
    const parcel = (weight,dims={length_cm:20,width_cm:10,height_cm:10},units=1,planning=true) => value('select private.parcel_charge($1,$2,$3::jsonb,$4,$5) as value',[zone,weight,JSON.stringify(dims),units,planning]);
    await t.test('proposed order-level bands at exact 1/2/3 kg boundaries and volumetric weight', async () => {
      for(const [g,price] of [[1000,8900],[1000.01,12900],[2000,12900],[2000.01,16900],[3000,16900]]) assert.equal((await parcel(g)).rate_minor,price);
      const r=await parcel(100,{length_cm:30,width_cm:20,height_cm:10});assert.equal(r.chargeable_weight_g,1200);assert.equal(r.rate_minor,12900);
    });
    await t.test('unapproved bands, unknown packing, oversize/heavy and multi-item parcels require review', async () => {
      const sql='select private.parcel_charge($1,$2,$3::jsonb,$4,$5)';
      for(const [g,dims,units,planning,pattern] of [[500,{},1,true,/packing/],[500,{length_cm:41,width_cm:10,height_cm:10},1,true,/dimensions/],
        [3000.01,{length_cm:10,width_cm:10,height_cm:10},1,true,/weight bands/],[500,{length_cm:10,width_cm:10,height_cm:10},2,true,/packing/],
        [500,{length_cm:10,width_cm:10,height_cm:10},1,false,/approval/]]) await reject(sql,[zone,g,JSON.stringify(dims),units,planning],pattern);
    });
    await t.test('anonymous/customers cannot invoke proposals/configuration and edited approval flags stay false', async () => {
      for(const role of ['anon','authenticated']) for(const fn of ['public.commercial_planning_preview(jsonb)','public.commercial_admin_read()','public.commercial_configure(text,jsonb,uuid,text)'])
        assert.equal(await value('select has_function_privilege($1,$2,\'execute\') as value',[role,fn]),false);
      await reject('select public.commercial_configure($1,$2::jsonb,$3,$4)',['planning_defaults','{}','10000000-0000-4000-8000-000000000002','Unrelated customer cannot configure'],/Owner membership/);
      const r=await value('select public.commercial_configure($1,$2::jsonb,$3,$4) as value',['planning_defaults','{"production_approved":true}',actor,'Synthetic attempt to elevate a proposal']);
      assert.equal(r.production_approved,false);assert.deepEqual(await baseline(),before);
    });
    await t.test('private drafts contain actual owner direction, respect upstream rights and stay unpublished', async () => {
      const r=await value(`select body as value from private.policy_documents where slug='returns' order by version desc limit 1`);
      assert.match(r,/48 hours/);assert.match(r,/never an absolute requirement/);assert.match(r,/statutory rights/);
      assert.equal(await value(`select count(*)::int as value from private.policy_documents where approved`),0);
      const pub=await value('select public.commercial_public() as value');assert.equal(pub.policies.length,0);
    });
    await t.test('edits cannot inherit confirmed price/height status or change effective catalogue prices', async () => {
      const id=await value(`select v.id as value from public.variants v join public.products p on p.id=v.product_id where p.slug='ram-darbar' and v.format='print'`);
      const r=await value('select public.commercial_configure($1,$2::jsonb,$3,$4) as value',['release_review',JSON.stringify({variant_id:id,target_height_mm:180,proposed_price_minor:490000}),actor,'Synthetic revised proposal; never approve']);
      assert.equal(r.height_status,'proposed_revision');assert.equal(r.price_status,'proposed_revision');assert.equal(r.commercial_approved,false);
      assert.deepEqual(await baseline(),before);
    });
    await db.exec('rollback');
    await t.test('cart uses server-side parcel bands and never trusts a browser shipping charge', async () => {
      await db.exec('begin');
      try {
        await db.exec(`update private.variant_commercial set release_review='{}';`);
        let sql=await readFile(new URL('./commercial_configuration.sql',import.meta.url),'utf8');
        await db.exec(sql.replace(/^begin;\s*$/m,'').replace(/rollback;\s*$/,''));
        await db.exec(`update private.shipping_zones set approved=true,parcel_limits=parcel_limits||'{"courier_verified":true,"rounding_step_g":500}' where name='Chennai / local';
         update private.shipping_pins set zone_id=(select id from private.shipping_zones where name='Chennai / local') where pin='600033';
         update private.variant_commercial set package_weight_g=1200,manual_shipping=false,rights_verified=true,release_review='{"packed_length_cm":20,"packed_width_cm":10,"packed_height_cm":10}'
         where variant_id=(select v.id from public.variants v join public.products p on p.id=v.product_id where p.slug='mahalakshmi' and v.format='print');`);
        const variant=await value(`select v.id as value from public.variants v join public.products p on p.id=v.product_id where p.slug='mahalakshmi' and v.format='print'`);
        const cart={items:[{variant_id:variant,quantity:1}],billing:{address:'Synthetic QA address',city:'QA',pin:'600033',state_code:'33',country:'IN'},shipping:{pin:'600033',address:'Synthetic QA address',city:'QA'},shipping_rate_minor:1};
        const r=await value('select public.commercial_cart($1::jsonb) as value',[JSON.stringify(cart)]);
        assert.equal(r.shipping_rate_minor,12900);assert.equal(r.total_minor,24700);
        await db.exec(`update private.variant_commercial set rights_verified=false where variant_id='${variant}'`);
        await reject('select public.commercial_cart($1::jsonb)',[JSON.stringify(cart)],/Physical model rights/);
      } finally {await db.exec('rollback');}
      assert.deepEqual(await baseline(),before);
    });
    await t.test('normal catalogue/print/studio, quote expiry, Test capture/refund, invoices and fulfilment run with rollback-only approvals', async () => {
      await db.exec('begin');
      try {
        // Explicit synthetic fixture, not a commercial rights approval.
        await db.exec(`update private.variant_commercial set release_review='{}';`);
        let sql=await readFile(new URL('./commercial_configuration.sql',import.meta.url),'utf8');
        sql=sql.replace(/^begin;\s*$/m,'').replace(/rollback;\s*$/,'');
        await db.exec(sql);await db.exec(await readFile(new URL('./commercial_operations.sql',import.meta.url),'utf8'));
      } finally {await db.exec('rollback');}
      assert.deepEqual(await baseline(),before);
    });
  } finally {await db.close();}
});
