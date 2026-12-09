import { useState, type ReactNode } from "react";
import { minor, type Row } from "./commercial";

export type Field = {
  key: string;
  label: string;
  type?:
    | "money"
    | "number"
    | "percent"
    | "date"
    | "datetime-local"
    | "checkbox"
    | "textarea";
  options?: { value: string; label: string }[];
  required?: boolean;
};
export const field = (
  key: string,
  label: string,
  type?: Field["type"],
): Field => ({ key, label, type });
export function CommercialForm({
  title,
  fields,
  initial = {},
  save,
  children,
  submit = "Save reviewed settings",
  busyText = "Saving…",
  successText = "Saved.",
  preview,
  groups,
}: {
  title: string;
  fields: Field[];
  initial?: Row;
  save: (value: Row) => Promise<unknown>;
  children?: ReactNode;
  submit?: string;
  busyText?: string;
  successText?: string;
  preview?: (value: Row) => Promise<string>;
  groups?: { title: string; keys: string[]; open?: boolean }[];
}) {
  const [busy, setBusy] = useState(false),
    [message, setMessage] = useState("");
  const renderFields = (selected: Field[]) => selected.map((f) => {
          const raw = initial[f.key];
          const value =
            raw == null
              ? ""
              : f.type === "money" || f.type === "percent"
                ? (Number(raw) / 100).toFixed(2)
                : f.type === "datetime-local"
                  ? new Date(String(raw))
                      .toLocaleString("sv-SE")
                      .slice(0, 16)
                      .replace(" ", "T")
                  : String(raw);
          return (
            <label
              key={f.key}
              className={f.type === "textarea" ? "commercial-wide" : undefined}
            >
              {f.type === "checkbox" ? (
                <>
                  <input
                    name={f.key}
                    type="checkbox"
                    defaultChecked={raw === true}
                  />{" "}
                  {f.label}
                </>
              ) : (
                <>
                  {f.label}
                  {f.options ? (
                    <select
                      name={f.key}
                      defaultValue={value}
                      required={f.required}
                    >
                      <option value="">Not configured</option>
                      {f.options.map((o) => (
                        <option key={o.value} value={o.value}>
                          {o.label}
                        </option>
                      ))}
                    </select>
                  ) : f.type === "textarea" ? (
                    <textarea
                      name={f.key}
                      defaultValue={value}
                      rows={5}
                      required={f.required}
                    />
                  ) : (
                    <input
                      name={f.key}
                      defaultValue={value}
                      type={
                        f.type === "date" || f.type === "datetime-local"
                          ? f.type
                          : "text"
                      }
                      inputMode={
                        ["money", "number", "percent"].includes(f.type || "")
                          ? "decimal"
                          : undefined
                      }
                      required={f.required}
                    />
                  )}
                </>
              )}
            </label>
          );
        });
  return (
    <form
      className="form-stack commercial-form"
      onSubmit={async (e) => {
        e.preventDefault();
        const data = new FormData(e.currentTarget);
        const value: Row = { ...initial };
        setBusy(true);
        setMessage("");
        try {
          for (const f of fields) {
            const raw = String(data.get(f.key) ?? "");
            value[f.key] =
              f.type === "checkbox"
                ? data.has(f.key)
                : !raw
                  ? null
                  : f.type === "money" || f.type === "percent"
                    ? minor(raw)
                    : f.type === "number"
                      ? Number(raw)
                      : f.type === "datetime-local"
                        ? new Date(raw).toISOString()
                        : raw;
          }
          if (
            (e.nativeEvent as SubmitEvent).submitter?.getAttribute("value") ===
              "preview" &&
            preview
          ) {
            setMessage(await preview(value));
          } else {
            await save(value);
            setMessage(successText);
          }
        } catch (error) {
          setMessage((error as Error).message);
        } finally {
          setBusy(false);
        }
      }}
    >
      <h3>{title}</h3>
      {children}
      <div className="commercial-fields">
        {groups ? <>
          {groups.map(group => <details className="commercial-field-group commercial-wide" key={group.title} open={group.open}>
            <summary>{group.title}</summary>
            <div className="commercial-fields">{renderFields(fields.filter(field => group.keys.includes(field.key)))}</div>
          </details>)}
          {renderFields(fields.filter(field => !groups.some(group => group.keys.includes(field.key))))}
        </> : renderFields(fields)}
      </div>
      {preview && (
        <button name="intent" value="preview" disabled={busy}>
          Preview allocated cost & target
        </button>
      )}
      <button className="primary" disabled={busy}>
        {busy ? busyText : submit}
      </button>
      {message && <p role="status">{message}</p>}
    </form>
  );
}
