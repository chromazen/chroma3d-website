import assert from "node:assert/strict";
import { loadEnv } from "vite";
const env = {
  ...loadEnv("production", process.cwd(), "VITE_"),
  ...process.env,
};
const url = env.VITE_SUPABASE_URL,
  key = env.VITE_SUPABASE_PUBLISHABLE_KEY;
assert.equal(new URL(url).hostname, "mbilemzzpoxdwujyswfk.supabase.co");
async function call(command, data = {}) {
  const r = await fetch(url + "/functions/v1/chroma-api", {
    method: "POST",
    headers: { apikey: key, "Content-Type": "application/json" },
    body: JSON.stringify({ action: "commercial", command, ...data }),
  });
  return { status: r.status, body: await r.json() };
}
const pub = await call("public");
assert.equal(pub.status, 200);
assert.equal(pub.body.policies.length, 0);
assert.equal(pub.body.test_mode, true);
assert(
  !JSON.stringify(pub.body).includes("gstin") &&
    !JSON.stringify(pub.body).includes("registered"),
);
for (const command of [
  "settings",
  "readiness",
  "configure",
  "operations",
  "issue-quote",
  "production",
  "dispatch",
  "invoice",
  "publishing-hook",
]) {
  const r = await call(command);
  assert.equal(r.status, 403, command);
}
const stranger = await call("request", {
  id: "00000000-0000-4000-8000-000000000001",
});
assert([403, 404].includes(stranger.status));
const cart = await call("cart", {
  data: {
    billing: {
      address: "QA fixture address",
      city: "Chennai",
      pin: "600033",
      state_code: "33",
    },
    items: [],
  },
});
assert.equal(cart.status, 409);
assert.match(cart.body.error, /pending owner approval/);
console.log(
  "PASS hosted approved-only content, Test Mode, admin denial, request isolation and incomplete-checkout gate",
);
