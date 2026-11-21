import {
  commercial,
  money,
  useCommercial,
  billingFields,
  indiaStates,
  type Row,
} from "./commercial";
import { submitWork } from "./backend";
import { lazy, Suspense, useState, useRef } from "react";
import {
  ArrowUpRightIcon,
  ArrowLeftIcon,
  MinusIcon,
  PlusIcon,
  XIcon,
} from "@phosphor-icons/react";
import { rupees } from "./collection";
import type { CartLine } from "./collection";

const OrderDetail = lazy(() =>
  import("./Workspace").then((module) => ({ default: module.RecordDetail })),
);

type CartProps = {
  lines: CartLine[];
  change: (key: string, quantity: number) => void;
};
export function Bag({ lines, change }: CartProps) {
  return (
    <main className="page wrap narrow" id="main">
      <div className="page-heading">
        <h1>Your bag</h1>
        <a href="/shop" className="inline-link">
          Continue shopping
        </a>
      </div>
      {!lines.length ? (
        <div className="empty">
          <p>Your bag is empty.</p>
          <a className="primary" href="/shop">
            Explore the shop <ArrowUpRightIcon />
          </a>
        </div>
      ) : (
        <>
          <div className="bag-lines">
            {lines.map((l) => (
              <div className="bag-line" key={l.key}>
                {l.image ? (
                  <img src={l.image} alt="" />
                ) : (
                  <div className="file-thumb">3D</div>
                )}
                <div>
                  <h2>{l.title}</h2>
                  <p>{l.detail}</p>
                  {l.physical && (
                    <div className="qty-controls">
                      <button
                        aria-label={"Decrease quantity of " + l.title}
                        disabled={l.quantity <= 1}
                        onClick={() => change(l.key, l.quantity - 1)}
                      >
                        <MinusIcon />
                      </button>
                      <span>{l.quantity}</span>
                      <button
                        aria-label={"Increase quantity of " + l.title}
                        disabled={l.quantity >= 100000}
                        onClick={() => change(l.key, l.quantity + 1)}
                      >
                        <PlusIcon />
                      </button>
                    </div>
                  )}
                </div>
                <div className="bag-money">
                  <strong>{rupees(l.price * l.quantity)}</strong>
                  <button
                    aria-label={"Remove " + l.title}
                    onClick={() => change(l.key, 0)}
                  >
                    <XIcon />
                  </button>
                </div>
              </div>
            ))}
          </div>
          <div className="total">
            <span>Subtotal</span>
            <strong>
              {rupees(lines.reduce((s, l) => s + l.price * l.quantity, 0))}
            </strong>
          </div>
          <a className="primary" href="/checkout">
            Review checkout <ArrowUpRightIcon />
          </a>
        </>
      )}
    </main>
  );
}

