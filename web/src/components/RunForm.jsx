import React from "react";
import { motion } from "motion/react";

export default function RunForm({
  form,
  onChange,
  onSubmit,
  submitting,
  disabled
}) {
  const handleFileUpload = async (event) => {
    const file = event.target.files?.[0];
    if (!file) return;
    const text = await file.text();
    onChange("changelogText", text);
  };

  const canSubmit =
    !submitting &&
    !disabled &&
    form.trustRepoCode === true &&
    form.repo.trim().length > 0 &&
    form.changelogText.trim().length > 0 &&
    form.model.trim().length > 0;

  return (
    <form className="floating-card hero-form-card" onSubmit={onSubmit}>
      <div className="form-header-row">
        <div>
          <h2 className="font-display form-title-lower">launch a migration</h2>
          <p className="muted-teal">
            Target runs in an isolated temporary git worktree; original branch stays untouched.
          </p>
        </div>
        <span className="pill-ice">127.0.0.1 only</span>
      </div>

      <div className="field">
        <label htmlFor="repo-input">Repository (local path or https:// git URL)</label>
        <input
          id="repo-input"
          className="ice-input"
          type="text"
          value={form.repo}
          onChange={(e) => onChange("repo", e.target.value)}
          placeholder="/path/to/ruby-repo or https://github.com/org/repo.git"
          autoComplete="off"
        />
      </div>

      <div className="field">
        <div className="label-row">
          <label htmlFor="changelog-input">Changelog</label>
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
          placeholder="Paste breaking changes from CHANGELOG.md or upload a file..."
        />
      </div>

      <div className="form-grid-3">
        <div className="field">
          <label htmlFor="provider-select">Provider</label>
          <select
            id="provider-select"
            className="ice-input"
            value={form.provider}
            onChange={(e) => onChange("provider", e.target.value)}
          >
            <option value="ollama">Ollama (default)</option>
            <option value="lmstudio">LM Studio</option>
          </select>
        </div>

        <div className="field">
          <label htmlFor="model-input">Model</label>
          <input
            id="model-input"
            className="ice-input"
            type="text"
            value={form.model}
            onChange={(e) => onChange("model", e.target.value)}
            placeholder="qwen2.5-coder:7b"
          />
        </div>

        <div className="field">
          <label htmlFor="base-url-input">Base URL (optional)</label>
          <input
            id="base-url-input"
            className="ice-input"
            type="text"
            value={form.baseUrl}
            onChange={(e) => onChange("baseUrl", e.target.value)}
            placeholder={
              form.provider === "lmstudio"
                ? "http://localhost:1234/v1"
                : "http://localhost:11434"
            }
          />
        </div>
      </div>

      <div className="checkbox-stack">
        <label className="check-row">
          <input
            type="checkbox"
            checked={form.dryRun}
            onChange={(e) => onChange("dryRun", e.target.checked)}
          />
          <span>Dry run (scan &amp; report only; skip worktree patching and RSpec)</span>
        </label>

        <label className="check-row">
          <input
            type="checkbox"
            checked={form.allowDirty}
            onChange={(e) => onChange("allowDirty", e.target.checked)}
          />
          <span>Allow dirty working tree (untracked files are still ignored)</span>
        </label>

        <label className="check-row trust-ack-row">
          <input
            type="checkbox"
            checked={form.trustRepoCode}
            onChange={(e) => onChange("trustRepoCode", e.target.checked)}
          />
          <span>
            <strong>I understand tests execute this repo&apos;s code</strong> (only run on trusted
            repositories)
          </span>
        </label>
      </div>

      <div className="form-submit-row">
        <motion.button
          type="submit"
          className="btn-night-cta"
          disabled={!canSubmit}
          whileHover={canSubmit ? { y: -2 } : undefined}
          whileTap={canSubmit ? { scale: 0.97 } : undefined}
        >
          {submitting ? "Starting Run..." : "Run Migration"}
        </motion.button>
        <span className="muted-teal">
          Passing tests do not prove correctness.
        </span>
      </div>
    </form>
  );
}
