import { test } from "node:test";
import assert from "node:assert/strict";
import { testPaymentLabel } from "../../src/paymentStatus.ts";

test("test captures and refunds never display the unpaid real-money ledger status", () => {
  assert.equal(testPaymentLabel("Awaiting payment", true, 0, 59900), "Paid (Test Mode)");
  assert.equal(testPaymentLabel("unpaid", true, 20000, 59900), "Partially refunded (Test Mode)");
  assert.equal(testPaymentLabel("unpaid", true, 59900, 59900), "Refunded (Test Mode)");
});
test("real and unconfirmed orders retain their existing status", () => {
  for (const status of ["Awaiting payment", "Verified", "Refunded", "Cancelled"])
    assert.equal(testPaymentLabel(status, false, 0, 59900), status);
  assert.equal(testPaymentLabel("Awaiting payment", undefined, 0, 59900), "Awaiting payment");
});
