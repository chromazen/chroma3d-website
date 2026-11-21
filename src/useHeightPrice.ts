import { useEffect, useState } from "react";
import { commercial } from "./commercial";

export type HeightOptions = { enabled: boolean; state: string; reference_height_mm?: number; min_height_mm?: number; max_height_mm?: number; default_height_mm?: number };
export type HeightPrice = { quote_id: string; height_mm: number; unit_minor: number; valid_until: string; scale: number; dimensions: { name: string; width_mm: number; depth_mm: number; height_mm: number }[] };

export function useHeightPrice(variantId?: string) {
  const [options, setOptions] = useState<HeightOptions>();
  const [value, setValue] = useState("");
  const [unit, setUnit] = useState<"mm" | "cm">("mm");
  const [quote, setQuote] = useState<HeightPrice>();
  const [error, setError] = useState("");
  const [refresh, setRefresh] = useState(0);
  const [reload, setReload] = useState(0);
  const [loadedVariant, setLoadedVariant] = useState<string>();
  const height = value.trim() && /^\d+(\.\d{1,3})?$/.test(value) ? Math.round(Number(value) * (unit === "cm" ? 10 : 1) * 1000) / 1000 : undefined;
  const valid = !!height && height >= 1 && height <= 2000;
  const inRange = valid && (!options?.enabled || (height! >= Number(options.min_height_mm) && height! <= Number(options.max_height_mm)));
  useEffect(() => {
    let active = true;
    setOptions(undefined); setValue(""); setUnit("mm"); setQuote(undefined); setError("");
    if (variantId) commercial<HeightOptions>("height-options", { variant_id: variantId }).then(data => {
      if (!active) return;
      setOptions(data ?? { enabled: false, state: "incomplete" }); setLoadedVariant(variantId);
      if (data?.enabled && data.default_height_mm) setValue(String(data.default_height_mm));
    }).catch(() => { if (active) setError("Size options are unavailable. Please try again."); });
    return () => { active = false; };
  }, [variantId, reload]);
  useEffect(() => {
    let active = true;
    setQuote(undefined);
    if (!options?.enabled || !inRange || !variantId) return;
    setError("");
    const timer = window.setTimeout(() => {
      commercial<HeightPrice>("height-quote", { variant_id: variantId, height_mm: String(height) })
        .then(data => { if (active) setQuote(data); })
        .catch(() => { if (active) setError("This size needs a reviewed quotation. Please contact the studio."); });
    }, 350);
    return () => { active = false; window.clearTimeout(timer); };
  }, [variantId, options, height, inRange, refresh]);
  // Expire the displayed quote too; the database independently checks expiry and revisions.
  useEffect(() => {
    if (!quote) return;
    const timer = window.setTimeout(() => setRefresh(v => v + 1), Math.max(0, Date.parse(quote.valid_until) - Date.now()));
    return () => window.clearTimeout(timer);
  }, [quote]);
  const current = loadedVariant === variantId && options?.enabled && inRange && quote?.height_mm === height && Date.parse(quote.valid_until) > Date.now() ? quote : undefined;
  const blocked = loadedVariant !== variantId || !options || !!error || (options.enabled ? !current : !!value);
  return { options, value, unit, height, inRange, quote: current, blocked, error,
    scale: valid && options?.reference_height_mm ? height! / options.reference_height_mm : 1,
    setValue, changeUnit(next: "mm" | "cm") { if (height) setValue(String(next === "cm" ? height / 10 : height)); setUnit(next); },
    retry() { setError(""); if (options) setRefresh(v => v + 1); else setReload(v => v + 1); },
  };
}
