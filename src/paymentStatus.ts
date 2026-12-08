export function testPaymentLabel(fallback: string, paid: boolean | undefined, refunded: number, total: number) {
  if (!paid) return fallback;
  if (total > 0 && refunded >= total) return "Refunded (Test Mode)";
  return refunded > 0 ? "Partially refunded (Test Mode)" : "Paid (Test Mode)";
}
