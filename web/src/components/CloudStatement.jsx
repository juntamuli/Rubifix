import React from "react";

function ScallopRow({ hang = false }) {
  return (
    <div className={`scallop-row ${hang ? "scallop-hang" : "scallop-rise"}`} aria-hidden="true">
      {Array.from({ length: 14 }, (_, index) => (
        <span key={index} className="scallop-puff" />
      ))}
    </div>
  );
}

export default function CloudStatement({
  kicker = "Local worktree ready",
  nextAction = "Paste a repo and a changelog",
  actionLabel = "Start a Migration",
  onAction
}) {
  return (
    <section id="guarantees" className="cloud-statement-section bg-sky-dots">
      <div className="parity-float">
        <div className="parity-card">
          <p className="parity-kicker">{kicker}</p>
          <p className="parity-next">
            <span className="parity-warn" aria-hidden="true">
              ▲
            </span>
            Next action: {nextAction}
          </p>
          <button type="button" className="btn-night-cta parity-btn" onClick={onAction}>
            {actionLabel}
          </button>
        </div>
      </div>

      <ScallopRow />

      <div className="cloud-statement-inner">
        <h2 className="font-display statement-line">
          Never rewrite
          <br />
          a breaking SDK by hand.
        </h2>
        <p className="statement-copy">
          Patches stay on a temporary branch. Read <code>migration.patch</code> and{" "}
          <code>MIGRATION_REPORT.md</code> before anything lands on main. Passing tests do not prove
          correctness.
        </p>
      </div>

      <ScallopRow hang />
    </section>
  );
}
