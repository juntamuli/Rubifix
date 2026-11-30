import React, { useState } from "react";
import { AnimatePresence, motion } from "motion/react";

export default function RunForm({
  form,
  onChange,
  onSubmit,
  submitting,
  disabled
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
    <form className="minimal-wizard-card" onSubmit={handleFormSubmit}>
      <div className="wizard-steps-indicator" aria-label="Setup steps">
        {[
          { num: 1, label: "Repository" },
          { num: 2, label: "Changelog" },
          { num: 3, label: "Confirm & Run" }
        ].map((item) => {
          const active = step === item.num;
          const done = step > item.num;
          const reachable =
            item.num === 1 ||
            (item.num === 2 && hasRepo) ||
            (item.num === 3 && hasRepo && hasChangelog);
          return (
            <button
              key={item.num}
              type="button"
              className={`wizard-step-pill ${active ? "wizard-step-active" : ""} ${
                done ? "wizard-step-done" : ""
              }`}
              disabled={!reachable}
              onClick={() => reachable && setStep(item.num)}
            >
              <span className="tabular-nums">0{item.num}</span>
              <span>{item.label}</span>
            </button>
          );
        })}
      </div>

      <AnimatePresence mode="wait">
        {step === 1 && (
          <motion.div
            key="step-1"
            className="wizard-pane"
            initial={{ opacity: 0, y: 10 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: -10 }}
            transition={{ duration: 0.22, ease: [0.16, 1, 0.3, 1] }}
          >
            <label htmlFor="repo-input" className="wizard-prompt">
              Paste a local repo path or https:// git URL
            </label>
            <div className="wizard-inline-bar">
              <input
                id="repo-input"
                className="ice-input wizard-main-input"
                type="text"
                value={form.repo}
                onChange={(e) => onChange("repo", e.target.value)}
                onKeyDown={(e) => handleStepKeyDown(e, 2, hasRepo)}
                placeholder="/path/to/ruby-repo or https://github.com/org/repo.git"
                autoComplete="off"
                autoFocus
              />
              <motion.button
                type="button"
                className="btn-night-cta"
                disabled={!hasRepo}
                onClick={() => setStep(2)}
                whileHover={hasRepo ? { y: -2 } : undefined}
                whileTap={hasRepo ? { scale: 0.97 } : undefined}
              >
                Next &rarr;
              </motion.button>
            </div>
          </motion.div>
        )}

        {step === 2 && (
          <motion.div
            key="step-2"
            className="wizard-pane"
            initial={{ opacity: 0, y: 10 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: -10 }}
            transition={{ duration: 0.22, ease: [0.16, 1, 0.3, 1] }}
          >
            <div className="wizard-context-chip">
              <span className="repo-ellipsis">{form.repo.trim()}</span>
              <button type="button" className="btn-link" onClick={() => setStep(1)}>
                Edit
              </button>
            </div>

            <div className="label-row">
              <label htmlFor="changelog-input" className="wizard-prompt">
                Paste changelog or upload file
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
              rows={5}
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
            className="wizard-pane"
            initial={{ opacity: 0, y: 10 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: -10 }}
            transition={{ duration: 0.22, ease: [0.16, 1, 0.3, 1] }}
          >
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
                {submitting ? "Starting Run..." : "Run Migration"}
              </motion.button>
            </div>
          </motion.div>
        )}
      </AnimatePresence>
    </form>
  );
}
