import assert from "node:assert/strict";
import test from "node:test";
import { parseReceipt } from "../../src/requestReceipt.ts";

const receipt = { id: "10000000-0000-4000-8000-000000000001", kind: "print", receipt: "a".repeat(64) };
test("restores a receipt without trusting extra imported properties", () => {
  assert.deepEqual(parseReceipt(JSON.stringify({ ...receipt, admin: true, owner_id: "other" })), receipt);
});
test("supports orders and both service request kinds", () => {
  for (const kind of ["order", "print", "studio"]) assert.equal(parseReceipt(JSON.stringify({ ...receipt, kind })).kind, kind);
});
test("rejects malformed identities, missing credentials and invented roles", () => {
  for (const value of [null, [], {}, { ...receipt, id: "../admin" }, { ...receipt, receipt: "" },
    { ...receipt, receipt: "x".repeat(64) }, { ...receipt, receipt: 12 }, { ...receipt, kind: "admin" }]) {
    assert.throws(() => parseReceipt(JSON.stringify(value)));
  }
});
