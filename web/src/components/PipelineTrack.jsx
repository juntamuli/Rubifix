import React, { useEffect, useRef, useState } from "react";
import { motion, useScroll, useTransform } from "motion/react";

const STAGES = [
  {
    num: "01",
    key: "parse",
    title: "extract rules",
    summary: "Parses untrusted changelog text via local Ollama or LM Studio with strict JSON validation.",
    detail: "Separates supported :rename / :removed rules from unsupported manual changes and emits parser warnings."
  },
  {
    num: "02",
    key: "confirm_rules",
    title: "confirm scope",
    summary: "Pauses the pipeline at AWAITING CONFIRMATION until you approve or filter extracted rules.",
    detail: "Auto-cancels after 10 minutes of inactivity or whenever you click Cancel Run."
  },
  {
    num: "03",
    key: "scan",
    title: "ast scan & baseline",
    summary: "Scans tracked .rb files via Parser AST and runs baseline RSpec on pristine HEAD.",
    detail: "Scores receivers as high, medium, or low confidence; low-confidence calls stay manual."
  },
  {
    num: "04",
    key: "apply",
    title: "worktree patch & retry",
    summary: "Applies validated edits in a temporary git worktree on a rubifix/* branch.",
    detail: "Runs post-patch RSpec with up to 3 attempts on :removed edits; never touches your working tree."
  },
  {
    num: "05",
    key: "report",
    title: "report & patch artifacts",
    summary: "Writes MIGRATION_REPORT.md and migration.patch (omitted on FAILED or BASELINE FAILED).",
    detail: "Surfaces confidence breakdown, manual review reasons, and test comparisons."
  }
];

function stageIndexForPhase(phase) {
  switch (phase) {
    case "starting":
    case "parse":
      return 0;
    case "confirm_rules":
      return 1;
    case "scan":
    case "baseline":
      return 2;
    case "apply":
    case "test":
      return 3;
    case "report":
    case "done":
      return 4;
    default:
      return 0;
  }
}

export default function PipelineTrack({ activePhase }) {
  const sectionRef = useRef(null);
  const [selectedIdx, setSelectedIdx] = useState(0);

  useEffect(() => {
    if (activePhase) {
      setSelectedIdx(stageIndexForPhase(activePhase));
    }
  }, [activePhase]);

  const { scrollYProgress } = useScroll({
    target: sectionRef,
    offset: ["start end", "end start"]
  });

  const trackX = useTransform(scrollYProgress, [0.15, 0.85], [24, -120]);
  const rulerScale = useTransform(scrollYProgress, [0.15, 0.85], [0.15, 1]);

  return (
    <section id="pipeline" ref={sectionRef} className="pipeline-section bg-sky-bright-dots">
      <div className="section-inner">
        <div className="pipeline-header">
          <div>
            <span className="eyebrow-tag">execution architecture</span>
            <h2 className="font-display section-title-lower">five-stage pipeline</h2>
          </div>

          <div className="ruler-box" aria-hidden="true">
            <div className="ruler-labels">
              <span className="tabular-nums">01</span>
              <span className="tabular-nums">05</span>
            </div>
            <div className="ruler-track">
              <motion.div className="ruler-fill" style={{ scaleX: rulerScale }} />
            </div>
          </div>
        </div>

        <motion.div className="pipeline-cards-track" style={{ x: trackX }}>
          {STAGES.map((stage, idx) => {
            const isSelected = idx === selectedIdx;
            return (
              <motion.button
                key={stage.num}
                type="button"
                className={`stage-card ${isSelected ? "stage-card-active" : ""}`}
                onClick={() => setSelectedIdx(idx)}
                whileHover={{ y: -4 }}
                whileTap={{ scale: 0.98 }}
              >
                <div className="stage-card-top">
                  <span className="stage-num tabular-nums">{stage.num}</span>
                  <span className="stage-phase-pill">{stage.key}</span>
                </div>
                <h3 className="font-display stage-title">{stage.title}</h3>
                <p className="stage-summary">{stage.summary}</p>
                <p className="stage-detail">{stage.detail}</p>
              </motion.button>
            );
          })}
        </motion.div>
      </div>
    </section>
  );
}
