import assert from "node:assert/strict";
const origin = "https://chroma3d-website.vercel.app";
const paths = [
  "/",
  "/shop",
  "/print",
  "/studio",
  "/account",
  "/admin",
  "/contact",
  "/privacy-policy",
  "/terms",
  "/shipping",
  "/returns",
  "/licence",
  "/shop/mahalakshmi",
  "/shop/lakshmi-narasimha",
  "/shop/venkateshwara",
  "/shop/bhuvaneshwari",
  "/shop/ram-darbar",
];
for (const path of paths) {
  const r = await fetch(origin + path);
  assert.equal(r.status, 200, path);
  assert.match(r.headers.get("x-robots-tag") || "", /noindex/);
  const html = await r.text();
  assert(
    !/\b\d{2}[A-Z]{5}\d{4}[A-Z][1-9A-Z]Z[0-9A-Z]\b/.test(html) &&
      !html.includes('"registration_metadata"') &&
      !html.includes('"legal_name"'),
    "Private legal identity leaked",
  );
  if (
    ["/privacy-policy", "/terms", "/shipping", "/returns", "/licence"].includes(
      path,
    )
  ) {
    assert.match(html, /awaiting owner approval/);
    assert(!html.includes("owner review draft"));
  }
}
const sitemap = await (await fetch(origin + "/sitemap.xml")).text();
assert(sitemap.includes("https://www.chroma3d.in/shop/lakshmi-narasimha"));
assert(sitemap.includes("https://www.chroma3d.in/shop/venkateshwara"));
assert(!sitemap.includes("/shop/adiyogi"));
assert.equal((await fetch(origin + "/shop/adiyogi")).status, 404);
assert(sitemap.includes("https://www.chroma3d.in/contact"));
assert(!sitemap.includes("/privacy-policy"));
const robots = await (await fetch(origin + "/robots.txt")).text();
assert(!robots.includes("Disallow: /\n"));
assert.equal((await fetch(origin + "/phase3-nonexistent-url")).status, 404);
console.log(
  "PASS deployed routes, test-host noindex, approved-only HTML, private identity isolation, sitemap, robots and 404",
);
