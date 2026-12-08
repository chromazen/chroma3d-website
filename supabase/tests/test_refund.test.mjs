import { test } from "node:test";
import assert from "node:assert/strict";
import { refundSandboxBalance, replaySandboxEvents } from "../functions/chroma-api/payments.ts";
import { createHmac } from "node:crypto";

const keys = { id: "rzp_test_fixture", secret: "fixture", webhook: "fixture" };
const order = { id: "00000000-0000-4000-8000-000000000001", total_minor: 59900, currency: "INR" };
const link = { id: "plink_Fixture", reference_id: "C3T" + order.id, amount: 59900, amount_paid: 59900,
  currency: "INR", status: "paid", payments: [{ payment_id: "pay_Fixture", status: "captured", amount: 59900 }] };
const payment = { id: "pay_Fixture", amount: 59900, currency: "INR", captured: true, status: "captured", amount_refunded: 20000 };
const refund = { id: "rfnd_Fixture", payment_id: payment.id, amount: 39900, currency: "INR", status: "processed" };

function mock(t, post, changes = {}) {
  t.mock.method(globalThis, "fetch", async (url, options) => {
    if (options.method === "POST") return post(url, options);
    if (url.includes("/payment_links?")) return Response.json({ payment_links: [changes.link ?? link] });
    if (url.endsWith("/payment_links/" + link.id)) return Response.json(changes.paid ?? link);
    if (url.endsWith("/payments/" + payment.id + "/refunds")) return Response.json({ items: [refund] });
    assert.equal(url, "https://api.razorpay.com/v1/payments/" + payment.id);
    return Response.json(typeof changes.payment === "function" ? changes.payment() : changes.payment ?? payment);
  });
}

test("refunds only the provider-confirmed remaining Test Mode balance with a stable idempotency key", async t => {
  mock(t, async (url, options) => {
    assert.equal(url, "https://api.razorpay.com/v1/payments/pay_Fixture/refund");
    assert.deepEqual(JSON.parse(options.body), { amount: 39900, speed: "normal" });
    assert.equal(options.headers["X-Refund-Idempotency"], "C3T-full-v2-pay_Fixture");
    return Response.json(refund);
  });
  assert.deepEqual(await refundSandboxBalance(order, keys), { refund_id: refund.id, amount_minor: 39900, status: "processed", mode: "test" });
});

test("live and incorrectly labelled credentials fail before any gateway call", async t => {
  t.mock.method(globalThis, "fetch", async () => assert.fail("Unexpected provider request"));
  await assert.rejects(refundSandboxBalance(order, { ...keys, mode: "live" }), /Test Mode/);
  await assert.rejects(refundSandboxBalance(order, { ...keys, id: "rzp_live_fixture" }), /Test Mode/);
});

test("foreign merchant references and mismatched totals cannot refund", async t => {
  mock(t, async () => assert.fail("Unexpected refund"), { link: { ...link, reference_id: "C3T00000000-0000-4000-8000-000000000002" } });
  await assert.rejects(refundSandboxBalance(order, keys), /does not match/);
  t.mock.restoreAll();
  mock(t, async () => assert.fail("Unexpected refund"), { link: { ...link, amount: 100 } });
  await assert.rejects(refundSandboxBalance(order, keys), /does not match/);
});

test("uncaptured, over-refunded and wrong-currency provider data fail closed", async t => {
  for (const change of [{ captured: false }, { amount_refunded: 60000 }, { currency: "USD" }]) {
    mock(t, async () => assert.fail("Unexpected refund"), { payment: { ...payment, ...change } });
    await assert.rejects(refundSandboxBalance(order, keys), /does not match/);
    t.mock.restoreAll();
  }
});

test("a fully refunded payment is a no-op", async t => {
  mock(t, async () => assert.fail("Unexpected second refund"), { payment: { ...payment, status: "refunded", amount_refunded: 59900 } });
  assert.equal((await refundSandboxBalance(order, keys)).already_refunded, true);
});

