import React from "react";

export default function HealthBadge({ health, loading, onRefresh }) {
  if (loading && !health) {
    return (
      <div className="health-pill health-neutral">
        <span className="dot dot-neutral" />
        <span>Checking local LLM health...</span>
      </div>
    );
  }

  if (!health) {
    return (
      <div className="health-pill health-red">
        <span className="dot dot-red" />
        <span>Server unreachable</span>
        <button type="button" className="btn-link" onClick={onRefresh}>
          Retry
        </button>
      </div>
    );
  }

  const ok = health.provider_reachable && health.model_installed;
  const warn = health.provider_reachable && !health.model_installed;
  const tone = ok ? "green" : warn ? "amber" : "red";

  let summary = `${health.provider} (${health.model}) ready`;
  if (!health.provider_reachable) {
    summary = `${health.provider} unreachable at ${health.base_url}`;
  } else if (!health.model_installed) {
    summary = `${health.provider} reachable, but model "${health.model}" not installed`;
  }

  return (
    <div className={`health-pill health-${tone}`} data-testid="health-indicator">
      <span className={`dot dot-${tone}`} />
      <span>{summary}</span>
      <button
        type="button"
        className="btn-link"
        onClick={onRefresh}
        disabled={loading}
      >
        {loading ? "Checking..." : "Refresh"}
      </button>
    </div>
  );
}
