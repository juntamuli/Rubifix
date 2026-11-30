import React, { useEffect, useState } from "react";

export default function RuleConfirmation({
  run,
  onConfirm,
  onCancel,
  busy
}) {
  const rules = run?.rules || [];
  const unsupported = run?.unsupported || [];
  const warnings = run?.warnings || [];

  const [selectedIds, setSelectedIds] = useState(() => rules.map((r) => r.id));

  useEffect(() => {
    setSelectedIds(rules.map((r) => r.id));
  }, [run?.id, rules.length]);

  const toggleRule = (ruleId) => {
    setSelectedIds((prev) =>
      prev.includes(ruleId) ? prev.filter((id) => id !== ruleId) : [...prev, ruleId]
    );
  };

  return (
    <section className="card confirm-card">
      <div className="card-header">
        <div>
          <h2>Confirm Extracted Rules</h2>
          <p className="muted">
            Select which rules to scan and migrate. Unsupported changes and parser warnings are shown for manual review.
          </p>
        </div>
        <span className="status-badge tone-info">{run.status}</span>
      </div>

      <div className="confirm-section">
        <h3>Supported Rules ({rules.length})</h3>
        <ul className="rule-list">
          {rules.map((rule) => {
            const checked = selectedIds.includes(rule.id);
            const target = rule.new_method
              ? `${rule.old_receiver}.${rule.new_method}`
              : `removed (${rule.replacement_note || "manual replacement"})`;
            return (
              <li key={rule.id} className="rule-item">
                <label className="rule-label">
                  <input
                    type="checkbox"
                    checked={checked}
                    onChange={() => toggleRule(rule.id)}
                    disabled={busy}
                  />
                  <span className="rule-type-pill">{rule.type}</span>
                  <code>
                    {rule.old_receiver}.{rule.old_method} &rarr; {target}
                  </code>
                </label>
              </li>
            );
          })}
        </ul>
      </div>

      {unsupported.length > 0 && (
        <div className="confirm-section">
          <h3>Unsupported / Manual Changes ({unsupported.length})</h3>
          <ul className="info-list">
            {unsupported.map((item, idx) => (
              <li key={`${item.old_receiver}-${item.old_method}-${idx}`}>
                <span className="pill-amber">{item.label || "unsupported, manual"}</span>{" "}
                <code>
                  {item.old_receiver}.{item.old_method}
                </code>{" "}
                ({item.type}): {item.replacement_note}
              </li>
            ))}
          </ul>
        </div>
      )}

      {warnings.length > 0 && (
        <div className="confirm-section">
          <h3>Parser Warnings</h3>
          <ul className="warning-list">
            {warnings.map((w, idx) => (
              <li key={idx}>{w}</li>
            ))}
          </ul>
        </div>
      )}

      <div className="confirm-actions">
        <button
          type="button"
          className="btn-primary"
          onClick={() => onConfirm(selectedIds)}
          disabled={busy}
        >
          {busy ? "Submitting..." : `Continue (${selectedIds.length} selected)`}
        </button>
        <button
          type="button"
          className="btn-danger-outline"
          onClick={onCancel}
          disabled={busy}
        >
          Cancel Run
        </button>
      </div>
    </section>
  );
}
