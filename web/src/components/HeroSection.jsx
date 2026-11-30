import React, { useRef } from "react";
import { motion, useScroll, useTransform } from "motion/react";
import ErrorBanner from "./ErrorBanner.jsx";
import HealthCorner from "./HealthCorner.jsx";
import RunForm from "./RunForm.jsx";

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

  const cloudY = useTransform(scrollYProgress, [0, 1], [0, 60]);

  return (
    <header id="hero" ref={heroRef} className="hero-section hero-minimal bg-sky-dots">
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

      <div className="hero-container hero-minimal-container">
        <div className="hero-top-row">
          <div className="brand-chip">
            <span className="brand-mark-pill">R</span>
            <span>rubifix</span>
          </div>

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

        <motion.div
          className="hero-minimal-center"
          initial={{ opacity: 0, y: 16 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.45, ease: [0.16, 1, 0.3, 1] }}
        >
          <h1 className="font-display hero-minimal-title">rubifix</h1>
          <p className="hero-minimal-subtitle">
            Changelog-driven Ruby API migrations in an isolated git worktree.
          </p>

          <div className="hero-action-dock">
            <ErrorBanner error={error} onDismiss={onDismissError} />
            <RunForm
              form={form}
              onChange={onFormChange}
              onSubmit={onSubmit}
              submitting={submitting}
              disabled={runDisabled}
            />
          </div>
        </motion.div>
      </div>
    </header>
  );
}
