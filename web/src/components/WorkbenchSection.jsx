import React, { useEffect, useMemo, useState } from "react";
import { AnimatePresence, motion, useSpring } from "motion/react";
import { patchDownloadUrl, reportDownloadUrl } from "../api/client.js";
import { getStatusTone, isActiveStatus, isTerminalStatus } from "../utils/status.js";

function AnimatedCount({ value }) {
  const target = Number(value) || 0;
  const spring = useSpring(target, { stiffness: 140, damping: 22 });
  const [display, setDisplay] = useState(target);

  useEffect(() => {
    spring.set(target);
  }, [spring, target]);

  useEffect(() => {
    return spring.on("change", (latest) => {
      setDisplay(Math.round(latest));
    });
  }, [spring]);

  return <strong className="kpi-value tabular-nums">{display}</strong>;
}

const TABS = [
  { id: "edits", label: "Patched Changes" },
  { id: "review", label: "Needs Review" },
  { id: "report", label: "Report" },
  { id: "timeline", label: "Timeline & SSE" }
];

function formatEventSummary(ev) {
  const d = ev.data || {};
  switch (ev.type) {
    case "changelog_started":
      return `Parsing changelog via ${d.provider} (${d.model})`;
    case "changelog_parsed":
      return `${(d.rules || []).length} rule(s), ${(d.unsupported || []).length} unsupported`;
    case "confirmation_required":
      return "Paused at AWAITING CONFIRMATION";
    case "rules_confirmed":
      return `${d.approved_count ?? 0} rule(s) approved`;
    case "warning":
      return d.message || "Warning emitted";
    case "scan_started":
      return `Scanning repository for ${d.rule_count ?? 0} rule(s)`;
    case "scan_finished":
      return `${d.scanned_files ?? 0} files, ${d.total_findings ?? 0} findings (${d.applicable ?? 0} applicable)`;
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
      return `Post-patch ${d.passed ? "passed" : "failed"} (${d.examples ?? 0} examples, ${d.failures ?? 0} failures)`;
    case "attempt_finished":
      return `Attempt ${d.attempt} finished (${d.status})`;
    case "report_written":
      return `Wrote report (${d.status})`;
    case "run_finished":
      return `Terminal status: ${d.status}`;
    case "run_failed":
      return d.error?.message || "Run failed";
    default:
      return ev.phase || "";
  }
}

