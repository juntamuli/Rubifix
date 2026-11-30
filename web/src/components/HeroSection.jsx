import React, { useRef } from "react";
import { motion, useScroll, useTransform } from "motion/react";
import ErrorBanner from "./ErrorBanner.jsx";
import HealthCorner from "./HealthCorner.jsx";
import RunForm from "./RunForm.jsx";

const TOP_MARQUEE_PILLS = [
  "HTTP.fetch → HTTP.request",
  "AST send / csend",
  "Rename rules",
  "Removed methods",
  "RSpec baseline",
  "Worktree branch",
  "migration.patch",
  "MIGRATION_REPORT.md",
  "HTTP.fetch → HTTP.request",
  "AST send / csend",
  "Rename rules",
  "Removed methods"
];

const BOTTOM_MARQUEE_PILLS = [
  "Rule Confirmation Gate",
  "3-Attempt Retry",
  "Low-Confidence Review",
  "Dirty Tree Guard",
  "Local Ollama",
  "127.0.0.1 Only",
  "Rule Confirmation Gate",
  "3-Attempt Retry",
  "Low-Confidence Review",
  "Dirty Tree Guard",
  "Local Ollama",
  "127.0.0.1 Only"
];

function PuffyCloud({ className }) {
  return (
    <svg className={className} viewBox="0 0 180 90" fill="none" aria-hidden="true">
      <defs>
        <linearGradient id="puffyGrad" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stopColor="#FFFFFF" />
          <stop offset="70%" stopColor="#ECFBFF" />
          <stop offset="100%" stopColor="#A9EFFF" />
        </linearGradient>
      </defs>
      <path
        d="M22 76h134c14 0 24-10 24-23 0-12-9-21-20-22-4-16-18-27-35-27-14 0-27 8-33 20-5-3-11-5-18-5-16 0-29 12-31 27-11 2-21 11-21 23 0 4 0 7 0 7Z"
        fill="url(#puffyGrad)"
      />
    </svg>
  );
}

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
  onDismissError,
  recentRuns,
  onSelectRun
}) {
  const heroRef = useRef(null);
  const { scrollYProgress } = useScroll({
    target: heroRef,
    offset: ["start start", "end start"]
  });

  const cloudY = useTransform(scrollYProgress, [0, 1], [0, 50]);
  const topTrackX = useTransform(scrollYProgress, [0, 1], [0, -140]);
  const bottomTrackX = useTransform(scrollYProgress, [0, 1], [-120, 40]);

  return (
    <header id="hero" ref={heroRef} className="hero-section hero-photo-sky bg-sky-dots">
      {/* Top scalloped cloud bank */}
      <motion.svg
        className="hero-scalloped-clouds"
        viewBox="0 0 1440 120"
        preserveAspectRatio="none"
        style={{ y: cloudY }}
        aria-hidden="true"
      >
        <defs>
          <linearGradient id="topCloudGrad" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stopColor="#FFFFFF" />
            <stop offset="68%" stopColor="#EBFBFF" />
            <stop offset="100%" stopColor="#A9EFFF" stopOpacity="0.65" />
          </linearGradient>
        </defs>
        <path
          fill="url(#topCloudGrad)"
          d="M0,0 L1440,0 L1440,56 C1405,86 1355,90 1320,62 C1285,96 1220,98 1180,64 C1140,98 1070,100 1030,66 C985,102 910,102 865,64 C820,98 750,98 705,62 C660,100 585,100 540,64 C495,98 425,98 380,64 C335,100 265,100 220,66 C175,98 105,98 60,64 C35,84 15,82 0,68 Z"
        />
      </motion.svg>

      {/* Floating puffy clouds matching reference composition */}
      <PuffyCloud className="puffy-cloud puffy-cloud-right" />
      <PuffyCloud className="puffy-cloud puffy-cloud-left" />

      {/* Subtle corner health + hidden LLM settings */}
      <div className="hero-corner-dock">
        <HealthCorner
          health={health}
          loading={healthLoading}
          onRefresh={onRefreshHealth}
          provider={form.provider}
          model={form.model}
          baseUrl={form.baseUrl}
          onFieldChange={onFormChange}
        />
      </div>

      <div className="hero-container hero-photo-container">
        <motion.div
          className="hero-wordmark-row"
          initial={{ opacity: 0, y: 16 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.45, ease: [0.16, 1, 0.3, 1] }}
        >
          <h1 className="font-display hero-photo-title">rubifix</h1>

          <div className="speech-callout">
            <span className="speech-tail-left" aria-hidden="true" />
            <p>
              autonomous api migration agent that rewrites deprecated ruby call sites, schemas,
              and auth flows without touching main.
            </p>
          </div>
        </motion.div>

        <motion.div
          className="hero-pill-dock"
          initial={{ opacity: 0, y: 14 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.5, delay: 0.06, ease: [0.16, 1, 0.3, 1] }}
        >
          <ErrorBanner error={error} onDismiss={onDismissError} />
          <RunForm
            form={form}
            onChange={onFormChange}
            onSubmit={onSubmit}
            submitting={submitting}
            disabled={runDisabled}
            recentRuns={recentRuns}
            onSelectRun={onSelectRun}
          />
        </motion.div>
      </div>

      {/* Dual opposing scroll-driven marquee pill tracks */}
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
