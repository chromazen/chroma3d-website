import { useState } from "react";
import { commercial, useCommercial } from "./commercial";

export const policyPaths = [
  "privacy-policy",
  "terms",
  "shipping",
  "returns",
  "licence",
];
export const policyNames: Record<string, string> = {
  "privacy-policy": "Privacy policy",
  terms: "Terms",
  shipping: "Shipping",
  returns: "Returns & refunds",
  licence: "Digital STL licence",
};
export default function CommercialPages({ slug }: { slug: string }) {
  const content = useCommercial();
  const [busy, setBusy] = useState(false),
    [message, setMessage] = useState("");
  const [id] = useState(() =>
    typeof crypto !== "undefined" ? crypto.randomUUID() : "",
  );
  const policy = content.policies?.find((p) => p.slug === slug);
  return (
    <main id="main" className="page wrap narrow policy-page">
      <p className="eyebrow">
        CHROMA3D /{" "}
        {slug === "contact" ? "GET IN TOUCH" : "CUSTOMER INFORMATION"}
      </p>
      <h1>{slug === "contact" ? "Contact the studio" : policyNames[slug]}</h1>
      {slug === "contact" ? (
        <>
          <p className="lead">
            For an order, print request or project, include its reference so we
            can help.
          </p>
          <p>
            <a href="mailto:chromazen.zen@gmail.com">chromazen.zen@gmail.com</a>
            <br />
            <a href="tel:+919342972807">+91 93429 72807</a>
            <br />
            Chennai, Tamil Nadu, India. Visits by prior arrangement.
          </p>
          <form
            className="form-stack"
            onSubmit={async (e) => {
              e.preventDefault();
              const data = new FormData(e.currentTarget);
              setBusy(true);
              setMessage("");
              try {
                await commercial("enquiry", {
                  id,
                  name: data.get("name"),
                  email: data.get("email"),
                  message: data.get("message"),
                });
                setMessage(
                  "Enquiry saved. The studio will review your message.",
                );
              } catch (error) {
                setMessage((error as Error).message);
              } finally {
                setBusy(false);
              }
            }}
          >
            <label>
              Name
              <input name="name" autoComplete="name" required maxLength={100} />
            </label>
            <label>
              Email
              <input
                name="email"
                type="email"
                autoComplete="email"
                required
                maxLength={254}
              />
            </label>
            <label>
              Your enquiry
              <textarea
                name="message"
                required
                minLength={10}
                maxLength={3000}
                rows={5}
              />
            </label>
            <p>
              We store your enquiry and contact details privately to respond. Do
              not include passwords or payment details.
            </p>
            <button className="primary" disabled={busy}>
              {busy ? "Saving…" : "Send enquiry"}
            </button>
            {message && <p role="status">{message}</p>}
          </form>
        </>
      ) : policy ? (
        <>
          <p>Version {policy.version}</p>
          <div className="policy-body">
            {policy.body.split(/\n\n+/).map((part, i) => (
              <p key={i}>{part}</p>
            ))}
          </div>
        </>
      ) : (
        <>
          <p className="lead">This information is awaiting owner approval.</p>
          <p>
            Online purchasing remains subject to the studio’s commercial
            readiness checks. For current terms,{" "}
            <a href="/contact">contact Chroma3D</a>.
          </p>
        </>
      )}
    </main>
  );
}
