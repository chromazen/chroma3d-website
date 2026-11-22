export type Receipt = {
  id: string;
  receipt: string;
  kind: "order" | "studio" | "print";
  issued_at?: string;
  expires_at?: string;
  generation?: number;
};

export function parseReceipt(text: string): Receipt {
  const value = JSON.parse(text);
  if (!value || typeof value !== "object" ||
    typeof value.id !== "string" || !/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(value.id) ||
    typeof value.receipt !== "string" || !/^[a-f0-9]{64}$/.test(value.receipt) ||
    !["order", "studio", "print"].includes(value.kind)) {
    throw new Error("Choose a valid Chroma3D request receipt.");
  }
  const result: Receipt = { id: value.id, kind: value.kind, receipt: value.receipt };
  for (const field of ["issued_at", "expires_at"] as const) {
    if (typeof value[field] === "string" && Number.isFinite(Date.parse(value[field]))) result[field] = value[field];
  }
  if (Number.isSafeInteger(value.generation) && value.generation > 0) result.generation = value.generation;
  return result;
}

export function downloadReceipt(value: Receipt) {
  const url = URL.createObjectURL(new Blob([JSON.stringify(value)], { type: "application/json" }));
  const link = document.createElement("a");
  link.href = url;
  link.download = `chroma3d-${value.kind}-${value.id}.json`;
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}
