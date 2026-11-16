import { useEffect, useState } from "react";
import { operation } from "./backend";

export type Row = Record<string, unknown>;
export type Policy = {
  id: string;
  slug: string;
  title: string;
  body: string;
  version: number;
};
export type PublicCommerce = {
  policies: Policy[];
  licences: { variant_id: string; licence_id: string; notes?: string }[];
  contact?: { email: string; phone: string; location?: string };
};
let snapshot: PublicCommerce = { policies: [], licences: [] };
if (typeof document !== "undefined") {
  const data = document.getElementById("commercial-data");
  if (data) snapshot = JSON.parse(data.textContent || "{}");
}
export function setCommercial(value: PublicCommerce) {
  snapshot = value;
}
export function publicCommerce() {
  return snapshot;
}
export function commercial<T = Row>(command: string, data: Row = {}) {
  return operation<T>({ action: "commercial", command, ...data });
}
export function useCommercial() {
  const [value, setValue] = useState(snapshot);
  useEffect(() => {
    let active = true;
    commercial<PublicCommerce>("public")
      .then((v) => {
        snapshot = v;
        if (active) setValue(v);
      })
      .catch(() => {});
    return () => {
      active = false;
    };
  }, []);
  return value;
}
export const money = (minor: unknown) =>
  new Intl.NumberFormat("en-IN", { style: "currency", currency: "INR" }).format(
    Number(minor || 0) / 100,
  );
// Decimal text to minor units; no floating-point multiplication of money.
export function minor(value: string) {
  if (!/^\d+(\.\d{1,2})?$/.test(value))
    throw Error("Enter a non-negative amount with at most two decimal places.");
  const [whole, fraction = ""] = value.split(".");
  const n = Number(whole) * 100 + Number(fraction.padEnd(2, "0"));
  if (!Number.isSafeInteger(n)) throw Error("Amount is too large.");
  return n;
}
export const billingFields = [
  ["name", "Billing name", "name"],
  ["address", "Billing address", "street-address"],
  ["city", "City", "address-level2"],
  ["pin", "PIN code", "postal-code"],
  ["state_code", "State / Union territory", "address-level1"],
  ["gstin", "GSTIN (optional)", "off"],
] as const;

// India GST state identifiers: https://docs.ewaybillgst.gov.in/apidocs/state-code.html
export const indiaStates = [
  ["01", "Jammu and Kashmir"],
  ["02", "Himachal Pradesh"],
  ["03", "Punjab"],
  ["04", "Chandigarh"],
  ["05", "Uttarakhand"],
  ["06", "Haryana"],
  ["07", "Delhi"],
  ["08", "Rajasthan"],
  ["09", "Uttar Pradesh"],
  ["10", "Bihar"],
  ["11", "Sikkim"],
  ["12", "Arunachal Pradesh"],
  ["13", "Nagaland"],
  ["14", "Manipur"],
  ["15", "Mizoram"],
  ["16", "Tripura"],
  ["17", "Meghalaya"],
  ["18", "Assam"],
  ["19", "West Bengal"],
  ["20", "Jharkhand"],
  ["21", "Odisha"],
  ["22", "Chhattisgarh"],
  ["23", "Madhya Pradesh"],
  ["24", "Gujarat"],
  ["26", "Dadra and Nagar Haveli and Daman and Diu"],
  ["27", "Maharashtra"],
  ["29", "Karnataka"],
  ["30", "Goa"],
  ["31", "Lakshadweep"],
  ["32", "Kerala"],
  ["33", "Tamil Nadu"],
  ["34", "Puducherry"],
  ["35", "Andaman and Nicobar Islands"],
  ["36", "Telangana"],
  ["37", "Andhra Pradesh"],
  ["38", "Ladakh"],
].map(([value, label]) => ({ value, label }));
