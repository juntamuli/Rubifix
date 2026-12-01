import React, { useRef } from "react";
import { motion, useScroll, useSpring, useTransform } from "motion/react";

export default function NightFooter({ onJumpForm }) {
  const footerRef = useRef(null);
  const { scrollYProgress } = useScroll({
    target: footerRef,
    offset: ["start end", "end end"]
  });

  const smoothProgress = useSpring(scrollYProgress, {
    stiffness: 90,
    damping: 25,
    mass: 0.35
  });

  const waveFrontX = useTransform(smoothProgress, [0, 1], [-36, 36]);
  const moonY = useTransform(smoothProgress, [0, 1], [28, -8]);
  const moonX = useTransform(smoothProgress, [0, 1], [18, -14]);
  const starsOpacity = useTransform(smoothProgress, [0, 0.55, 1], [0.25, 0.78, 1]);

  const scrollToTop = () => {
    window.scrollTo({ top: 0, behavior: "smooth" });
  };

  return (
    <footer id="horizon" ref={footerRef} className="night-footer bg-night-dots">
      <div className="night-horizon-wrap" aria-hidden="true">
        <motion.svg
          className="night-cloud-horizon night-cloud-horizon-front"
          viewBox="0 0 1440 108"
          preserveAspectRatio="none"
          style={{ x: waveFrontX }}
        >
          <path
            fill="#2EC8E8"
            d="M0,0 L1440,0 L1440,42 C1415,88 1325,88 1300,42 C1275,92 1185,92 1160,42 C1135,86 1045,86 1020,42 C995,94 905,94 880,42 C855,88 765,88 740,42 C715,92 625,92 600,42 C575,86 485,86 460,42 C435,94 345,94 320,42 C295,88 205,88 180,42 C155,90 65,90 40,42 C25,68 10,68 0,48 Z"
          />
        </motion.svg>

        <motion.svg
          className="night-moon-svg"
          viewBox="0 0 240 160"
          style={{ y: moonY, x: moonX, opacity: starsOpacity }}
        >
          <circle cx="34" cy="40" r="2.2" fill="#CCF7FF" />
          <circle cx="198" cy="30" r="2.6" fill="#64ECFE" />
          <circle cx="172" cy="64" r="1.6" fill="#FFFFFF" />
          <circle cx="68" cy="88" r="1.9" fill="#99EEFF" />
          <circle cx="214" cy="96" r="1.5" fill="#FFFFFF" />
          <path
            d="M126 24c-18 5-30 22-30 41 0 24 19 43 43 43 13 0 25-6 33-16-4 1-8 2-13 2-23 0-42-19-42-42 0-11 4-21 9-28Z"
            fill="#64ECFE"
          />
        </motion.svg>
      </div>

      <motion.div
        className="night-footer-inner"
        initial={{ opacity: 0, y: 26 }}
        whileInView={{ opacity: 1, y: 0 }}
        viewport={{ once: true, amount: 0.2 }}
        transition={{ duration: 0.55, ease: [0.16, 1, 0.3, 1] }}
      >
        <span className="night-kicker">127.0.0.1 local engine · zero cloud upload</span>
        <h2 className="font-display night-cta-heading">
          keep main <span className="night-cta-accent">clean.</span>
        </h2>
        <p className="night-safety-copy">
          <strong>Passing tests do not prove correctness.</strong> Only run Rubifix on trusted
          repositories—baseline and post-patch <code>bundle exec rspec</code> execute the target
          repository&apos;s code. Server stays bound strictly to <code>127.0.0.1</code>.
        </p>

        <div className="night-footer-actions">
          <motion.button
            type="button"
            className="btn-night-primary"
            onClick={onJumpForm}
            whileHover={{ y: -2 }}
            whileTap={{ scale: 0.97 }}
          >
            Start another migration
          </motion.button>
          <motion.button
            type="button"
            className="btn-back-top"
            onClick={scrollToTop}
            whileHover={{ y: -2 }}
            whileTap={{ scale: 0.97 }}
          >
            &uarr; Back to top
          </motion.button>
        </div>

        <div className="night-meta-row">
          <span>Rubifix Local Web App</span>
          <span>AST send / csend + Worktree Isolation</span>
          <span>Ollama &amp; LM Studio Ready</span>
        </div>
      </motion.div>
    </footer>
  );
}
