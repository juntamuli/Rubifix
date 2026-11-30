import React, { useRef } from "react";
import { motion, useScroll, useTransform } from "motion/react";

export default function NightFooter({ onJumpForm }) {
  const footerRef = useRef(null);
  const { scrollYProgress } = useScroll({
    target: footerRef,
    offset: ["start end", "end end"]
  });

  const moonY = useTransform(scrollYProgress, [0, 1], [48, -10]);
  const starsOpacity = useTransform(scrollYProgress, [0, 0.7, 1], [0.2, 0.7, 1]);

  const scrollToTop = () => {
    window.scrollTo({ top: 0, behavior: "smooth" });
  };

  return (
    <footer id="horizon" ref={footerRef} className="night-footer bg-night-dots">
      <div className="night-scallop" aria-hidden="true">
        {Array.from({ length: 14 }, (_, index) => (
          <span key={index} className="night-puff" />
        ))}
      </div>
      <div className="night-horizon-wrap" aria-hidden="true">
        <motion.svg
          className="night-moon-svg"
          viewBox="0 0 240 160"
          style={{ y: moonY, opacity: starsOpacity }}
          aria-hidden="true"
        >
          <circle cx="42" cy="36" r="2" fill="#99EEFF" />
          <circle cx="194" cy="28" r="2.5" fill="#64ECFE" />
          <circle cx="164" cy="54" r="1.5" fill="#FFFFFF" />
          <circle cx="72" cy="70" r="1.8" fill="#99EEFF" />
          <path
            d="M126 24c-18 5-30 22-30 41 0 24 19 43 43 43 13 0 25-6 33-16-4 1-8 2-13 2-23 0-42-19-42-42 0-11 4-21 9-28Z"
            fill="#64ECFE"
          />
        </motion.svg>

        <svg
          className="night-cloud-horizon"
          viewBox="0 0 1440 110"
          preserveAspectRatio="none"
          aria-hidden="true"
        >
          <path
            fill="#2CBDDA"
            d="M0,0 L1440,0 L1440,42 C1320,84 1180,82 1080,44 C980,86 830,84 720,46 C610,84 460,86 350,48 C250,82 110,80 0,44 Z"
          />
        </svg>
      </div>

      <div className="night-footer-inner">
        <span className="night-kicker">127.0.0.1 local engine · zero cloud upload</span>
        <h2 className="font-display night-cta-heading">keep main clean.</h2>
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
      </div>
    </footer>
  );
}
