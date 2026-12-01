import React, { useRef } from "react";
import { motion, useScroll, useSpring, useTransform } from "motion/react";

export default function CloudStatement({
  kicker = "Local worktree ready",
  nextAction = "Paste a repo and a changelog",
  actionLabel = "Start a Migration",
  onAction
}) {
  const bandRef = useRef(null);
  const { scrollYProgress } = useScroll({
    target: bandRef,
    offset: ["start end", "end start"]
  });

  const smoothProgress = useSpring(scrollYProgress, {
    stiffness: 90,
    damping: 25,
    mass: 0.35
  });

  const parityY = useTransform(smoothProgress, [0, 1], [14, -10]);
  const ridgeTopX = useTransform(smoothProgress, [0, 1], [-36, 36]);
  const ridgeBottomX = useTransform(smoothProgress, [0, 1], [36, -36]);
  const lineOneX = useTransform(smoothProgress, [0, 1], [-50, 50]);
  const lineTwoX = useTransform(smoothProgress, [0, 1], [50, -50]);

  return (
    <section id="guarantees" ref={bandRef} className="cloud-statement-section bg-sky-dots">
      <motion.div
        className="parity-float"
        style={{ y: parityY }}
        initial={{ opacity: 0, y: 24 }}
        whileInView={{ opacity: 1, y: 0 }}
        viewport={{ once: true, amount: 0.25 }}
        transition={{ duration: 0.5, ease: [0.16, 1, 0.3, 1] }}
      >
        <div className="parity-card">
          <p className="parity-kicker">{kicker}</p>
          <p className="parity-next">
            <span className="parity-warn" aria-hidden="true">
              ▲
            </span>
            Next action: {nextAction}
          </p>
          <motion.button
            type="button"
            className="btn-night-cta parity-btn"
            onClick={onAction}
            whileHover={{ y: -2 }}
            whileTap={{ scale: 0.97 }}
          >
            {actionLabel}
          </motion.button>
        </div>
      </motion.div>

      <div className="cloud-ridge-bleed" aria-hidden="true">
        <motion.svg
          className="cloud-ridge cloud-ridge-top"
          viewBox="0 0 1440 96"
          preserveAspectRatio="none"
          style={{ x: ridgeTopX }}
        >
          <path
            fill="#FFFFFF"
            d="M0,96 L0,54 C20,14 100,14 120,54 C140,12 220,12 240,54 C260,16 340,16 360,54 C380,10 460,10 480,54 C500,16 580,16 600,54 C620,12 700,12 720,54 C740,16 820,16 840,54 C860,10 940,10 960,54 C980,16 1060,16 1080,54 C1100,12 1180,12 1200,54 C1220,16 1300,16 1320,54 C1340,14 1420,14 1440,54 L1440,96 Z"
          />
        </motion.svg>
      </div>

      <div className="cloud-statement-inner">
        <span className="statement-eyebrow">safety contract</span>
        <h2 className="font-display statement-line">
          <motion.span className="statement-span" style={{ x: lineOneX }}>
            Never rewrite
          </motion.span>
          <motion.span
            className="statement-span statement-line-accent"
            style={{ x: lineTwoX }}
          >
            a breaking SDK by hand.
          </motion.span>
        </h2>
        <motion.p
          className="statement-copy"
          initial={{ opacity: 0, y: 18 }}
          whileInView={{ opacity: 1, y: 0 }}
          viewport={{ once: true, amount: 0.3 }}
          transition={{ duration: 0.5, ease: [0.16, 1, 0.3, 1] }}
        >
          Patches stay on a temporary branch. Read <code>migration.patch</code> and{" "}
          <code>MIGRATION_REPORT.md</code> before anything lands on main. Passing tests do not prove
          correctness.
        </motion.p>
      </div>

      <div className="cloud-ridge-bleed" aria-hidden="true">
        <motion.svg
          className="cloud-ridge cloud-ridge-bottom"
          viewBox="0 0 1440 96"
          preserveAspectRatio="none"
          style={{ x: ridgeBottomX }}
        >
          <path
            fill="#FFFFFF"
            d="M0,0 L1440,0 L1440,42 C1420,82 1340,82 1320,42 C1300,84 1220,84 1200,42 C1180,80 1100,80 1080,42 C1060,86 980,86 960,42 C940,80 860,80 840,42 C820,84 740,84 720,42 C700,80 620,80 600,42 C580,86 500,86 480,42 C460,80 380,80 360,42 C340,84 260,84 240,42 C220,80 140,80 120,42 C100,82 20,82 0,42 Z"
          />
        </motion.svg>
      </div>
    </section>
  );
}
