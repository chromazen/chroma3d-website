// Generate a rollback-only hosted acceptance script from the existing SQL tests.
// Run only using the private project-validating runner. No live-mode block is included.
import {readFile,writeFile} from 'node:fs/promises';
import {resolve,relative,isAbsolute,sep} from 'node:path';
const path=process.argv[2];const outside=path?relative(resolve('.'),resolve(path)):'';
if(!path||!isAbsolute(path)||!(isAbsolute(outside)||outside==='..'||outside.startsWith('..'+sep)))throw Error('Choose a private SQL output outside the repository');
const configuration=await readFile(new URL('./commercial_configuration.sql',import.meta.url),'utf8');
const operations=await readFile(new URL('./commercial_operations.sql',import.meta.url),'utf8');
const cutoff=operations.indexOf(' update private.commerce_settings set live_enabled=true');
const printAt=operations.lastIndexOf(' insert into private.tax_rules(',operations.indexOf("values('QA-rollback-printing'"));
if(cutoff<0||printAt<cutoff)throw Error('Existing fixture boundaries changed; review before execution');
let tests=configuration.replace(/^begin;\s*$/m,'').replace(/rollback;\s*$/,'')+'\n'+operations.slice(0,cutoff)+operations.slice(printAt);
tests=tests.replaceAll("p.slug='mahalakshmi'","p.slug='phase6-qa-rollback'");
if(/live_enabled\s*=\s*true|record_gateway_capture\('live'|commercial_service_order\([^;]*'live'/i.test(tests))throw Error('Live-mode simulation must never reach the hosted script');
const snapshot=`jsonb_build_object('prices',(select jsonb_agg(jsonb_build_array(v.id,v.price_minor,v.available) order by v.id) from public.variants v join public.products p on p.id=v.product_id where p.slug not like 'phase6-qa-%'),
 'costs',(select to_jsonb(c) from private.cost_parameters c),'approvals',(select jsonb_build_array(tax_approved,invoice_approved) from private.business_profile),
 'mode',(select jsonb_build_array(live_enabled,email_test_mode) from private.commerce_settings),
 'records',jsonb_build_array((select count(*) from public.orders),(select count(*) from public.requests),(select count(*) from private.request_quotes),(select count(*) from private.notifications)))`;
const seed=`
do $$begin
 if (select live_enabled from private.commerce_settings) or (select trade_name from private.business_profile)<>'Chroma3D'
 or not exists(select 1 from auth.users where lower(email)='chromazen.zen+customer2@gmail.com' and email_confirmed_at is not null) then raise exception 'Dedicated development acceptance baseline required';end if;
end$$;
insert into public.categories(name) values('PHASE6 ROLLBACK QA');
insert into public.products(slug,name,description,category_id) select 'phase6-qa-rollback','PHASE6 QA rollback-only synthetic print','No actual product or manufacturing claim',id from public.categories where name='PHASE6 ROLLBACK QA';
insert into public.variants(product_id,format,sku,price_minor) select id,'print','PHASE6-ROLLBACK-PRINT',11800 from public.products where slug='phase6-qa-rollback';
insert into public.variants(product_id,format,sku,price_minor) select id,'stl','PHASE6-ROLLBACK-STL',0 from public.products where slug='phase6-qa-rollback';
insert into public.product_media(product_id,kind,path,alt,is_primary) select p.id,'photo','phase6-rollback-only/'||p.id||'/placeholder.webp','Synthetic metadata placeholder, never exposed outside this rolled-back SQL fixture',true from public.products p where p.slug='phase6-qa-rollback';
update public.products set status='published',sample=false where slug='phase6-qa-rollback';
`;
await writeFile(path,`-- Explicit development test; temporary approvals are visible only inside this transaction.
-- Financial captures below are SQL fixtures, NOT provider payments. No live mode or real email.
\\set ON_ERROR_STOP on
select md5((${snapshot})::text) as phase6_before_hash \\gset
begin;
set local statement_timeout='60s';
${seed}
${tests}
rollback;
select 1/(md5((${snapshot})::text)=:'phase6_before_hash')::int as prices_approvals_and_records_unchanged;
`,{encoding:'utf8',mode:0o600});
console.log('Prepared hosted Test-only commerce assertions; live simulation excluded and final rollback mandatory');
