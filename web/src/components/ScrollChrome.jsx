import React, { useEffect, useState } from "react";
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
    stiffness: 110,
    damping: 26,
    restDelta: 0.0005
  });

  const [activeId, setActiveId] = useState("hero");

  useEffect(() => {
    const elements = SECTIONS.map((s) => document.getElementById(s.id)).filter(Boolean);
    if (elements.length === 0) return undefined;

    const observer = new IntersectionObserver(
      (entries) => {
        const visible = entries
          .filter((entry) => entry.isIntersecting)
          .sort((a, b) => b.intersectionRatio - a.intersectionRatio);
        if (visible[0]?.target?.id) {
          setActiveId(visible[0].target.id);
        }
      },
      {
        rootMargin: "-20% 0px -45% 0px",
        threshold: [0.1, 0.35, 0.6]
      }
    );

    elements.forEach((el) => observer.observe(el));
    return () => observer.disconnect();
  }, []);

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
        {SECTIONS.map((sec) => {
          const isActive = activeId === sec.id;
          return (
            <button
              key={sec.id}
              type="button"
              className={`rail-dot-btn ${isActive ? "rail-dot-active" : ""}`}
              onClick={() => scrollToSection(sec.id)}
              aria-label={`Jump to ${sec.label}`}
              aria-current={isActive ? "location" : undefined}
            >
              <span className="rail-tooltip">{sec.label}</span>
              <span className="rail-dot" />
            </button>
          );
        })}
      </nav>
    </>
  );
}
