import React, { useRef } from "react";
import { motion, useScroll, useTransform } from "motion/react";
import ErrorBanner from "./ErrorBanner.jsx";
import HealthBadge from "./HealthBadge.jsx";
import RunForm from "./RunForm.jsx";

const TOP_MARQUEE_PILLS = [
  "AST send / csend analysis",
  "127.0.0.1 local-only binding",
  "qwen2.5-coder:7b default",
  "Isolated git worktrees",
  "Baseline RSpec verification",
  "High / Medium / Low confidence",
  "AST send / csend analysis",
  "127.0.0.1 local-only binding",
  "qwen2.5-coder:7b default",
  "Isolated git worktrees"
];

const BOTTOM_MARQUEE_PILLS = [
  "Untrusted LLM JSON validation",
  "3-attempt failure retry loop",
  "Rule confirmation gate",
  "MIGRATION_REPORT.md",
  "migration.patch output",
  "Zero main-branch mutations",
  "Untrusted LLM JSON validation",
  "3-attempt failure retry loop",
  "Rule confirmation gate",
  "MIGRATION_REPORT.md"
];

export default function HeroSection({
  health,
  healthLoading,
  onRefreshHealth,
  form,
  onFormChange,
  onSubmit,
  submitting,
  runDisabled,
  error,
  onDismissError
}) {
  const heroRef = useRef(null);
  const { scrollYProgress } = useScroll({
    target: heroRef,
    offset: ["start start", "end start"]
  });

  const cloudY = useTransform(scrollYProgress, [0, 1], [0, 70]);
  const topTrackX = useTransform(scrollYProgress, [0, 1], [0, -140]);
  const bottomTrackX = useTransform(scrollYProgress, [0, 1], [-120, 40]);

  return (
    <header id="hero" ref={heroRef} className="hero-section bg-sky-dots">
      <motion.svg
        className="hero-cloud-bank"
        viewBox="0 0 1440 160"
        preserveAspectRatio="none"
        style={{ y: cloudY }}
        aria-hidden="true"
      >
        <defs>
          <linearGradient id="cloudGrad" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stopColor="#FFFFFF" />
            <stop offset="65%" stopColor="#ECFBFF" />
            <stop offset="100%" stopColor="#A9EFFF" stopOpacity="0.4" />
          </linearGradient>
        </defs>
        <path
          fill="url(#cloudGrad)"
          d="M0,0 L1440,0 L1440,78 C1360,118 1240,118 1140,74 C1040,126 900,126 800,72 C700,124 560,126 460,72 C360,120 220,124 120,76 C65,98 25,94 0,74 Z"
        />
      </motion.svg>

      <div className="floating-cloud cloud-left" aria-hidden="true" />
      <div className="floating-cloud cloud-right" aria-hidden="true" />

      <div className="hero-container">
        <div className="hero-top-row">
          <div className="brand-chip">
            <span className="brand-mark-pill">R</span>
            <span>local ast + llm migration engine</span>
          </div>
          <HealthBadge
            health={health}
            loading={healthLoading}
            onRefresh={onRefreshHealth}
          />
        </div>

        <motion.div
          className="hero-title-cluster"
          initial={{ opacity: 0, y: 18 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.55, ease: [0.16, 1, 0.3, 1] }}
        >
          <h1 className="font-display hero-display-title">rubifix</h1>
          <div className="speech-bubble">
            <span className="bubble-kicker">changelog-driven ruby migrations</span>
            <p>
              Paste a local repo or <code>https://</code> git URL and a changelog. Confirm
              extracted rules, watch live RSpec runs in an isolated worktree, and download verified
              patches.
            </p>
            <span className="speech-tail" aria-hidden="true" />
          </div>
        </motion.div>

        <motion.div
          className="hero-action-dock"
          initial={{ opacity: 0, y: 20 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.6, delay: 0.08, ease: [0.16, 1, 0.3, 1] }}
        >
          <ErrorBanner error={error} onDismiss={onDismissError} />
          <RunForm
            form={form}
            onChange={onFormChange}
            onSubmit={onSubmit}
            submitting={submitting}
            disabled={runDisabled}
          />
        </motion.div>
      </div>

      <div className="marquee-band" aria-hidden="true">
        <motion.div className="marquee-track" style={{ x: topTrackX }}>
          {TOP_MARQUEE_PILLS.map((label, idx) => (
            <span key={`top-${idx}`} className="marquee-pill marquee-pill-light">
              {label}
            </span>
          ))}
        </motion.div>
        <motion.div className="marquee-track" style={{ x: bottomTrackX }}>
          {BOTTOM_MARQUEE_PILLS.map((label, idx) => (
            <span key={`bot-${idx}`} className="marquee-pill marquee-pill-dark">
              {label}
            </span>
          ))}
        </motion.div>
      </div>
    </header>
  );
}