test("simultaneous attempts use an identical provider idempotency key and payload", async t => {
  const requests = new Map();
  mock(t, async (_, options) => {
    const key = options.headers["X-Refund-Idempotency"];
    if (requests.has(key)) assert.equal(requests.get(key), options.body);
    requests.set(key, options.body);
    return Response.json(refund);
  });
  const results = await Promise.all([refundSandboxBalance(order, keys), refundSandboxBalance(order, keys)]);
  assert.equal(requests.size, 1);
  assert(results.every(result => result.refund_id === refund.id));
});

test("ambiguous network failure is checked against provider state before retrying", async t => {
  let accepted = false, posts = 0;
  mock(t, async () => { accepted = true; posts++; throw Error("Synthetic timeout"); }, {
    payment: () => accepted ? { ...payment, status: "refunded", amount_refunded: 59900 } : payment,
  });
  await assert.rejects(refundSandboxBalance(order, keys), /Synthetic timeout/);
  assert.equal((await refundSandboxBalance(order, keys)).already_refunded, true);
  assert.equal(posts, 1);
});

test("a conflicting refund response is not treated as success", async t => {
  mock(t, async () => Response.json({ ...refund, amount: 59900 }));
  await assert.rejects(refundSandboxBalance(order, keys), /could not be verified/);
});

test("provider rejection explains the operation without exposing credentials", async t => {
  mock(t, async () => Response.json({ error: { description: "Refund rejected " + keys.id + " " + keys.secret } }, { status: 400 }));
  await assert.rejects(refundSandboxBalance(order, keys), error => {
    assert.match(error.message, /HTTP 400/);
    assert(!error.message.includes(keys.secret) && !error.message.includes(keys.id));
    return true;
  });
});

test("controlled HTTP retries contain only verified provider references and identical valid HMACs", async t => {
  mock(t, async () => assert.fail("Replay must not create a payment or refund"));
  const messages = [];
  const result = await replaySandboxEvents(order, keys, async (raw, signature) => {
    assert.equal(signature, createHmac("sha256", keys.webhook).update(raw).digest("hex"));
    messages.push(raw); return 200;
  });
  assert.equal(result.source, "controlled_signed_http_replay");
  assert.equal(messages.length, 4);
  assert.equal(messages[0], messages[1]);assert.equal(messages[2], messages[3]);
  assert.equal(JSON.parse(messages[0]).payload.payment_link.entity.id, link.id);
  assert.equal(JSON.parse(messages[2]).payload.refund.entity.id, refund.id);
  assert(!messages.some(message => message.includes(keys.secret) || message.includes(keys.webhook)));
});

test("failed HTTP retry checks do not claim success", async t => {
  mock(t, async () => assert.fail("Unexpected refund"));
  await assert.rejects(replaySandboxEvents(order, keys, async () => 401), /retry check failed/);
});

test("provider throttling preserves HTTP 429 and Retry-After without automatically retrying a refund", async t => {
  let posts = 0;
  mock(t, async () => { posts++; return Response.json({ error: { description: "Too many requests" } }, { status: 429, headers: { "Retry-After": "90" } }); });
  await assert.rejects(refundSandboxBalance(order, keys), error => {
    assert.equal(error.status, 429);assert.equal(error.retryAfterSeconds, 90);
    assert.match(error.message, /Retry after 90 seconds/);return true;
  });
  assert.equal(posts, 1);
});

test("invalid or absent provider cooldowns do not invent a retry deadline", async t => {
  for (const value of [undefined, "not-a-date", "-5"]) {
    mock(t, async () => new Response(null, { status: 429, headers: value ? { "Retry-After": value } : {} }));
    await assert.rejects(refundSandboxBalance(order, keys), error => {
      assert.equal(error.status, 429);assert.equal(error.retryAfterSeconds, undefined);return true;
    });
    t.mock.restoreAll();
  }
});
