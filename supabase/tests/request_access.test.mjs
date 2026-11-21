// Exercise the unchanged production authorization function with local database doubles.
// This does not create Auth users or call hosted Supabase.
import assert from "node:assert/strict";
import test from "node:test";
import { readFile } from "node:fs/promises";
import { stripTypeScriptTypes } from "node:module";
import { runInNewContext } from "node:vm";
import { createHash, webcrypto } from "node:crypto";
import { Invalid } from "../functions/chroma-api/errors.ts";

const api = await readFile(new URL("../functions/chroma-api/index.ts", import.meta.url), "utf8");
const backend = await readFile(new URL("../../src/backend.ts", import.meta.url), "utf8");
function extract(source, start, end, name, context) {
  const begin = source.indexOf(start), finish = source.indexOf(end, begin);
  assert(begin >= 0 && finish > begin, `Cannot locate production ${name}`);
  return runInNewContext(stripTypeScriptTypes(source.slice(begin, finish)) + `;${name}`, context);
}
const digest = value => createHash("sha256").update(value).digest("hex");
const makeReceipt = extract(backend, "function makeReceipt(", "export function receipts(", "makeReceipt", { crypto: webcrypto });
const u1 = "customer-one", u2 = "customer-two";
const guest = makeReceipt("print"), otherGuest = makeReceipt("studio");
const hashes = new Map([[guest.id, digest(guest.receipt)], [otherGuest.id, digest(otherGuest.receipt)]]);
const records = new Map([
  [guest.id, { id: guest.id, owner_id: null }],
  [otherGuest.id, { id: otherGuest.id, owner_id: null }],
  ["owned-print", { id: "owned-print", owner_id: u1 }],
  ["owned-studio", { id: "owned-studio", owner_id: u1 }],
]);
const owned = extract(api, "async function owned(", "async function publish(", "owned", {
  Invalid, digest,
  checked: result => result.data,
  db: { from: () => ({ select: () => ({ eq: (_key, id) => ({ maybeSingle: async () => ({ data: records.get(id) }) }) }) }) },
  rpc: async (name, args) => { assert.equal(name, "receipt_matches"); return hashes.get(args.p_id) === args.p_hash; },
});
const anonymous = { user: null, admin: false }, unrelated = { user: u2, admin: false };
const denied = error => error.status === 404 && error.message === "Record unavailable";

test("receipt generation uses 32 crypto-random bytes and unpredictable record IDs", () => {
  const values = Array.from({ length: 256 }, () => makeReceipt("print"));
  assert.equal(new Set(values.map(v => v.receipt)).size, 256);
  assert.equal(new Set(values.map(v => v.id)).size, 256);
  for (const value of values) { assert.match(value.receipt, /^[a-f0-9]{64}$/); assert.match(value.id, /^[a-f0-9-]{36}$/); }
});
test("anonymous and unrelated customers cannot read owned print or studio requests", async () => {
  for (const auth of [anonymous, unrelated]) for (const id of ["owned-print", "owned-studio"]) {
    await assert.rejects(owned("requests", id, auth, undefined), denied);
    hashes.set(id, digest(guest.receipt));
    await assert.rejects(owned("requests", id, auth, guest.receipt), denied);
  }
});
test("guest credentials authorize exactly one guest record", async () => {
  assert.equal((await owned("requests", guest.id, anonymous, guest.receipt)).id, guest.id);
  await assert.rejects(owned("requests", otherGuest.id, anonymous, guest.receipt), denied);
  for (const value of [undefined, "", "0".repeat(64), guest.receipt.slice(1)]) {
    await assert.rejects(owned("requests", guest.id, anonymous, value), denied);
  }
});
test("authenticated owners read their records without a guest credential", async () => {
  for (const id of ["owned-print", "owned-studio"]) assert.equal((await owned("requests", id, { user: u1, admin: false }, undefined)).id, id);
});
test("server-side receipt hash invalidation immediately rejects a previously valid copy", async () => {
  const saved = hashes.get(guest.id);
  hashes.set(guest.id, digest(makeReceipt("print").receipt));
  await assert.rejects(owned("requests", guest.id, anonymous, guest.receipt), denied);
  hashes.set(guest.id, saved);
});

const identities = {
  customer: { user: u2, access: "denied" },
  ownerAAL1: { user: "owner", access: "mfa_required" },
  ownerAAL2: { user: "owner", access: "admin" },
};
const identity = extract(api, "async function identity(", "function limitedBody(", "identity", {
  Invalid, publicKey: "public-fixture", url: "https://example.invalid",
  checked: value => value.data,
  db: { auth: { getUser: async token => ({ data: { user: identities[token] ? { id: identities[token].user } : null }, error: !identities[token] }) } },
  createClient: (_url, _key, options) => ({ rpc: async name => {
    assert.equal(name, "admin_access");
    return { data: identities[options.global.headers.Authorization.slice(7)].access };
  } }),
});
test("expired sessions are rejected and admin access requires a verified AAL2 identity", async () => {
  await assert.rejects(identity(new Request("https://example.invalid", { headers: { authorization: "Bearer expired" } })), error => error.status === 401);
  for (const token of ["customer", "ownerAAL1", "ownerAAL2"]) {
    const result = await identity(new Request("https://example.invalid", { headers: { authorization: `Bearer ${token}` } }));
    assert.equal(result.user, identities[token].user);
    assert.equal(result.admin, token === "ownerAAL2");
  }
  const result = await identity(new Request("https://example.invalid"));
  assert.equal(result.user, null);
  assert.equal(result.admin, false);
});
