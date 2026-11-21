import assert from "node:assert/strict";
import { loadEnv } from "vite";
const env = { ...loadEnv("production", process.cwd(), "VITE_"), ...process.env };
const origin = env.VITE_SUPABASE_URL;
assert.equal(new URL(origin).hostname,"mbilemzzpoxdwujyswfk.supabase.co");
const headers = { apikey:env.VITE_SUPABASE_PUBLISHABLE_KEY,"Content-Type":"application/json" };
async function call(command,data={}) {
  const r = await fetch(origin+"/functions/v1/chroma-api",{method:"POST",headers,body:JSON.stringify({action:"commercial",command,...data})});
  return { status:r.status, body:await r.json() };
}
const variant_id="048a3d2a-1214-4170-b84e-b7b2922a90ee";
for(const command of ["pricing-settings","pricing-preview","configure"]) assert.equal((await call(command)).status,403,command);
const options=await call("height-options",{variant_id});
assert.equal(options.status,200); assert.equal(options.body.enabled,false);
for(const key of Object.keys(options.body)) assert(["enabled","state","reference_height_mm","min_height_mm","max_height_mm","default_height_mm"].includes(key));
for(const height_mm of ["220","NaN","-1","999999"]) {
  const result=await call("height-quote",{variant_id,height_mm});assert.equal(result.status,409);
  assert.match(result.body.error,/reviewed quotation/);assert(!/(markup|infill|allocated_cost|components)/.test(result.body.error));
}
const r=await fetch(origin+"/rest/v1/rpc/height_quote",{method:"POST",headers,body:JSON.stringify({p_variant:variant_id,p_height:"220"})});
assert([401,403,404].includes(r.status),"Direct public SQL RPC must be denied");
console.log("PASS hosted pricing readiness, safe errors, anonymous admin denial and RPC isolation");
