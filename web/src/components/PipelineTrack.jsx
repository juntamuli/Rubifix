import React, { useEffect, useRef, useState } from "react";
import { motion, useMotionValueEvent, useScroll, useSpring, useTransform } from "motion/react";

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
    key: "baseline",
    category: "safety check",
    title: "Baseline RSpec Gate",
    summary:
      "Verifies the target repository test suite on a clean isolated git worktree before any edits land.",
    snippet: "bundle exec rspec --format json",
    metric: "Clean tree"
  },
  {
    num: "04",
    key: "rewrite",
    category: "ast rewrite",
    title: "Autonomous Codemod",
    summary:
      "Writes a minimal patch in a temporary git worktree, then reruns RSpec up to 3 times without touching main.",
    snippet: "+ HTTP.request(url)",
    metric: "3 attempt cap"
  },
  {
    num: "05",
    key: "report",
    category: "verification",
    title: "Patch & Report Artifact",
    summary:
      "Outputs migration.patch and MIGRATION_REPORT.md with every low-confidence call site flagged for review.",
    snippet: "write MIGRATION_REPORT.md & migration.patch",
    metric: "Main untouched"
  }
];

function stageIndexForPhase(phase) {
  switch (phase) {
    case "starting":
    case "parse":
    case "scan":
      return 0;
    case "confirm_rules":
      return 1;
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

function PuffyCloud({ style }) {
  return (
    <motion.svg
      className="pipeline-cloud"
      viewBox="0 0 200 110"
      style={style}
      aria-hidden="true"
    >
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
    </motion.svg>
  );
}

export default function PipelineTrack({ activePhase }) {
  const sectionRef = useRef(null);
  const viewportRef = useRef(null);
  const trackRef = useRef(null);

  const [selectedIdx, setSelectedIdx] = useState(0);
  const [maxShift, setMaxShift] = useState(480);

  useEffect(() => {
    if (activePhase) {
      setSelectedIdx(stageIndexForPhase(activePhase));
    }
  }, [activePhase]);

  useEffect(() => {
    const measure = () => {
      if (!viewportRef.current || !trackRef.current) return;
      const overflow = Math.max(0, trackRef.current.scrollWidth - viewportRef.current.clientWidth);
      setMaxShift(overflow);
    };

    measure();
    if (typeof ResizeObserver === "undefined") {
      window.addEventListener("resize", measure);
      return () => window.removeEventListener("resize", measure);
    }

    const observer = new ResizeObserver(measure);
    if (viewportRef.current) observer.observe(viewportRef.current);
    if (trackRef.current) observer.observe(trackRef.current);
    window.addEventListener("resize", measure);
    return () => {
      observer.disconnect();
      window.removeEventListener("resize", measure);
    };
  }, []);

  const { scrollYProgress } = useScroll({
    target: sectionRef,
    offset: ["start start", "end end"]
  });

  const smoothProgress = useSpring(scrollYProgress, {
    stiffness: 65,
    damping: 22,
    mass: 0.45,
    restDelta: 0.0005
  });

  const trackX = useTransform(smoothProgress, [0.04, 0.94], [0, -maxShift]);
  const rulerScale = useTransform(smoothProgress, [0.04, 0.94], [0.2, 1]);
  const cloudY = useTransform(smoothProgress, [0, 1], [-16, 40]);
  const cloudX = useTransform(smoothProgress, [0, 1], [16, -42]);

  useMotionValueEvent(smoothProgress, "change", (latest) => {
    if (activePhase) return;
    const normalized = Math.max(0, Math.min(1, (latest - 0.04) / 0.9));
    const idx = Math.min(STAGES.length - 1, Math.floor(normalized * STAGES.length));
    setSelectedIdx((prev) => (prev === idx ? prev : idx));
  });

  const scrollToStage = (idx) => {
    const clampedIdx = Math.max(0, Math.min(STAGES.length - 1, idx));
    setSelectedIdx(clampedIdx);

    if (viewportRef.current && window.innerWidth <= 900) {
      const targetCard = trackRef.current?.children?.[clampedIdx];
      targetCard?.scrollIntoView({ behavior: "smooth", inline: "center", block: "nearest" });
      return;
    }

    if (sectionRef.current) {
      const rect = sectionRef.current.getBoundingClientRect();
      const sectionTop = window.scrollY + rect.top;
      const scrollable = Math.max(1, sectionRef.current.offsetHeight - window.innerHeight);
      const ratio = clampedIdx / (STAGES.length - 1);
      const targetY = sectionTop + scrollable * (0.04 + ratio * 0.88);
      window.scrollTo({ top: targetY, behavior: "smooth" });
    }
  };

  const handleTrackWheel = (event) => {
    if (window.innerWidth <= 900) return;
    if (Math.abs(event.deltaX) > Math.abs(event.deltaY) && Math.abs(event.deltaX) > 1) {
      event.preventDefault();
      window.scrollBy({ top: event.deltaX, behavior: "auto" });
    }
  };

  return (
    <section id="pipeline" ref={sectionRef} className="pipeline-section bg-sky-dots">
      <div className="pipeline-sticky-frame">
        <PuffyCloud style={{ y: cloudY, x: cloudX }} />
        <div className="section-inner pipeline-inner">
          <motion.div
            className="pipeline-header"
            initial={{ opacity: 0, y: 24 }}
            whileInView={{ opacity: 1, y: 0 }}
            viewport={{ once: true, amount: 0.25 }}
            transition={{ duration: 0.55, ease: [0.16, 1, 0.3, 1] }}
          >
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
                <motion.div className="ruler-fill" style={{ scaleX: rulerScale }} />
              </div>
            </div>
          </motion.div>

          <div
            ref={viewportRef}
            className="pipeline-cards-viewport"
            onWheel={handleTrackWheel}
          >
            <motion.div
              ref={trackRef}
              className="pipeline-cards-track"
              style={{ x: trackX }}
            >
              {STAGES.map((stage, idx) => {
                const isSelected = idx === selectedIdx;
                return (
                  <motion.button
                    key={stage.num}
                    type="button"
                    className={`stage-card ${isSelected ? "stage-card-active" : ""}`}
                    onClick={() => scrollToStage(idx)}
                    aria-pressed={isSelected}
                    whileHover={{ y: -4 }}
                    whileTap={{ scale: 0.985 }}
                    transition={{ duration: 0.22, ease: [0.16, 1, 0.3, 1] }}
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
                      <span className="stage-foot-action">
                        {isSelected ? "Active Stage" : "Inspect"}
                      </span>
                    </div>
                  </motion.button>
                );
              })}
            </motion.div>
          </div>
        </div>
      </div>
    </section>
  );
}
