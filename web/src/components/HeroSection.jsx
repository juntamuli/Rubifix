import React, { useRef } from "react";
import { motion, useScroll, useSpring, useTransform } from "motion/react";
import ErrorBanner from "./ErrorBanner.jsx";
import HealthCorner from "./HealthCorner.jsx";
import RunForm from "./RunForm.jsx";

const TOP_MARQUEE_BASE = [
  "HTTP.fetch → HTTP.request",
  "AST send / csend",
  "Rename rules",
  "Removed methods",
  "RSpec baseline",
  "Worktree branch",
  "migration.patch",
  "MIGRATION_REPORT.md"
];

const BOTTOM_MARQUEE_BASE = [
  "Rule Confirmation Gate",
  "3-Attempt Retry",
  "Low-Confidence Review",
  "Dirty Tree Guard",
  "Local Ollama",
  "127.0.0.1 Only"
];

const TOP_MARQUEE_PILLS = [...TOP_MARQUEE_BASE, ...TOP_MARQUEE_BASE, ...TOP_MARQUEE_BASE];
const BOTTOM_MARQUEE_PILLS = [...BOTTOM_MARQUEE_BASE, ...BOTTOM_MARQUEE_BASE, ...BOTTOM_MARQUEE_BASE];

function PuffyCloud({ className, style }) {
  return (
    <motion.svg
      className={className}
      viewBox="0 0 180 90"
      fill="none"
      style={style}
      aria-hidden="true"
    >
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
    </motion.svg>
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

  const smoothProgress = useSpring(scrollYProgress, {
    stiffness: 95,
    damping: 26,
    mass: 0.35
  });

  const cloudY = useTransform(smoothProgress, [0, 1], [0, 64]);
  const rightCloudY = useTransform(smoothProgress, [0, 1], [0, 52]);
  const rightCloudX = useTransform(smoothProgress, [0, 1], [0, 34]);
  const leftCloudY = useTransform(smoothProgress, [0, 1], [0, -44]);
  const leftCloudX = useTransform(smoothProgress, [0, 1], [0, -28]);
  const heroContentY = useTransform(smoothProgress, [0, 1], [0, -32]);
  const topTrackX = useTransform(smoothProgress, [0, 1], [0, -240]);
  const bottomTrackX = useTransform(smoothProgress, [0, 1], [-220, 20]);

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

      {/* Floating puffy clouds with vertical + horizontal scroll parallax */}
      <PuffyCloud
        className="puffy-cloud puffy-cloud-right"
        style={{ y: rightCloudY, x: rightCloudX }}
      />
      <PuffyCloud
        className="puffy-cloud puffy-cloud-left"
        style={{ y: leftCloudY, x: leftCloudX }}
      />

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

      <motion.div className="hero-container hero-photo-container" style={{ y: heroContentY }}>
        <motion.div
          className="hero-wordmark-row"
          initial={{ opacity: 0, y: 18 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.5, ease: [0.16, 1, 0.3, 1] }}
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
          initial={{ opacity: 0, y: 16 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.55, delay: 0.08, ease: [0.16, 1, 0.3, 1] }}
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
      </motion.div>

      {/* Dual opposing scroll-driven horizontal marquee pill tracks */}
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