export function Checkout({
  lines,
  complete,
  sessionEmail,
}: {
  lines: CartLine[];
  complete: () => void;
  sessionEmail?: string;
}) {
  const [order, setOrder] = useState<Awaited<ReturnType<typeof submitWork>>>();
  const [busy, setBusy] = useState(false),
    [error, setError] = useState(""),
    [quote, setQuote] = useState<Row>();
  const content = useCommercial(),
    physical = lines.some((l) => l.physical);
  const form = useRef<HTMLFormElement>(null),
    revision = useRef(0);
  const terms = content.policies.find((p) => p.slug === "terms");
  const items = lines.map((l) => ({
    variant_id: l.variantId,
    quantity: l.quantity,
    finish: l.detail,
    height_mm: l.heightMm,
    pricing_quote_id: l.pricingQuoteId,
  }));
  function input() {
    const f = new FormData(form.current!);
    const billing = Object.fromEntries(
      billingFields.map(([key]) => [key, f.get(key)]),
    );
    return {
      name: f.get("name"),
      email: f.get("email"),
      billing,
      shipping: physical
        ? {
            address: billing.address,
            city: billing.city,
            pin: billing.pin,
            state_code: billing.state_code,
          }
        : null,
      items,
    };
  }
  if (order)
    return (
      <main id="main" className="page wrap narrow">
        <h1>Order received</h1>
        <Suspense fallback={<p role="status">Loading order…</p>}>
          <OrderDetail target={order} />
        </Suspense>
        <a href={sessionEmail ? "/account" : "/requests"}>View your orders</a>
      </main>
    );
  if (!lines.length)
    return (
      <main id="main" className="page wrap">
        <h1>Your bag is empty.</h1>
        <a href="/shop">Visit the shop</a>
      </main>
    );
  return (
    <main id="main" className="page wrap">
      <a className="back" href="/bag">
        <ArrowLeftIcon />
        Bag
      </a>
      <div className="page-heading">
        <h1>Checkout</h1>
        <p>Razorpay Test Mode. No real money is collected.</p>
      </div>
      <div className="checkout-grid">
        <form
          ref={form}
          className="form-stack"
          onChange={() => {
            revision.current++;
            setQuote(undefined);
          }}
          onSubmit={async (e) => {
            e.preventDefault();
            if (busy) return;
            setBusy(true);
            setError("");
            const current = revision.current;
            try {
              if (!quote) {
                const result = await commercial("cart", { data: input() });
                if (current === revision.current) setQuote(result);
              } else {
                const f = new FormData(form.current!);
                const saved = await submitWork("order", {
                  ...input(),
                  terms_id: terms?.id,
                  digital_ack: lines
                    .filter(
                      (l) => !l.physical && f.has("digital-" + l.variantId),
                    )
                    .map(
                      (l) =>
                        content.licences.find(
                          (x) => x.variant_id === l.variantId,
                        )?.licence_id,
                    ),
                });
                setOrder(saved);
                complete();
              }
            } catch (err) {
              setError((err as Error).message);
            } finally {
              setBusy(false);
            }
          }}
        >
          <h2>{physical ? "Billing & delivery" : "Billing details"}</h2>
          {!sessionEmail && (
            <a className="inline-link" href="/account?returnTo=/checkout">
              Sign in to keep this order in My Account
            </a>
          )}
          <p>
            {physical
              ? "Use the billing address as the delivery address. Different-state billing and delivery require a reviewed quotation."
              : "Billing details are needed to determine the applicable tax treatment. No physical delivery."}
          </p>
          {billingFields.map(([key, label, auto]) => (
            <label key={key}>
              {label}
              {key === "state_code" ? (
                <select name={key} required autoComplete={auto}>
                  <option value="">Choose state / territory</option>
                  {indiaStates.map((s) => (
                    <option value={s.value} key={s.value}>
                      {s.label}
                    </option>
                  ))}
                </select>
              ) : (
                <input
                  name={key}
                  required={key !== "gstin"}
                  autoComplete={auto}
                  pattern={key === "pin" ? "[1-9][0-9]{5}" : undefined}
                  maxLength={key === "pin" ? 6 : 300}
                />
              )}
            </label>
          ))}
          <label>
            Email
            <input
              name="email"
              type="email"
              required
              autoComplete="email"
              defaultValue={sessionEmail}
            />
          </label>
          <label>
            <input type="checkbox" required name="terms" /> I accept the{" "}
            <a href="/terms" target="_blank" rel="noopener">
              terms
            </a>
            ,{" "}
            <a href="/privacy-policy" target="_blank" rel="noopener">
              privacy policy
            </a>{" "}
            and{" "}
            <a href="/returns" target="_blank" rel="noopener">
              returns policy
            </a>
            .
          </label>
          {lines
            .filter((l) => !l.physical)
            .map((l) => (
              <label key={l.key}>
                <input
                  type="checkbox"
                  required
                  name={"digital-" + l.variantId}
                />{" "}
                I acknowledge the digital file, download and{" "}
                <a href="/licence" target="_blank" rel="noopener">
                  licence terms
                </a>{" "}
                for {l.title}.
                {content.licences.find((x) => x.variant_id === l.variantId)
                  ?.notes && (
                  <small>
                    {
                      content.licences.find((x) => x.variant_id === l.variantId)
                        ?.notes
                    }
                  </small>
                )}
              </label>
            ))}
          {error && <p role="alert">{error}</p>}
          <button
            className="primary"
            disabled={busy || !terms || lines.some((l) => l.sample !== false)}
          >
            {busy
              ? "Checking…"
              : quote
                ? "Create test order"
                : "Check shipping & total"}
            <ArrowUpRightIcon />
          </button>
          {!terms && (
            <p role="status">
              Purchasing awaits approval of the commercial terms.
            </p>
          )}
        </form>
        <aside className="summary">
          <h2>Order summary</h2>
          {lines.map((l) => (
            <div key={l.key}>
              <span>
                {l.title} × {l.quantity}
                <small>{l.detail}</small>
              </span>
              <b>{rupees(l.price * l.quantity)}</b>
            </div>
          ))}
          {quote ? (
            <>
              <div>
                <span>Shipping</span>
                <b>{money(quote.shipping_total_minor)}</b>
              </div>
              <div>
                <span>GST included in total</span>
                <b>{money(quote.tax_minor)}</b>
              </div>
              <div>
                <strong>Authoritative total</strong>
                <strong>{money(quote.total_minor)}</strong>
              </div>
              <p>
                Changing any detail requires a new check. The server validates
                the total again when the order is saved.
              </p>
            </>
          ) : (
            <p>
              Shipping, serviceability and GST will be checked before creating
              your order. Listed item prices alone are not a confirmed checkout
              total.
            </p>
          )}
        </aside>
      </div>
    </main>
  );
}
