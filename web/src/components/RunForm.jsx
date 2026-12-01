import React, { useState } from "react";
import { AnimatePresence, motion } from "motion/react";

const SAMPLE_CHANGELOG = `# HTTP 3.0.0

## Breaking changes

- \`HTTP.fetch(url)\` has been renamed to \`HTTP.request(url)\`.
- \`HTTP.get_json(url)\` has been removed. Use \`HTTP.request(url, format: :json)\` instead.`;

export default function RunForm({
  form,
  onChange,
  onSubmit,
  submitting,
  disabled,
  recentRuns = [],
  onSelectRun
}) {
  const [step, setStep] = useState(1);

  const hasRepo = form.repo.trim().length > 0;
  const hasChangelog = form.changelogText.trim().length > 0;
  const canLaunch =
    !submitting &&
    !disabled &&
    form.trustRepoCode === true &&
    hasRepo &&
    hasChangelog &&
    form.model.trim().length > 0;

  const handleFileUpload = async (event) => {
    const file = event.target.files?.[0];
    if (!file) return;
    const text = await file.text();
    onChange("changelogText", text);
  };

  const handleLoadSample = () => {
    onChange("repo", "./demo_repo");
    if (!form.changelogText.trim()) {
      onChange("changelogText", SAMPLE_CHANGELOG);
    }
    setStep(2);
  };

  const handleStepKeyDown = (event, nextStep, valid) => {
    if (event.key === "Enter" && !event.shiftKey && valid) {
      event.preventDefault();
      setStep(nextStep);
    }
  };

  const handleFormSubmit = (event) => {
    event.preventDefault();
    if (step === 1) {
      if (hasRepo) setStep(2);
      return;
    }
    if (step === 2) {
      if (hasChangelog) setStep(3);
      return;
    }
    if (canLaunch) {
      onSubmit(event);
    }
  };

  return (
    <form className="pill-wizard-wrap" onSubmit={handleFormSubmit}>
      <AnimatePresence mode="wait">
        {step === 1 && (
          <motion.div
            key="step-1"
            initial={{ opacity: 0, y: 8 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: -8 }}
            transition={{ duration: 0.2, ease: [0.16, 1, 0.3, 1] }}
          >
            <div className="hero-pill-bar">
              <span className="pill-search-icon" aria-hidden="true">
                <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round">
                  <circle cx="11" cy="11" r="7" />
                  <line x1="21" y1="21" x2="16.65" y2="16.65" />
                </svg>
              </span>
              <input
                id="repo-input"
                className="pill-bar-input"
                type="text"
                value={form.repo}
                onChange={(e) => onChange("repo", e.target.value)}
                onKeyDown={(e) => handleStepKeyDown(e, 2, hasRepo)}
                placeholder="Scan a local repo path or git URL (e.g. ./demo_repo)"
                aria-label="Repository local path or https git URL"
                autoComplete="off"
              />
              <motion.button
                type="button"
                className="btn-pill-cta"
                disabled={!hasRepo}
                onClick={() => setStep(2)}
                whileHover={hasRepo ? { y: -1 } : undefined}
                whileTap={hasRepo ? { scale: 0.97 } : undefined}
              >
                Inspect Migration →
              </motion.button>
            </div>

            <div className="quick-runs-row">
              <button
                type="button"
                className="quick-run-chip quick-run-demo"
                onClick={handleLoadSample}
              >
                Try ./demo_repo sample →
              </button>

              {recentRuns.length > 0 && (
                <>
                  <span className="quick-runs-label">Recent:</span>
                  {recentRuns.slice(0, 4).map((run) => (
                    <button
                      key={run.id}
                      type="button"
                      className="quick-run-chip tabular-nums"
                      onClick={() => onSelectRun?.(run.id)}
                      title={`${run.repo} (${run.status})`}
                    >
                      {run.id.slice(0, 8)}
                    </button>
                  ))}
                </>
              )}
            </div>
          </motion.div>
        )}

        {step === 2 && (
          <motion.div
            key="step-2"
            className="floating-step-card"
            initial={{ opacity: 0, y: 10 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: -10 }}
            transition={{ duration: 0.22, ease: [0.16, 1, 0.3, 1] }}
          >
            <div className="wizard-steps-indicator" aria-label="Migration setup steps">
              <button type="button" className="wizard-step-pill wizard-step-done" onClick={() => setStep(1)}>
                1. Repo
              </button>
              <span className="wizard-step-pill wizard-step-active">2. Changelog</span>
              <button
                type="button"
                className="wizard-step-pill"
                disabled={!hasChangelog}
                onClick={() => setStep(3)}
              >
                3. Launch
              </button>
            </div>

            <div className="wizard-context-chip">
              <span className="repo-ellipsis">{form.repo.trim()}</span>
              <button type="button" className="btn-link" onClick={() => setStep(1)}>
                Change repo
              </button>
            </div>

            <div className="label-row">
              <label htmlFor="changelog-input" className="wizard-prompt">
                Paste changelog or upload a file
              </label>
              <label className="upload-pill">
                Upload .md / .txt
                <input
                  type="file"
                  accept=".md,.txt,.markdown,text/plain,text/markdown"
                  onChange={handleFileUpload}
                  hidden
                />
              </label>
            </div>

            <textarea
              id="changelog-input"
              className="ice-input"
              rows={4}
              value={form.changelogText}
              onChange={(e) => onChange("changelogText", e.target.value)}
              placeholder="- HTTP.fetch(url) renamed to HTTP.request(url)"
              autoFocus
            />

            <div className="wizard-nav-row">
              <button
                type="button"
                className="btn-ice-secondary"
                onClick={() => setStep(1)}
              >
                &larr; Back
              </button>
              <motion.button
                type="button"
                className="btn-night-cta"
                disabled={!hasChangelog}
                onClick={() => setStep(3)}
                whileHover={hasChangelog ? { y: -2 } : undefined}
                whileTap={hasChangelog ? { scale: 0.97 } : undefined}
              >
                Next &rarr;
              </motion.button>
            </div>
          </motion.div>
        )}

        {step === 3 && (
          <motion.div
            key="step-3"
            className="floating-step-card"
            initial={{ opacity: 0, y: 10 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: -10 }}
            transition={{ duration: 0.22, ease: [0.16, 1, 0.3, 1] }}
          >
            <div className="wizard-steps-indicator" aria-label="Migration setup steps">
              <button type="button" className="wizard-step-pill wizard-step-done" onClick={() => setStep(1)}>
                1. Repo
              </button>
              <button type="button" className="wizard-step-pill wizard-step-done" onClick={() => setStep(2)}>
                2. Changelog
              </button>
              <span className="wizard-step-pill wizard-step-active">3. Launch</span>
            </div>

            <div className="wizard-summary-box">
              <div>
                <span className="summary-key">repo</span>
                <code className="repo-ellipsis">{form.repo.trim()}</code>
              </div>
              <div>
                <span className="summary-key">changelog</span>
                <span className="tabular-nums">
                  {form.changelogText.trim().split("\n").length} line(s)
                </span>
              </div>
            </div>

            <div className="checkbox-stack">
              <label className="check-row">
                <input
                  type="checkbox"
                  checked={form.dryRun}
                  onChange={(e) => onChange("dryRun", e.target.checked)}
                />
                <span>Dry run (scan &amp; report only)</span>
              </label>

              <label className="check-row">
                <input
                  type="checkbox"
                  checked={form.allowDirty}
                  onChange={(e) => onChange("allowDirty", e.target.checked)}
                />
                <span>Allow dirty working tree</span>
              </label>

              <label className="check-row trust-ack-row">
                <input
                  type="checkbox"
                  checked={form.trustRepoCode}
                  onChange={(e) => onChange("trustRepoCode", e.target.checked)}
                />
                <span>
                  <strong>I understand tests execute this repo&apos;s code</strong>
                </span>
              </label>
            </div>

            <div className="wizard-nav-row">
              <button
                type="button"
                className="btn-ice-secondary"
                onClick={() => setStep(2)}
              >
                &larr; Back
              </button>
              <motion.button
                type="submit"
                className="btn-night-cta"
                disabled={!canLaunch}
                whileHover={canLaunch ? { y: -2 } : undefined}
                whileTap={canLaunch ? { scale: 0.97 } : undefined}
              >
                {submitting ? "Starting Run..." : "Run Migration →"}
              </motion.button>
            </div>
          </motion.div>
        )}
      </AnimatePresence>
    </form>
  );
}
