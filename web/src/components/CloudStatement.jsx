import React, { useRef } from "react";
import { motion, useScroll, useTransform } from "motion/react";

export default function CloudStatement() {
  const bandRef = useRef(null);
  const { scrollYProgress } = useScroll({
    target: bandRef,
    offset: ["start end", "end start"]
  });

  const lineOneX = useTransform(scrollYProgress, [0, 1], [-48, 48]);
  const lineTwoX = useTransform(scrollYProgress, [0, 1], [48, -48]);

  return (
    <section id="guarantees" ref={bandRef} className="cloud-statement-section">
      <svg
        className="cloud-ridge cloud-ridge-top"
        viewBox="0 0 1440 90"
        preserveAspectRatio="none"
        aria-hidden="true"
      >
        <path
          fill="#FFFFFF"
          d="M0,90 L0,52 C90,14 210,14 300,46 C380,10 510,8 600,44 C700,8 840,10 940,46 C1030,14 1180,12 1280,44 C1340,22 1400,26 1440,48 L1440,90 Z"
        />
      </svg>

      <div className="cloud-statement-inner">
        <span className="statement-eyebrow">safety contract</span>
        <motion.h2 className="font-display statement-line" style={{ x: lineOneX }}>
          passing tests
        </motion.h2>
        <motion.h2
          className="font-display statement-line statement-line-accent"
          style={{ x: lineTwoX }}
        >
          do not prove correctness.
        </motion.h2>
        <p className="statement-copy">
          Every patch stays isolated in a temporary git worktree on a new branch. Review{" "}
          <code>migration.patch</code>, inspect low-confidence AST call sites, and verify{" "}
          <code>MIGRATION_REPORT.md</code> before merging into <code>main</code>.
        </p>
      </div>

      <svg
        className="cloud-ridge cloud-ridge-bottom"
        viewBox="0 0 1440 90"
        preserveAspectRatio="none"
        aria-hidden="true"
      >
        <path
          fill="#FFFFFF"
          d="M0,0 L1440,0 L1440,38 C1350,76 1220,76 1130,44 C1040,78 900,80 800,44 C710,78 570,76 470,42 C380,76 230,78 130,44 C70,66 30,62 0,40 Z"
        />
      </svg>
    </section>
  );
}
