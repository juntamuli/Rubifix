import React from "react";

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
    <form className="card form-card" onSubmit={onSubmit}>
      <div className="card-header">
        <h2>New Migration Run</h2>
        <span className="muted">Runs in an isolated temporary git worktree</span>
      </div>

      <div className="field">
        <label htmlFor="repo-input">Repository (local path or https:// git URL)</label>
        <input
          id="repo-input"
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
          <label className="upload-btn">
            Upload file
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
          rows={6}
          value={form.changelogText}
          onChange={(e) => onChange("changelogText", e.target.value)}
          placeholder="Paste breaking changes from CHANGELOG.md or upload a file..."
        />
      </div>

      <div className="form-grid">
        <div className="field">
          <label htmlFor="provider-select">Provider</label>
          <select
            id="provider-select"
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

      <div className="checkbox-group">
        <label className="checkbox-row">
          <input
            type="checkbox"
            checked={form.dryRun}
            onChange={(e) => onChange("dryRun", e.target.checked)}
          />
          <span>Dry run (scan &amp; report only; skip worktree patching and RSpec)</span>
        </label>

        <label className="checkbox-row">
          <input
            type="checkbox"
            checked={form.allowDirty}
            onChange={(e) => onChange("allowDirty", e.target.checked)}
          />
          <span>Allow dirty working tree (untracked files are still ignored)</span>
        </label>

        <label className="checkbox-row trust-box">
          <input
            type="checkbox"
            checked={form.trustRepoCode}
            onChange={(e) => onChange("trustRepoCode", e.target.checked)}
          />
          <span>
            <strong>I understand tests execute this repo&apos;s code</strong> (only run on trusted repositories)
          </span>
        </label>
      </div>

      <div className="form-actions">
        <button type="submit" className="btn-primary" disabled={!canSubmit}>
          {submitting ? "Starting Run..." : "Run Migration"}
        </button>
      </div>
    </form>
  );
}
