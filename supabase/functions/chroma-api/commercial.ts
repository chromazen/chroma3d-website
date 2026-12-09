import type { SupabaseClient } from "npm:@supabase/supabase-js@2.119.0";
import { Invalid } from "./errors.ts";
import { field, uuid } from "./files.ts";
import type { PaymentMode } from "./payments.ts";

type Context = {
  db: SupabaseClient;
  user: string | null;
  admin: boolean;
  mode: PaymentMode | null;
  ownRequest: (id: string, receipt: unknown) => Promise<unknown>;
  ownOrder: (id: string, receipt: unknown) => Promise<unknown>;
  rate: (key: string, limit: number) => Promise<void>;
};

export async function commercialOperation(data: Record<string, unknown>, context: Context) {
  const { db, user, admin } = context;
  const command = field(data.command, 50, "commercial command");
  async function call(name: string, args: Record<string, unknown> = {}) {
    const result = await db.rpc(name, args);
    if (result.error) {
      const detail = result.error.code === "P0001" ? result.error.message.slice(0, 240) :
        "Check the approved configuration, required fields and current workflow state.";
      throw new Invalid(detail, 409);
    }
    return result.data;
  }
  if (command === "public") return call("commercial_public");
  if (command === "height-options") return call("height_options", { p_variant: uuid(data.variant_id) });
  if (command === "height-quote") {
    await context.rate("height-prices", 600);
    try { return await call("height_quote", { p_variant: uuid(data.variant_id), p_height: field(data.height_mm, 20, "height") }); }
    catch { throw new Invalid("This size needs a reviewed quotation. Refresh the size or contact the studio.", 409); }
  }
  if (command === "cart") {
    await context.rate("commercial-cart", 1800);
    return call("commercial_cart", { p_data: data.data });
  }
  if (command === "enquiry") {
    await context.rate("contact-enquiries", 60);
    return { id: await call("commercial_contact", { p_id: uuid(data.id), p_name: field(data.name, 100, "name"),
      p_email: field(data.email, 254, "email"), p_message: field(data.message, 3000, "message") }) };
  }
  if (["request", "billing", "accept-quote", "decline-quote", "service-order"].includes(command)) {
    const id = uuid(data.id);
    await context.ownRequest(id, data.receipt);
    if (command === "request") return call("commercial_request_read", { p_id: id });
    if (command === "billing") return call("commercial_request_billing", { p_id: id, p_billing: data.billing, p_actor: user });
    if (command === "decline-quote") return call("commercial_quote_decline", {
      p_id: id, p_quote: uuid(data.quote_id), p_actor: user, p_reason: field(data.reason, 1000, "quotation changes"),
    });
    if (command === "accept-quote") return call("commercial_quote_accept", {
      p_id: id, p_quote: uuid(data.quote_id), p_actor: user, p_terms: uuid(data.terms_id),
    });
    if (!context.mode) throw new Invalid("Test payment configuration is unavailable.", 503);
    return { id: await call("commercial_service_order", { p_id: id, p_milestone: uuid(data.milestone_id), p_mode: context.mode }) };
  }
  if (command === "document") {
    await context.ownOrder(uuid(data.order_id), data.receipt);
    return call("commercial_document_read", { p_order: uuid(data.order_id), p_document: uuid(data.document_id) });
  }
  if (!admin || !user) throw new Invalid("Administrator MFA required", 403);
  if (command === "settings") return call("commercial_admin_read");
  if (command === "planning-preview") return call("commercial_planning_preview", { p_data: data.data });
  if (command === "pricing-settings") return call("pricing_admin_read");
  if (command === "pricing-preview") return call("pricing_preview", { p_variant: uuid(data.variant_id), p_height: field(data.height_mm, 20, "height") });
  if (command === "operations") return call("commercial_operations");
  if (command === "readiness") return call("commercial_readiness");
  if (command === "publishing-hook") return call("commercial_hook", { p_url: field(data.url, 500, "testing deployment hook"),
    p_branch: field(data.branch, 120, "released branch"), p_actor: user, p_release_verified: data.release_verified === true });
  if (command === "evidence") return call("commercial_evidence", { p_kind: field(data.kind, 30, "evidence kind"),
    p_evidence: field(data.evidence, 3000, "verification evidence"), p_actor: user });
  if (command === "configure") return call("commercial_configure", {
    p_area: field(data.area, 30, "configuration area"), p_data: data.data, p_actor: user,
    p_reason: field(data.reason, 500, "approval or change reason"),
  });
  if (command === "cost-preview") return call("commercial_cost_preview", { p_data: data.data });
  if (command === "issue-quote") return { id: await call("commercial_quote_issue", { p_id: uuid(data.id), p_data: data.data, p_actor: user }) };
  if (command === "production") return call("commercial_production", { p_data: data.data, p_actor: user });
  if (command === "dispatch") return call("commercial_dispatch", { p_data: data.data, p_actor: user });
  if (command === "invoice") {
    if (!context.mode) throw new Invalid("Payment mode is unavailable.", 503);
    return { id: await call("commercial_invoice", { p_order: uuid(data.order_id), p_mode: context.mode, p_actor: user,
      p_refund: data.refund_id ? field(data.refund_id, 80, "refund reference") : null, p_allocations: data.allocations ?? null }) };
  }
  if (command === "enquiry-status") return call("commercial_enquiry_status", { p_id: uuid(data.id),
    p_status: field(data.status, 20, "enquiry status"), p_actor: user });
  throw new Invalid("Unknown commercial operation", 400);
}
