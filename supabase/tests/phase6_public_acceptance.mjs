// Read-only public HTTP checks, pinned to the authorized testing deployment.
import assert from 'node:assert/strict';
import {readFile,writeFile} from 'node:fs/promises';
const origin='https://chroma3d-website.vercel.app';
const api='https://mbilemzzpoxdwujyswfk.supabase.co/functions/v1/chroma-api';
const env=Object.fromEntries((await readFile('.env.local','utf8')).split(/\r?\n/).filter(l=>l&&!l.startsWith('#')&&l.includes('=')).map(l=>[l.slice(0,l.indexOf('=')),l.slice(l.indexOf('=')+1).replace(/^['"]|['"]$/g,'')]));
assert.equal(env.VITE_SUPABASE_URL,'https://mbilemzzpoxdwujyswfk.supabase.co');
const results=[];
for(const path of ['/','/shop','/print','/studio','/account','/admin','/shop/mahalakshmi','/robots.txt','/sitemap.xml','/phase6-deliberately-not-found']){
 const r=await fetch(origin+path,{redirect:'error',signal:AbortSignal.timeout(20000)}),html=await r.text();
 assert.equal(r.status,path.includes('deliberately')?404:200,path);
 assert.match(r.headers.get('x-robots-tag')||'',/noindex/i,path);
 if(!path.endsWith('.txt')&&!path.endsWith('.xml')&&!['/account','/admin'].includes(path)&&!path.includes('deliberately'))assert.match(html,/<link[^>]*rel="canonical"[^>]*href="https:\/\/www\.chroma3d\.in\//i,path);
 if(path==='/robots.txt')assert.doesNotMatch(html,/Disallow:\s*\/\s*$/m);
 if(path==='/sitemap.xml'){assert.match(html,/mahalakshmi/);assert.doesNotMatch(html,/adiyogi|phase6-qa-|\/account|\/admin/);}
 results.push({check:path,status:r.status,noindex:true});
}
const post=async(data,path='',headers={})=>fetch(api+path,{method:'POST',headers:{'content-type':'application/json',apikey:env.VITE_SUPABASE_PUBLISHABLE_KEY,...headers},body:JSON.stringify(data),signal:AbortSignal.timeout(20000)});
for(const data of [
 {action:'read',kind:'order',id:'6f74dac0-df82-47a7-9ae1-59dec5ab34a6'},
 {action:'download',kind:'order',id:'6f74dac0-df82-47a7-9ae1-59dec5ab34a6',file_id:'2677bced-f49d-4264-a79e-a772f79e584a'},
 {action:'read',kind:'print',id:'479050d7-cc98-45c4-9b01-154be0fac3d5'},
 {action:'test-refund',id:'6f74dac0-df82-47a7-9ae1-59dec5ab34a6'},
 {action:'refresh-seo'},
]){const r=await post(data);assert.ok([401,403,404].includes(r.status),data.action);assert.match(r.headers.get('cache-control')||'',/no-store/);results.push({check:'anonymous '+data.action,status:r.status});}
for(const headers of [{},{'x-razorpay-signature':'0'.repeat(64)}]){const r=await post({event:'payment_link.paid',payload:{}},'/razorpay-webhook',headers);assert.ok([400,401,403].includes(r.status));results.push({check:Object.keys(headers).length?'incorrect webhook signature':'missing webhook signature',status:r.status});}
const result={checked_at:new Date().toISOString(),origin,passed:results.length,results};
if(process.argv[2])await writeFile(process.argv[2],JSON.stringify(result,null,2)+'\n');
console.log(JSON.stringify(result));
