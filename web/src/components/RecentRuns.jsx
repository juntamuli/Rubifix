import React from "react";
import { getStatusTone } from "../utils/status.js";

export default function RecentRuns({ runs, activeRunId, onSelectRun }) {
  return (
    <aside className="card recent-card">
      <div className="card-header">
        <h2>Recent Runs</h2>
        <span className="muted">This session</span>
      </div>

      {runs.length === 0 ? (
        <p className="muted">No runs started yet in this session.</p>
      ) : (
        <ul className="recent-list">
          {runs.map((run) => {
            const tone = getStatusTone(run.status);
            const selected = run.id === activeRunId;
            return (
              <li key={run.id}>
                <button
                  type="button"
                  className={`recent-item ${selected ? "recent-selected" : ""}`}
                  onClick={() => onSelectRun(run.id)}
                >
                  <div className="recent-top">
                    <span className="recent-repo" title={run.repo}>
                      {run.repo}
                    </span>
                    <span className={`status-badge tone-${tone}`}>{run.status}</span>
                  </div>
                  <div className="recent-meta">
                    <span>#{run.id}</span>
                    <span>{new Date(run.started_at).toLocaleTimeString()}</span>
                  </div>
                </button>
              </li>
            );
          })}
        </ul>
      )}
    </aside>
  );
}
