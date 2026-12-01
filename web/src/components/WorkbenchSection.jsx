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

const FILTERS = [
  { id: "all", label: "All", tab: null },
  { id: "review", label: "Needs Review", tab: "review" },
  { id: "queued", label: "Queued", tab: "timeline" },
  { id: "patched", label: "Patched", tab: "edits" },
  { id: "verified", label: "Verified", tab: "report" }
];

const PATTERNS = [
  {
    eyebrow: "rename · high confidence",
    title: "Call-site Rename",
    body: "Replaces a renamed method when the changelog rule is a supported rename and the receiver scores high.",
    action: "Start a migration",
    target: "hero"
  },
  {
    eyebrow: "removed · manual review",
    title: "Removed Call Review",
    body: "Flags deleted methods for a person instead of guessing a replacement the suite might still miss.",
    action: "Open the queue",
    target: "queue"
  },
  {
    eyebrow: "worktree · isolated branch",
    title: "Patch, Test, Retry",
    body: "Applies the edit on a rubifix branch and reruns RSpec up to three times. Main stays untouched.",
    action: "Read the safety line",
    target: "guarantees"
  }
];

function repoLabel(repo) {
  if (!repo) return "Migration";
  const parts = String(repo).replace(/\/+$/, "").split("/");
  return parts[parts.length - 1] || repo;
}

function displayStatus(status) {
  if (status === "RUNNING" || status === "AWAITING CONFIRMATION") return "Queued";
  if (status === "SUCCESS" || status === "DRY RUN") return "Patched";
  if (status === "NO CHANGES NEEDED") return "Verified";
  if (status === "NEEDS REVIEW") return "Needs Review";
  return status || "Idle";
}

