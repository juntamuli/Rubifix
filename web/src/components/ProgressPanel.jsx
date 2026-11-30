import React from "react";
import { getStatusTone, isActiveStatus } from "../utils/status.js";

const PHASES = [
  { key: "parse", label: "Parse" },
  { key: "confirm_rules", label: "Confirm" },
  { key: "scan", label: "Scan" },
  { key: "baseline", label: "Baseline" },
  { key: "apply", label: "Apply" },
  { key: "test", label: "Test" },
  { key: "report", label: "Report" }
];

function phaseIndex(phase) {
  const idx = PHASES.findIndex((p) => p.key === phase);
  return idx === -1 ? 0 : idx;
}

export default function ProgressPanel({ run, events, onCancel, cancelling }) {
  if (!run) return null;

  const active = isActiveStatus(run.status);
  const tone = getStatusTone(run.status);
  const currentIdx = run.phase === "done" ? PHASES.length : phaseIndex(run.phase);
  const attempts = run.attempts || [];

  return (
    <section className="card progress-card">
      <div className="card-header">
        <div>
          <h2>Run Progress</h2>
          <p className="muted">
            Run <code>{run.id}</code> &middot; <code>{run.repo}</code>
          </p>
        </div>
        <div className="header-actions">
          <span className={`status-badge tone-${tone}`}>{run.status}</span>
          {active && (
            <button
              type="button"
              className="btn-danger-outline"
              onClick={onCancel}
              disabled={cancelling}
            >
              {cancelling ? "Cancelling..." : "Cancel Run"}
            </button>
          )}
        </div>
      </div>

      <div className="phase-stepper" aria-label="Pipeline phases">
        {PHASES.map((step, idx) => {
          const state =
            run.phase === "done" || idx < currentIdx
              ? "done"
              : idx === currentIdx
                ? "current"
                : "pending";
          return (
            <div key={step.key} className={`phase-step phase-${state}`}>
              <span className="phase-num">{idx + 1}</span>
              <span>{step.label}</span>
            </div>
          );
        })}
      </div>

      {attempts.length > 0 && (
        <div className="attempts-strip">
          <h3>Attempts ({attempts.length})</h3>
          <ul className="attempt-list">
            {attempts.map((a) => (
              <li key={a.number} className="attempt-item">
                <strong>Attempt #{a.number}</strong>{" "}
                <span className="pill-neutral">{a.status}</span>
                {a.what_changed ? ` — ${a.what_changed}` : ""}
                {typeof a.examples === "number" && (
                  <span className="muted">
                    {" "}
                    ({a.examples} examples, {a.failures ?? 0} failures)
                  </span>
                )}
                {a.error && <div className="attempt-error">{a.error}</div>}
              </li>
            ))}
          </ul>
        </div>
      )}

      {events.length > 0 && (
        <div className="events-box">
          <h3>Live Events</h3>
          <ul className="event-log">
            {events.map((ev) => (
              <li key={ev.id} className={ev.type === "warning" ? "event-warning" : ""}>
                <span className="event-type">{ev.type}</span>
                <span className="event-detail">{formatEventSummary(ev)}</span>
              </li>
            ))}
          </ul>
        </div>
      )}
    </section>
  );
}

function formatEventSummary(ev) {
  const d = ev.data || {};
  switch (ev.type) {
    case "changelog_started":
      return `Parsing changelog via ${d.provider} (${d.model})`;
    case "changelog_parsed":
      return `${(d.rules || []).length} rule(s), ${(d.unsupported || []).length} unsupported`;
    case "confirmation_required":
      return "Waiting for user rule confirmation";
    case "rules_confirmed":
      return `${d.approved_count ?? 0} rule(s) approved`;
    case "warning":
      return d.message || "Warning emitted";
    case "scan_started":
      return `Scanning repository for ${d.rule_count ?? 0} rule(s)`;
    case "scan_finished":
      return `${d.scanned_files ?? 0} files scanned, ${d.total_findings ?? 0} findings (${d.applicable ?? 0} applicable, ${d.needs_review ?? 0} review)`;
    case "baseline_started":
      return "Running baseline RSpec suite";
    case "baseline_finished":
      return `Baseline ${d.passed ? "passed" : "failed"} (${d.examples ?? 0} examples, ${d.failures ?? 0} failures)`;
    case "attempt_started":
      return `Attempt ${d.attempt}: applying ${d.edit_count ?? 0} edit(s)`;
    case "patch_applied":
      return `Applied ${d.edit_count ?? 0} edit(s) on ${d.branch}`;
    case "tests_started":
      return "Running post-patch RSpec suite";
    case "tests_finished":
      return `Post-patch tests ${d.passed ? "passed" : "failed"} (${d.examples ?? 0} examples, ${d.failures ?? 0} failures)`;
    case "attempt_finished":
      return `Attempt ${d.attempt} finished (${d.status})`;
    case "report_written":
      return `Wrote report (${d.status})`;
    case "run_finished":
      return `Completed with status ${d.status}`;
    case "run_failed":
      return d.error?.message || "Run failed";
    default:
      return ev.phase || "";
  }
}
