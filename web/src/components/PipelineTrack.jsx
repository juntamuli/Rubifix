import React, { useEffect, useState } from "react";

const STAGES = [
  {
    num: "01",
    key: "scan",
    category: "static analysis",
    title: "Schema & AST Scan",
    summary:
      "Indexes deprecated methods, changelog rules, and typed call sites across Ruby before a line is rewritten.",
    snippet: "scan --target ./lib --changelog CHANGELOG.md",
    metric: "Parser AST"
  },
  {
    num: "02",
    key: "diff",
    category: "contract mapping",
    title: "Breaking Diff Graph",
    summary:
      "Pinpoints renamed methods, removed calls, and low-confidence receivers before writing a patch.",
    snippet: "diff: HTTP.fetch → HTTP.request (breaking)",
    metric: "Rule gate"
  },
  {
    num: "03",
    key: "rewrite",
    category: "ast rewrite",
    title: "Autonomous Codemod",
    summary:
      "Writes a minimal patch in a temporary git worktree, then reruns RSpec without touching main.",
    snippet: "+ HTTP.request(url)",
    metric: "3 attempt cap"
  }
];

function stageIndexForPhase(phase) {
  switch (phase) {
    case "starting":
    case "parse":
    case "scan":
    case "baseline":
      return 0;
    case "confirm_rules":
      return 1;
    case "apply":
    case "test":
    case "report":
    case "done":
      return 2;
    default:
      return 0;
  }
}

function PuffyCloud() {
  return (
    <svg className="pipeline-cloud" viewBox="0 0 200 110" aria-hidden="true">
      <path
        d="M46 88c-16-2-28-16-28-32 0-16 12-28 28-30 4-16 18-28 36-28 14 0 26 8 32 20 4-2 8-3 14-3 16 0 28 12 30 28 14 2 26 14 26 30 0 16-14 28-32 28H58c-4 0-8-1-12-3Z"
        fill="#ffffff"
      />
      <path
        d="M46 88c-16-2-28-16-28-32 0-16 12-28 28-30 4-16 18-28 36-28 14 0 26 8 32 20 4-2 8-3 14-3 16 0 28 12 30 28 14 2 26 14 26 30 0 16-14 28-32 28H58c-4 0-8-1-12-3Z"
        fill="url(#pipeCloud)"
      />
      <defs>
        <linearGradient id="pipeCloud" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stopColor="#ffffff" />
          <stop offset="70%" stopColor="#ffffff" />
          <stop offset="100%" stopColor="#c8f4ff" />
        </linearGradient>
      </defs>
    </svg>
  );
}

export default function PipelineTrack({ activePhase }) {
  const [selectedIdx, setSelectedIdx] = useState(0);

  useEffect(() => {
    if (activePhase) {
      setSelectedIdx(stageIndexForPhase(activePhase));
    }
  }, [activePhase]);

  const rulerScale = (selectedIdx + 1) / STAGES.length;

  return (
    <section id="pipeline" className="pipeline-section bg-sky-dots">
      <PuffyCloud />
      <div className="section-inner pipeline-inner">
        <div className="pipeline-header">
          <h2 className="font-display pipeline-display">
            agent
            <br />
            pipeline
          </h2>

          <div className="ruler-box">
            <div className="ruler-labels">
              <span>01 / AST</span>
              <span>05 / REPORT</span>
            </div>
            <div className="ruler-track">
              <div className="ruler-fill" style={{ transform: `scaleX(${rulerScale})` }} />
            </div>
          </div>
        </div>

        <div className="pipeline-cards-track">
          {STAGES.map((stage, idx) => {
            const isSelected = idx === selectedIdx;
            return (
              <button
                key={stage.num}
                type="button"
                className={`stage-card ${isSelected ? "stage-card-active" : ""}`}
                onClick={() => setSelectedIdx(idx)}
                aria-pressed={isSelected}
              >
                <div className="stage-card-top">
                  <span className="stage-num">STAGE {stage.num}</span>
                  <span className="stage-phase-pill">{stage.category}</span>
                </div>
                <h3 className="stage-title">{stage.title}</h3>
                <p className="stage-summary">{stage.summary}</p>
                <div className="stage-snippet">
                  <code>{stage.snippet}</code>
                </div>
                <div className="stage-foot">
                  <span>{stage.metric}</span>
                  <span className="stage-foot-action">{isSelected ? "Active Stage" : "Inspect"}</span>
                </div>
              </button>
            );
          })}
        </div>
      </div>
    </section>
  );
}
