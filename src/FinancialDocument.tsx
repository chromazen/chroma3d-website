import { money, type Row } from "./commercial";
export default function FinancialDocument({ document: d }: { document: Row }) {
  const seller = d.seller as Row,
    customer = d.customer as Row,
    billing = customer.billing as Row;
  const address = (value: unknown) =>
    typeof value === "object" && value
      ? Object.values(value)
          .filter((v) => v != null && typeof v !== "object")
          .join(", ")
      : String(value || "");
  return (
    <article className="financial-document" aria-label="Financial document">
      <h3>{String(d.title)}</h3>
      <p>
        {String(d.number)} · {String(d.date)}
      </p>
      <p>
        {String(seller.trade_name)} · {String(seller.legal_name)}
        <br />
        GSTIN {String(seller.gstin)}
        <br />
        {address(seller.address)}
      </p>
      <p>
        Bill to {String(customer.name)}
        <br />
        {address(billing)}
        <br />
        Place of supply: {String(d.place_of_supply)}
      </p>
      {(d.lines as Row[]).map((l, i) => (
        <section key={i}>
          <h4>{String(l.description)}</h4>
          <p>
            HSN/SAC {String(l.hsn_sac)} · quantity {String(l.quantity || 1)}
          </p>
          <p>
            Taxable {money(l.taxable_minor)} · GST {Number(l.rate_bps) / 100}%
          </p>
          <p>
            CGST {money(l.cgst_minor)} · SGST {money(l.sgst_minor)} · IGST{" "}
            {money(l.igst_minor)}
          </p>
          <p>Total {money(l.total_minor)}</p>
        </section>
      ))}
      <h4>Grand total {money(d.total_minor)}</h4>
      <p>
        Payment references: {(d.payment_references as string[])?.join(", ")}
      </p>
      {!!d.original_invoice && (
        <p>
          Original invoice {String(d.original_invoice)} · Refund{" "}
          {String(d.refund_reference)}
        </p>
      )}
      {d.test_document === true && (
        <p>
          No real payment or tax invoice. This document is for development
          verification only.
        </p>
      )}
    </article>
  );
}