export default function WorkbenchSection({
  activeRun,
  recentRuns,
  events,
  reportText,
  onSelectRun,
  onConfirmRules,
  onCancelRun,
  busyAction
}) {
  const [activeTab, setActiveTab] = useState("edits");
  const [filterText, setFilterText] = useState("");
  const [selectedRuleIds, setSelectedRuleIds] = useState([]);
  const [selectedItemIdx, setSelectedItemIdx] = useState(0);

  const rules = activeRun?.rules || [];
  useEffect(() => {
    setSelectedRuleIds(rules.map((r) => r.id));
  }, [activeRun?.id, rules.length]);

  useEffect(() => {
    if (activeRun && isActiveStatus(activeRun.status)) {
      setActiveTab("timeline");
    } else if (activeRun && isTerminalStatus(activeRun.status)) {
      const editsCount = activeRun.findings_summary?.applied_edits?.length || 0;
      const reviewCount = activeRun.findings_summary?.review_items?.length || 0;
      if (editsCount > 0) setActiveTab("edits");
      else if (reviewCount > 0) setActiveTab("review");
      else setActiveTab("report");
    }
    setSelectedItemIdx(0);
  }, [activeRun?.id, activeRun?.status]);

  const summary = activeRun?.findings_summary || {};
  const appliedEdits = summary.applied_edits || [];
  const reviewItems = summary.review_items || [];
  const unsupported = activeRun?.unsupported || [];
  const warnings = activeRun?.warnings || [];
  const paths = activeRun?.result_paths || {};
  const attempts = activeRun?.attempts || [];

  const query = filterText.trim().toLowerCase();
  const filteredEdits = useMemo(() => {
    if (!query) return appliedEdits;
    return appliedEdits.filter(
      (e) =>
        e.file?.toLowerCase().includes(query) ||
        e.old_text?.toLowerCase().includes(query) ||
        e.new_text?.toLowerCase().includes(query)
    );
  }, [appliedEdits, query]);

  const filteredReviews = useMemo(() => {
    if (!query) return reviewItems;
    return reviewItems.filter(
      (item) =>
        item.file?.toLowerCase().includes(query) ||
        item.source?.toLowerCase().includes(query) ||
        item.reason?.toLowerCase().includes(query)
    );
  }, [reviewItems, query]);

  const toggleRule = (ruleId) => {
    setSelectedRuleIds((prev) =>
      prev.includes(ruleId) ? prev.filter((id) => id !== ruleId) : [...prev, ruleId]
    );
  };

  const zeroRuleWarning =
    activeRun?.status === "NO CHANGES NEEDED" && warnings.length > 0;
  const statusTone = activeRun ? getStatusTone(activeRun.status) : "info";
  const isAwaiting = activeRun?.status === "AWAITING CONFIRMATION";
  const isRunningOrAwaiting = activeRun && isActiveStatus(activeRun.status);

  const selectedEdit = filteredEdits[selectedItemIdx] || filteredEdits[0] || null;
  const selectedReview = filteredReviews[selectedItemIdx] || filteredReviews[0] || null;

  return (
    <section id="workbench" className="workbench-section bg-sky-dots">
      <div className="section-inner">
        <div className="workbench-heading-row">
          <div>
            <span className="eyebrow-tag">interactive workbench</span>
            <h2 className="font-display section-title-lower">live migration inspector</h2>
          </div>

          {activeRun && (
            <div className="workbench-status-controls">
              <span
                className={`status-badge tone-${statusTone}`}
                data-status-tone={statusTone}
              >
                {activeRun.status}
              </span>
              {isRunningOrAwaiting && (
                <motion.button
                  type="button"
                  className="btn-cancel-pill"
                  onClick={onCancelRun}
                  disabled={busyAction}
                  whileHover={{ y: -2 }}
                  whileTap={{ scale: 0.97 }}
                >
                  {busyAction ? "Cancelling..." : "Cancel Run"}
                </motion.button>
              )}
            </div>
          )}
        </div>

        {/* 4-column KPI strip */}
        <div className="kpi-strip">
          <div className="kpi-cell">
            <span className="kpi-label">Files Scanned</span>
            <AnimatedCount value={summary.scanned_files ?? 0} />
          </div>
          <div className="kpi-cell">
            <span className="kpi-label">Total Findings</span>
            <AnimatedCount value={summary.total_findings ?? 0} />
          </div>
          <div className="kpi-cell">
            <span className="kpi-label">Patched Changes</span>
            <AnimatedCount value={appliedEdits.length} />
          </div>
          <div className="kpi-cell">
            <span className="kpi-label">Needs Review</span>
            <AnimatedCount value={reviewItems.length} />
          </div>
        </div>

        {/* Rule Confirmation Gate */}
        <AnimatePresence>
          {isAwaiting && (
            <motion.div
              className="floating-card confirm-gate-card"
              initial={{ opacity: 0, y: 16 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: -12 }}
              transition={{ duration: 0.35, ease: [0.16, 1, 0.3, 1] }}
            >
              <div className="card-header">
                <div>
                  <h3 className="font-display sub-title-lower">confirm extracted rules</h3>
                  <p className="muted-teal">
                    Toggle supported rules below. Unsupported items and parser warnings are listed
                    separately for manual review.
                  </p>
                </div>
                <span className="status-badge tone-info">AWAITING CONFIRMATION</span>
              </div>

              <div className="toggle-rule-grid">
                {rules.map((rule) => {
                  const checked = selectedRuleIds.includes(rule.id);
                  const target = rule.new_method
                    ? `${rule.old_receiver}.${rule.new_method}`
                    : `removed (${rule.replacement_note || "manual replacement"})`;
                  return (
                    <motion.label
                      key={rule.id}
                      className={`toggle-rule-card ${checked ? "toggle-rule-active" : ""}`}
                      whileHover={{ y: -2 }}
                      whileTap={{ scale: 0.98 }}
                    >
                      <input
                        type="checkbox"
                        checked={checked}
                        onChange={() => toggleRule(rule.id)}
                        disabled={busyAction}
                      />
                      <div className="toggle-rule-body">
                        <span className="rule-type-chip">{rule.type}</span>
                        <code>
                          {rule.old_receiver}.{rule.old_method} &rarr; {target}
                        </code>
                      </div>
                    </motion.label>
                  );
                })}
              </div>

              {unsupported.length > 0 && (
                <div className="dashed-subpanel">
                  <h4>Unsupported / Manual Changes ({unsupported.length})</h4>
                  <ul className="plain-list">
                    {unsupported.map((item, idx) => (
                      <li key={`${item.old_receiver}-${item.old_method}-${idx}`}>
                        <span className="status-badge tone-amber">
                          {item.label || "unsupported, manual"}
                        </span>{" "}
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
                <div className="dashed-subpanel">
                  <h4>Parser Warnings</h4>
                  <ul className="plain-list">
                    {warnings.map((w, idx) => (
                      <li key={idx}>{w}</li>
                    ))}
                  </ul>
                </div>
              )}

              <div className="confirm-actions">
                <motion.button
                  type="button"
                  className="btn-night-cta"
                  onClick={() => onConfirmRules(selectedRuleIds)}
                  disabled={busyAction}
                  whileHover={{ y: -2 }}
                  whileTap={{ scale: 0.97 }}
                >
                  {busyAction
                    ? "Submitting..."
                    : `Continue (${selectedRuleIds.length} selected)`}
                </motion.button>
                <motion.button
                  type="button"
                  className="btn-cancel-pill"
                  onClick={onCancelRun}
                  disabled={busyAction}
                  whileHover={{ y: -2 }}
                  whileTap={{ scale: 0.97 }}
                >
                  Cancel Run
                </motion.button>
              </div>
            </motion.div>
          )}
        </AnimatePresence>

        {/* Zero-rule or general warnings notice */}
        {zeroRuleWarning && (
          <div className="notice-amber-card" role="status">
            <strong>Changelog yielded no rules; verify manually.</strong>
            <ul>
              {warnings.map((w, idx) => (
                <li key={idx}>{w}</li>
              ))}
            </ul>
          </div>
        )}

        {!zeroRuleWarning && !isAwaiting && warnings.length > 0 && (
          <div className="notice-amber-card" role="status">
            <strong>Warnings</strong>
            <ul>
              {warnings.map((w, idx) => (
                <li key={idx}>{w}</li>
              ))}
            </ul>
          </div>
        )}

        {/* Filter bar + sliding layoutId tab rail */}
        <div className="floating-card workbench-shell">
          <div className="workbench-toolbar">
            <div className="tab-rail" role="tablist" aria-label="Workbench views">
              {TABS.map((tab) => {
                const isSelected = activeTab === tab.id;
                return (
                  <button
                    key={tab.id}
                    type="button"
                    role="tab"
                    aria-selected={isSelected}
                    className={`tab-pill-btn ${isSelected ? "tab-pill-selected" : ""}`}
                    onClick={() => {
                      setActiveTab(tab.id);
                      setSelectedItemIdx(0);
                    }}
                  >
                    {isSelected && (
                      <motion.span
                        layoutId="workbench-tab-pill"
                        className="tab-pill-bg"
                        transition={{ type: "spring", stiffness: 360, damping: 30 }}
                      />
                    )}
                    <span className="tab-pill-label">{tab.label}</span>
                  </button>
                );
              })}
            </div>

            <div className="toolbar-right">
              <input
                type="search"
                className="ice-input filter-input"
                placeholder="Filter file, call site, or reason..."
                value={filterText}
                onChange={(e) => {
                  setFilterText(e.target.value);
                  setSelectedItemIdx(0);
                }}
              />
              {paths.patch_available && activeRun && (
                <a
                  className="btn-night-cta btn-sm"
                  href={patchDownloadUrl(activeRun.id)}
                  download="migration.patch"
                >
                  Download patch
                </a>
              )}
              {paths.report_available && activeRun && (
                <a
                  className="btn-ice-secondary btn-sm"
                  href={reportDownloadUrl(activeRun.id)}
                  download="MIGRATION_REPORT.md"
                >
                  Download report
                </a>
              )}
            </div>
          </div>

          <div className="workbench-grid">
            {/* Left 6 columns: interactive items + recent session runs */}
            <div className="workbench-left">
              {activeTab === "edits" && (
                <div className="list-block">
                  <div className="list-block-head">
                    <h3>Patched Changes ({filteredEdits.length})</h3>
                    <span className="muted-teal">Select an edit to inspect</span>
                  </div>
                  {filteredEdits.length === 0 ? (
                    <p className="empty-hint">
                      {activeRun
                        ? "No applied edits for this run."
                        : "Start a migration run above to inspect patched changes."}
                    </p>
                  ) : (
                    <ul className="selectable-list">
                      {filteredEdits.map((edit, idx) => (
                        <li key={`${edit.file}-${edit.line}-${idx}`}>
                          <button
                            type="button"
                            className={`list-row-btn ${idx === selectedItemIdx ? "row-selected" : ""}`}
                            onClick={() => setSelectedItemIdx(idx)}
                          >
                            <div className="row-top">
                              <code>
                                {edit.file}:{edit.line || "?"}
                              </code>
                              <span
                                className={`status-badge ${
                                  edit.confidence === "high" ? "tone-green" : "tone-amber"
                                }`}
                              >
                                {edit.confidence}
                              </span>
                            </div>
                            <div className="row-sub">
                              <code>{edit.old_text}</code> &rarr; <code>{edit.new_text}</code>
                            </div>
                          </button>
                        </li>
                      ))}
                    </ul>
                  )}
                </div>
              )}

              {activeTab === "review" && (
                <div className="list-block">
                  <div className="list-block-head">
                    <h3>Needs Human Review ({filteredReviews.length})</h3>
                    <span className="muted-teal">Never auto-patched</span>
                  </div>
                  {filteredReviews.length === 0 ? (
                    <p className="empty-hint">No manual review items flagged.</p>
                  ) : (
                    <ul className="selectable-list">
                      {filteredReviews.map((item, idx) => (
                        <li key={`${item.file}-${item.line}-${idx}`}>
                          <button
                            type="button"
                            className={`list-row-btn ${idx === selectedItemIdx ? "row-selected" : ""}`}
                            onClick={() => setSelectedItemIdx(idx)}
                          >
                            <div className="row-top">
                              <code>
                                {item.file}:{item.line}
                              </code>
                              <span className="status-badge tone-amber">{item.confidence}</span>
                            </div>
                            <div className="row-sub">{item.source}</div>
                          </button>
                        </li>
                      ))}
                    </ul>
                  )}
                </div>
              )}

              {(activeTab === "report" || activeTab === "timeline") && (
                <div className="list-block">
                  <div className="list-block-head">
                    <h3>Session Runs ({recentRuns.length})</h3>
                    <span className="muted-teal">Click to switch inspector</span>
                  </div>
                  {recentRuns.length === 0 ? (
                    <p className="empty-hint">No runs started in this session yet.</p>
                  ) : (
                    <ul className="selectable-list">
                      {recentRuns.map((run) => {
                        const tone = getStatusTone(run.status);
                        const selected = run.id === activeRun?.id;
                        return (
                          <li key={run.id}>
                            <button
                              type="button"
                              className={`list-row-btn ${selected ? "row-selected" : ""}`}
                              onClick={() => onSelectRun(run.id)}
                            >
                              <div className="row-top">
                                <span className="repo-ellipsis" title={run.repo}>
                                  {run.repo}
                                </span>
                                <span className={`status-badge tone-${tone}`}>{run.status}</span>
                              </div>
                              <div className="row-sub tabular-nums">
                                #{run.id} &middot;{" "}
                                {new Date(run.started_at).toLocaleTimeString()}
                              </div>
                            </button>
                          </li>
                        );
                      })}
                    </ul>
                  )}
                </div>
              )}

              {/* Always keep recent runs accessible under edits/review too */}
              {(activeTab === "edits" || activeTab === "review") && recentRuns.length > 0 && (
                <div className="dashed-subpanel">
                  <div className="list-block-head">
                    <h4>Recent Session Runs ({recentRuns.length})</h4>
                  </div>
                  <ul className="selectable-list">
                    {recentRuns.map((run) => {
                      const tone = getStatusTone(run.status);
                      const selected = run.id === activeRun?.id;
                      return (
                        <li key={run.id}>
                          <button
                            type="button"
                            className={`list-row-btn ${selected ? "row-selected" : ""}`}
                            onClick={() => onSelectRun(run.id)}
                          >
                            <div className="row-top">
                              <span className="repo-ellipsis" title={run.repo}>
                                {run.repo}
                              </span>
                              <span className={`status-badge tone-${tone}`}>{run.status}</span>
                            </div>
                            <div className="row-sub tabular-nums">
                              #{run.id} &middot;{" "}
                              {new Date(run.started_at).toLocaleTimeString()}
                            </div>
                          </button>
                        </li>
                      );
                    })}
                  </ul>
                </div>
              )}
            </div>

            {/* Right 6 columns: #082A38 dark code/report inspector + dashed vertical timeline */}
            <div className="workbench-right">
              {activeTab === "edits" && (
                <div className="inspector-dark">
                  <div className="inspector-dark-head">
                    <span>ast patch inspector</span>
                    <span className="tabular-nums">
                      {selectedEdit
                        ? `${selectedEdit.file}:${selectedEdit.line || "?"}`
                        : "no edit selected"}
                    </span>
                  </div>
                  {selectedEdit ? (
                    <div className="inspector-diff">
                      <div className="diff-line-del">
                        - {selectedEdit.old_text}
                      </div>
                      <div className="diff-line-add">
                        + {selectedEdit.new_text}
                      </div>
                      <div className="inspector-meta-line">
                        kind: <span>{selectedEdit.kind}</span> &middot; confidence:{" "}
                        <span>{selectedEdit.confidence}</span>
                      </div>
                    </div>
                  ) : (
                    <p className="inspector-empty">
                      {activeRun
                        ? "No patched edits to preview for this run."
                        : "Run a migration to inspect verified before/after changes."}
                    </p>
                  )}
                </div>
              )}

              {activeTab === "review" && (
                <div className="inspector-dark">
                  <div className="inspector-dark-head">
                    <span>manual review detail</span>
                    <span className="tabular-nums">
                      {selectedReview
                        ? `${selectedReview.file}:${selectedReview.line}`
                        : "none"}
                    </span>
                  </div>
                  {selectedReview ? (
                    <div className="inspector-diff">
                      <div className="diff-line-add">{selectedReview.source}</div>
                      <p className="inspector-reason">{selectedReview.reason}</p>
                    </div>
                  ) : (
                    <p className="inspector-empty">
                      Low-confidence calls and unsupported changelog rules appear here with reasons.
                    </p>
                  )}

                  {unsupported.length > 0 && (
                    <div className="inspector-unsupported">
                      <h4>Unsupported Changelog Items ({unsupported.length})</h4>
                      <ul>
                        {unsupported.map((item, idx) => (
                          <li key={idx}>
                            [{item.label || "unsupported, manual"}] {item.old_receiver}.
                            {item.old_method}: {item.replacement_note}
                          </li>
                        ))}
                      </ul>
                    </div>
                  )}
                </div>
              )}

              {activeTab === "report" && (
                <div className="inspector-dark">
                  <div className="inspector-dark-head">
                    <span>MIGRATION_REPORT.md</span>
                    <span>{activeRun?.status || "idle"}</span>
                  </div>
                  {reportText ? (
                    <pre className="inspector-report-pre">{reportText}</pre>
                  ) : (
                    <p className="inspector-empty">
                      Report markdown appears here once the run finishes writing{" "}
                      <code>MIGRATION_REPORT.md</code>.
                    </p>
                  )}
                </div>
              )}

              {activeTab === "timeline" && (
                <div className="inspector-dark">
                  <div className="inspector-dark-head">
                    <span>live sse timeline</span>
                    <span className="tabular-nums">
                      phase: {activeRun?.phase || "idle"}
                    </span>
                  </div>
                  {attempts.length > 0 && (
                    <div className="inspector-attempts">
                      {attempts.map((a) => (
                        <div key={a.number} className="attempt-badge-line">
                          <strong>Attempt #{a.number}</strong> ({a.status})
                          {a.what_changed ? ` — ${a.what_changed}` : ""}
                          {typeof a.examples === "number"
                            ? ` [${a.examples} examples, ${a.failures ?? 0} failures]`
                            : ""}
                        </div>
                      ))}
                    </div>
                  )}
                  {events.length === 0 ? (
                    <p className="inspector-empty">
                      SSE pipeline events will stream here in real time.
                    </p>
                  ) : (
                    <ul className="dashed-timeline">
                      {events.map((ev) => (
                        <li key={ev.id} className="timeline-node">
                          <span
                            className={`timeline-dot ${
                              ev.type === "warning" ? "timeline-dot-warn" : ""
                            }`}
                          />
                          <div>
                            <div className="timeline-event-name">{ev.type}</div>
                            <div className="timeline-event-detail">
                              {formatEventSummary(ev)}
                            </div>
                          </div>
                        </li>
                      ))}
                    </ul>
                  )}
                </div>
              )}

              {/* Compact live timeline beneath non-timeline tabs while a run is active */}
              {activeTab !== "timeline" && activeRun && (
                <div className="dashed-subpanel">
                  <div className="list-block-head">
                    <h4>
                      Run Summary ({activeRun.phase || "done"})
                    </h4>
                    <span className="muted-teal tabular-nums">
                      {attempts.length} attempt(s)
                    </span>
                  </div>
                  {paths.branch && (
                    <p className="muted-teal">
                      Branch: <code>{paths.branch}</code>
                    </p>
                  )}
                  {events.length > 0 && (
                    <ul className="dashed-timeline dashed-timeline-light">
                      {events.slice(-4).map((ev) => (
                        <li key={ev.id} className="timeline-node">
                          <span className="timeline-dot" />
                          <div>
                            <span className="timeline-light-type">{ev.type}</span>{" "}
                            <span className="muted-teal">{formatEventSummary(ev)}</span>
                          </div>
                        </li>
                      ))}
                    </ul>
                  )}
                </div>
              )}
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
