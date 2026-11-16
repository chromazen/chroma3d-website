import { test } from "node:test";
import assert from "node:assert/strict";
import { renderNotification } from "../functions/chroma-notifications/messages.ts";
const base = {
  id: 1,
  entity_id: "00000000-0000-4000-8000-000000000001",
  mode: "test",
  recipient: "chromazen.zen+customer2@gmail.com",
  lease_id: "00000000-0000-4000-8000-000000000002",
};
for (const [event, kind, status] of [
  ["print.submitted", "print", "submitted"],
  ["studio.submitted", "studio", "submitted"],
  ["print.quotation_issued", "print", "review"],
  ["studio.quotation_accepted", "studio", "approved"],
  ["studio.awaiting_approval", "studio", "awaiting_approval"],
  ["production.changed", "production", "printing"],
  ["dispatch.sent", "production", "dispatched"],
  ["dispatch.delivered", "production", "delivered"],
  ["contact.received", "contact", "received"],
])
  test(event + " renders with safe test restrictions", () => {
    const row = {
      ...base,
      event,
      payload: {
        name: "QA",
        kind,
        status,
        customer_account: true,
        courier: "<script>x</script>",
        tracking: "TRACK",
        enquiry_message: "<img src=x>",
        enquiry_email: "qa@example.invalid",
      },
    };
    const message = renderNotification(row, true);
    assert.match(message.subject, /^\[TEST\]/);
    assert(
      !message.html.includes("<script>") &&
        !message.html.includes("<img src=x>"),
    );
    assert.throws(
      () =>
        renderNotification(
          { ...row, recipient: "outside@example.invalid" },
          true,
        ),
      /RESTRICTED/,
    );
  });
test("only a real verified purchase gets download instructions", () => {
  const row = {
    ...base,
    event: "payment.received",
    mode: "live",
    payload: {
      name: "QA",
      kind: "order",
      status: "pending",
      payment_status: "verified",
      customer_account: true,
      items: [{ name: "Object", quantity: 1, format: "stl" }],
    },
  };
  assert.match(renderNotification(row, false).text, /Orders → Downloads/);
  assert(!renderNotification(row, true).text.includes("Orders → Downloads"));
});
