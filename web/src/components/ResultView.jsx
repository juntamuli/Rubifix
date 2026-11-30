import React from "react";
import { patchDownloadUrl, reportDownloadUrl } from "../api/client.js";
import { getStatusTone } from "../utils/status.js";

export default function ResultView({ run, reportText }) {
  if (!run) return null;

  const tone = getStatusTone(run.status);
  const summary = run.findings_summary || {};
  const appliedEdits = summary.applied_edits || [];
  const reviewItems = summary.review_items || [];
  const unsupported = run.unsupported || [];
  const warnings = run.warnings || [];
  const paths = run.result_paths || {};
  const zeroRuleWarning =
    run.status === "NO CHANGES NEEDED" && warnings.length > 0;

  return (
    <section className="card result-card">
      <div className="card-header">
        <div>
          <h2>Migration Result</h2>
          <p className="muted">
            {run.repo}
            {paths.branch ? ` · Branch: ${paths.branch}` : ""}
          </p>
        </div>
        <span className={`status-badge tone-${tone}`} data-status-tone={tone}>
          {run.status}
        </span>
      </div>

      {zeroRuleWarning && (
        <div className="notice-amber" role="status">
          <strong>Changelog yielded no rules; verify manually.</strong>
          <ul>
            {warnings.map((w, idx) => (
              <li key={idx}>{w}</li>
            ))}
          </ul>
        </div>
      )}

      {!zeroRuleWarning && warnings.length > 0 && (
        <div className="notice-amber" role="status">
          <strong>Warnings</strong>
          <ul>
            {warnings.map((w, idx) => (
              <li key={idx}>{w}</li>
            ))}
          </ul>
        </div>
      )}

      <div className="stats-grid">
        <div className="stat-box">
          <span className="stat-label">Files Scanned</span>
          <strong className="stat-value">{summary.scanned_files ?? 0}</strong>
        </div>
        <div className="stat-box">
          <span className="stat-label">Total Findings</span>
          <strong className="stat-value">{summary.total_findings ?? 0}</strong>
        </div>
        <div className="stat-box">
          <span className="stat-label">Patched Changes</span>
          <strong className="stat-value">{appliedEdits.length}</strong>
        </div>
        <div className="stat-box">
          <span className="stat-label">Needs Review</span>
          <strong className="stat-value">{reviewItems.length}</strong>
        </div>
      </div>

      <div className="download-bar">
        {paths.patch_available && (
          <a
            className="btn-primary"
            href={patchDownloadUrl(run.id)}
            download="migration.patch"
          >
            Download migration.patch
          </a>
        )}
        {paths.report_available && (
          <a
            className="btn-secondary"
            href={reportDownloadUrl(run.id)}
            download="MIGRATION_REPORT.md"
          >
            Download MIGRATION_REPORT.md
          </a>
        )}
      </div>

      <div className="result-section">
        <h3>Patched Changes ({appliedEdits.length})</h3>
        {appliedEdits.length === 0 ? (
          <p className="muted">No edits were applied.</p>
        ) : (
          <ul className="diff-list">
            {appliedEdits.map((edit, idx) => (
              <li key={idx} className="diff-item">
                <div className="diff-meta">
                  <code>
                    {edit.file}:{edit.line || "?"}
                  </code>
                  <span className={`confidence-pill conf-${edit.confidence}`}>
                    {edit.confidence}
                  </span>
                </div>
                <div className="diff-change">
                  <code className="code-old">- {edit.old_text}</code>
                  <code className="code-new">+ {edit.new_text}</code>
                </div>
              </li>
            ))}
          </ul>
        )}
      </div>

      <div className="result-section">
        <h3>Needs Human Review ({reviewItems.length})</h3>
        {reviewItems.length === 0 ? (
          <p className="muted">No manual review items flagged.</p>
        ) : (
          <ul className="review-list">
            {reviewItems.map((item, idx) => (
              <li key={idx} className="review-item">
                <div>
                  <code>
                    {item.file}:{item.line}
                  </code>{" "}
                  <code>{item.source}</code>
                </div>
                <div className="review-reason">{item.reason}</div>
              </li>
            ))}
          </ul>
        )}
      </div>

      {unsupported.length > 0 && (
        <div className="result-section">
          <h3>Unsupported Changelog Items ({unsupported.length})</h3>
          <ul className="info-list">
            {unsupported.map((item, idx) => (
              <li key={idx}>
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

      {reportText && (
        <div className="result-section">
          <h3>MIGRATION_REPORT.md</h3>
          <pre className="report-pre">{reportText}</pre>
        </div>
      )}
    </section>
  );
}
