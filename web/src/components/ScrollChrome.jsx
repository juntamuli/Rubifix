import React from "react";
import { motion, useScroll, useSpring } from "motion/react";

const SECTIONS = [
  { id: "hero", label: "Launch" },
  { id: "pipeline", label: "Pipeline" },
  { id: "workbench", label: "Workbench" },
  { id: "guarantees", label: "Guarantees" },
  { id: "horizon", label: "Horizon" }
];

export default function ScrollChrome() {
  const { scrollYProgress } = useScroll();
  const scaleX = useSpring(scrollYProgress, {
    stiffness: 180,
    damping: 30,
    restDelta: 0.001
  });

  const scrollToSection = (id) => {
    const el = document.getElementById(id);
    if (el) {
      el.scrollIntoView({ behavior: "smooth", block: "start" });
    }
  };

  return (
    <>
      <div className="top-progress-track" aria-hidden="true">
        <motion.div className="top-progress-bar" style={{ scaleX }} />
      </div>

      <nav className="side-scroll-rail" aria-label="Page sections">
        {SECTIONS.map((sec) => (
          <button
            key={sec.id}
            type="button"
            className="rail-dot-btn"
            onClick={() => scrollToSection(sec.id)}
            aria-label={`Jump to ${sec.label}`}
          >
            <span className="rail-tooltip">{sec.label}</span>
            <span className="rail-dot" />
          </button>
        ))}
      </nav>
    </>
  );
}