function riskClass(status) {
  if (status === "NEEDS REVIEW" || status === "FAILED" || status === "BASELINE FAILED") return "risk-high";
  if (status === "SUCCESS" || status === "DRY RUN" || status === "NO CHANGES NEEDED") return "risk-ok";
  return "risk-mid";
}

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
  busyAction,
  onJumpForm
}) {
  const [activeTab, setActiveTab] = useState("edits");
  const [queueFilter, setQueueFilter] = useState("all");
  const [filterText, setFilterText] = useState("");
  const [selectedRuleIds, setSelectedRuleIds] = useState([]);
  const [selectedItemIdx, setSelectedItemIdx] = useState(0);
  const [copiedKey, setCopiedKey] = useState(null);

  const handleCopyText = async (key, text) => {
    if (!text || !navigator.clipboard?.writeText) return;
    try {
      await navigator.clipboard.writeText(text);
      setCopiedKey(key);
      setTimeout(() => setCopiedKey(null), 1600);
    } catch {
      // Clipboard blocked
    }
  };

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
  const filteredRuns = useMemo(() => {
    return recentRuns.filter((run) => {
      if (queueFilter === "review") return run.status === "NEEDS REVIEW";
      if (queueFilter === "queued") return isActiveStatus(run.status);
      if (queueFilter === "patched") return run.status === "SUCCESS" || run.status === "DRY RUN";
      if (queueFilter === "verified") return run.status === "SUCCESS" || run.status === "NO CHANGES NEEDED";
      return true;
    }).filter((run) => {
      if (!query) return true;
      return (
        run.repo?.toLowerCase().includes(query) ||
        run.id?.toLowerCase().includes(query) ||
        run.status?.toLowerCase().includes(query)
      );
    });
  }, [recentRuns, queueFilter, query]);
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
  const findingTotal =
    summary.total_findings || appliedEdits.length + reviewItems.length;
  const breakage =
    findingTotal > 0 ? Math.min(100, Math.round((reviewItems.length / findingTotal) * 100)) : 0;
  const activeCount = recentRuns.filter((run) => isActiveStatus(run.status)).length;

  return (
    <section id="workbench" className="workbench-section bg-sky-dots">
      <div className="section-inner">
        <motion.div
          className="workbench-heading-row"
          initial={{ opacity: 0, y: 24 }}
          whileInView={{ opacity: 1, y: 0 }}
          viewport={{ once: true, amount: 0.25 }}
          transition={{ duration: 0.5, ease: [0.16, 1, 0.3, 1] }}
        >
          <h2 className="font-display wb-display">
            migration
            <br />
            workbench
          </h2>
          <div className="workbench-status-controls">
            {activeRun && (
              <span className={`status-badge tone-${statusTone}`} data-status-tone={statusTone}>
                {activeRun.status}
              </span>
            )}
            {isRunningOrAwaiting && (
              <button
                type="button"
                className="btn-cancel-pill"
                onClick={onCancelRun}
                disabled={busyAction}
              >
                {busyAction ? "Cancelling..." : "Cancel Run"}
              </button>
            )}
            <motion.button
              type="button"
              className="queue-migration-btn"
              onClick={onJumpForm}
              whileHover={{ y: -2 }}
              whileTap={{ scale: 0.97 }}
            >
              + Queue Migration
            </motion.button>
          </div>
        </motion.div>

        <div className="kpi-grid">
          <motion.button
            type="button"
            className="kpi-card kpi-card-btn"
            onClick={() => {
              setQueueFilter("all");
              document.getElementById("queue")?.scrollIntoView({ behavior: "smooth", block: "nearest" });
            }}
            initial={{ opacity: 0, y: 22 }}
            whileInView={{ opacity: 1, y: 0 }}
            viewport={{ once: true, amount: 0.25 }}
            transition={{ duration: 0.45, delay: 0, ease: [0.16, 1, 0.3, 1] }}
            whileHover={{ y: -3 }}
            whileTap={{ scale: 0.985 }}
          >
            <span className="kpi-label">Active Migrations</span>
            <AnimatedCount value={activeCount || recentRuns.length} />
            <span className="kpi-sub">Session runs on this machine</span>
          </motion.button>
          <motion.button
            type="button"
            className={`kpi-card kpi-card-btn ${appliedEdits.length > 0 ? "kpi-card-good" : ""}`}
            onClick={() => {
              setActiveTab("edits");
              setQueueFilter("patched");
            }}
            initial={{ opacity: 0, y: 22 }}
            whileInView={{ opacity: 1, y: 0 }}
            viewport={{ once: true, amount: 0.25 }}
            transition={{ duration: 0.45, delay: 0.06, ease: [0.16, 1, 0.3, 1] }}
            whileHover={{ y: -3 }}
            whileTap={{ scale: 0.985 }}
          >
            <span className="kpi-label">Patched &amp; Verified</span>
            <AnimatedCount value={appliedEdits.length} />
            <span className="kpi-sub">Verified AST edits</span>
          </motion.button>
          <motion.button
            type="button"
            className="kpi-card kpi-card-btn"
            onClick={() => {
              setActiveTab("review");
              setQueueFilter("review");
            }}
            initial={{ opacity: 0, y: 22 }}
            whileInView={{ opacity: 1, y: 0 }}
            viewport={{ once: true, amount: 0.25 }}
            transition={{ duration: 0.45, delay: 0.12, ease: [0.16, 1, 0.3, 1] }}
            whileHover={{ y: -3 }}
            whileTap={{ scale: 0.985 }}
          >
            <span className="kpi-label">Needs Review</span>
            <strong
              className={`kpi-value tabular-nums ${
                reviewItems.length > 0 ? "kpi-value-alert" : ""
              }`}
            >
              {reviewItems.length}
            </strong>
            <span className="kpi-sub">Manual call sites</span>
          </motion.button>
          <motion.button
            type="button"
            className="kpi-card kpi-card-btn"
            onClick={() => setActiveTab("report")}
            initial={{ opacity: 0, y: 22 }}
            whileInView={{ opacity: 1, y: 0 }}
            viewport={{ once: true, amount: 0.25 }}
            transition={{ duration: 0.45, delay: 0.18, ease: [0.16, 1, 0.3, 1] }}
            whileHover={{ y: -3 }}
            whileTap={{ scale: 0.985 }}
          >
            <span className="kpi-label">Breakage Index</span>
            <span className="kpi-value tabular-nums">
              {breakage}
              <span className="kpi-denom"> / 100</span>
            </span>
            <span className="kpi-sub">
              {findingTotal > 0 ? `${summary.scanned_files ?? 0} files scanned` : "No findings yet"}
            </span>
          </motion.button>
        </div>

        <div className="pattern-grid">
          {PATTERNS.map((pattern, idx) => (
            <motion.article
              key={pattern.title}
              className="pattern-card"
              initial={{
                opacity: 0,
                x: idx === 0 ? -24 : idx === 2 ? 24 : 0,
                y: 22
              }}
              whileInView={{ opacity: 1, x: 0, y: 0 }}
              viewport={{ once: true, amount: 0.2 }}
              transition={{ duration: 0.5, delay: idx * 0.08, ease: [0.16, 1, 0.3, 1] }}
              whileHover={{ y: -4 }}
            >
              <div className="pattern-top">
                <span>{pattern.eyebrow}</span>
                <span className="pattern-mark" aria-hidden="true" />
              </div>
              <h3>{pattern.title}</h3>
              <p>{pattern.body}</p>
              <button
                type="button"
                className="pattern-link"
                onClick={() =>
                  document.getElementById(pattern.target)?.scrollIntoView({
                    behavior: "smooth",
                    block: "start"
                  })
                }
              >
                {pattern.action}
              </button>
            </motion.article>
          ))}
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

        <motion.div
          className="wb-filterbar"
          initial={{ opacity: 0, y: 18 }}
          whileInView={{ opacity: 1, y: 0 }}
          viewport={{ once: true, amount: 0.2 }}
          transition={{ duration: 0.45, ease: [0.16, 1, 0.3, 1] }}
        >
          <label className="wb-search">
            <span className="pill-search-icon" aria-hidden="true">
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2">
                <circle cx="11" cy="11" r="7" />
                <line x1="21" y1="21" x2="16.65" y2="16.65" />
              </svg>
            </span>
            <input
              type="search"
              placeholder="Filter by run, repo, file, or call site..."
              value={filterText}
              onChange={(e) => {
                setFilterText(e.target.value);
                setSelectedItemIdx(0);
              }}
              aria-label="Filter migrations"
            />
          </label>
          <div className="wb-filter-pills" role="tablist" aria-label="Migration filters">
            {FILTERS.map((filter) => {
              const selected = queueFilter === filter.id;
              return (
                <button
                  key={filter.id}
                  type="button"
                  role="tab"
                  aria-selected={selected}
                  className={`wb-filter-pill ${selected ? "wb-filter-pill-on" : ""}`}
                  onClick={() => {
                    setQueueFilter(filter.id);
                    if (filter.tab) setActiveTab(filter.tab);
                    setSelectedItemIdx(0);
                  }}
                >
                  {filter.label}
                </button>
              );
            })}
          </div>
        </motion.div>

        <div className="workbench-grid">
            <motion.div
              className="panel-card workbench-left"
              id="queue"
              initial={{ opacity: 0, x: -20, y: 16 }}
              whileInView={{ opacity: 1, x: 0, y: 0 }}
              viewport={{ once: true, amount: 0.12 }}
              transition={{ duration: 0.5, ease: [0.16, 1, 0.3, 1] }}
            >
              <div className="queue-head">
                <h3>Migration Queue ({filteredRuns.length})</h3>
                <span>Select a job to inspect the AST diff</span>
              </div>
              {filteredRuns.length === 0 ? (
                <p className="empty-hint">No migrations in this filter yet.</p>
              ) : (
                <ul className="queue-list">
                  {filteredRuns.map((run) => {
                    const selected = run.id === activeRun?.id;
                    return (
                      <li key={run.id}>
                        <button
                          type="button"
                          className={`queue-row ${selected ? "queue-row-on" : ""}`}
                          onClick={() => onSelectRun(run.id)}
                        >
                          <div className="queue-main">
                            <div className="queue-title-line">
                              <span className="queue-id tabular-nums">{run.id.slice(0, 8)}</span>
                              <span className="queue-name">{repoLabel(run.repo)}</span>
                              <span className={`queue-status ${riskClass(run.status)}`}>
                                {displayStatus(run.status)}
                              </span>
                            </div>
                            <div className="queue-meta" title={run.repo}>
                              {run.repo}
                            </div>
                          </div>
                          <div className="queue-side">
                            <span className="queue-est-label">Started</span>
                            <span className="queue-est tabular-nums">
                              {new Date(run.started_at).toLocaleTimeString([], {
                                hour: "numeric",
                                minute: "2-digit"
                              })}
                            </span>
                            <span className={`queue-risk ${riskClass(run.status)}`}>
                              {run.status === "NEEDS REVIEW" || run.status === "FAILED"
                                ? "Breaking"
                                : "Low"}
                            </span>
                          </div>
                        </button>
                      </li>
                    );
                  })}
                </ul>
              )}

              {activeTab === "edits" && filteredEdits.length > 0 && (
                <div className="queue-sublist">
                  <h4>Patched changes</h4>
                  <ul className="queue-list">
                    {filteredEdits.map((edit, idx) => (
                      <li key={`${edit.file}-${edit.line}-${idx}`}>
                        <button
                          type="button"
                          className={`queue-row ${idx === selectedItemIdx ? "queue-row-on" : ""}`}
                          onClick={() => setSelectedItemIdx(idx)}
                        >
                          <div className="queue-main">
                            <div className="queue-title-line">
                              <span className="queue-name">
                                {edit.file}:{edit.line || "?"}
                              </span>
                            </div>
                            <div className="queue-meta">
                              {edit.old_text} → {edit.new_text}
                            </div>
                          </div>
                          <div className="queue-side">
                            <span className={`queue-risk ${edit.confidence === "high" ? "risk-ok" : "risk-mid"}`}>
                              {edit.confidence}
                            </span>
                          </div>
                        </button>
                      </li>
                    ))}
                  </ul>
                </div>
              )}

              {activeTab === "review" && filteredReviews.length > 0 && (
                <div className="queue-sublist">
                  <h4>Needs a person</h4>
                  <ul className="queue-list">
                    {filteredReviews.map((item, idx) => (
                      <li key={`${item.file}-${item.line}-${idx}`}>
                        <button
                          type="button"
                          className={`queue-row ${idx === selectedItemIdx ? "queue-row-on" : ""}`}
                          onClick={() => setSelectedItemIdx(idx)}
                        >
                          <div className="queue-main">
                            <div className="queue-title-line">
                              <span className="queue-name">
                                {item.file}:{item.line}
                              </span>
                            </div>
                            <div className="queue-meta">{item.source}</div>
                          </div>
                        </button>
                      </li>
                    ))}
                  </ul>
                </div>
              )}
            </motion.div>

            <motion.div
              className="panel-card workbench-right"
              initial={{ opacity: 0, x: 20, y: 16 }}
              whileInView={{ opacity: 1, x: 0, y: 0 }}
              viewport={{ once: true, amount: 0.12 }}
              transition={{ duration: 0.5, delay: 0.08, ease: [0.16, 1, 0.3, 1] }}
            >
              <div className="detail-head">
                <div>
                  <p className="detail-kicker tabular-nums">
                    {activeRun ? `${activeRun.id.slice(0, 8)} · ${activeRun.phase || "done"}` : "No run selected"}
                  </p>
                  <h3>{activeRun ? repoLabel(activeRun.repo) : "AST Codemod Preview"}</h3>
                  <p className="detail-path">{activeRun?.repo || "Queue a migration to preview the diff."}</p>
                </div>
                <span className={`breaking-pill ${breakage > 0 ? "breaking-pill-hot" : ""}`}>
                  {breakage > 0 ? `Breaking (${breakage}/100)` : "Clear"}
                </span>
              </div>
              <div className="detail-subhead">
                <div className="tab-rail" role="tablist" aria-label="Inspector views">
                  {[
                    { id: "edits", label: `Edits (${appliedEdits.length})` },
                    { id: "review", label: `Review (${reviewItems.length})` },
                    { id: "report", label: "Report" },
                    { id: "timeline", label: `Timeline (${events.length})` }
                  ].map((tab) => {
                    const isSelected = activeTab === tab.id;
                    return (
                      <button
                        key={tab.id}
                        type="button"
                        role="tab"
                        aria-selected={isSelected}
                        className={`tab-pill-btn ${isSelected ? "tab-pill-selected" : ""}`}
                        onClick={() => setActiveTab(tab.id)}
                      >
                        {isSelected && (
                          <motion.span
                            layoutId="wbInspectorTabBg"
                            className="tab-pill-bg"
                            transition={{ type: "spring", stiffness: 360, damping: 32 }}
                          />
                        )}
                        <span className="tab-pill-label">{tab.label}</span>
                      </button>
                    );
                  })}
                </div>
                <span>
                  Status: {activeRun ? displayStatus(activeRun.status) : "Idle"}
                  {paths.patch_available && activeRun && (
                    <>
                      {" · "}
                      <a href={patchDownloadUrl(activeRun.id)} download="migration.patch">
                        patch
                      </a>
                    </>
                  )}
                  {paths.report_available && activeRun && (
                    <>
                      {" · "}
                      <a href={reportDownloadUrl(activeRun.id)} download="MIGRATION_REPORT.md">
                        report
                      </a>
                    </>
                  )}
                </span>
              </div>
              {activeTab === "edits" && (
                <div className="inspector-dark">
                  <div className="inspector-dark-head">
                    <span>− Legacy → + Rubifix target</span>
                    <div className="inspector-head-actions">
                      <span className="tabular-nums">
                        {selectedEdit
                          ? `${selectedEdit.file}:${selectedEdit.line || "?"}`
                          : "no edit selected"}
                      </span>
                      {selectedEdit && (
                        <button
                          type="button"
                          className="inspector-copy-btn"
                          onClick={() =>
                            handleCopyText(
                              "edit",
                              `- ${selectedEdit.old_text}\n+ ${selectedEdit.new_text}`
                            )
                          }
                        >
                          {copiedKey === "edit" ? "Copied" : "Copy"}
                        </button>
                      )}
                    </div>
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
            </motion.div>
          </div>
      </div>
    </section>
  );
}
