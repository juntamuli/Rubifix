import React, { useEffect, useRef, useState } from "react";
import { AnimatePresence, motion } from "motion/react";

export default function HealthCorner({
  health,
  loading,
  onRefresh,
  provider,
  model,
  baseUrl,
  onFieldChange
}) {
  const [open, setOpen] = useState(false);
  const wrapRef = useRef(null);

  useEffect(() => {
    if (!open) return undefined;

    const handlePointerDown = (event) => {
      if (wrapRef.current && !wrapRef.current.contains(event.target)) {
        setOpen(false);
      }
    };
    const handleKeyDown = (event) => {
      if (event.key === "Escape") {
        setOpen(false);
      }
    };

    document.addEventListener("pointerdown", handlePointerDown);
    document.addEventListener("keydown", handleKeyDown);
    return () => {
      document.removeEventListener("pointerdown", handlePointerDown);
      document.removeEventListener("keydown", handleKeyDown);
    };
  }, [open]);

  const ok = health?.provider_reachable && health?.model_installed;
  const warn = health?.provider_reachable && !health?.model_installed;
  const tone = !health ? "red" : ok ? "green" : warn ? "amber" : "red";

  const statusLabel = loading && !health
    ? "checking..."
    : !health
      ? "offline"
      : ok
        ? "ready"
        : warn
          ? "model missing"
          : "unreachable";

  return (
    <div ref={wrapRef} className="corner-settings-wrap">
      <motion.button
        type="button"
        className="corner-pill-btn"
        onClick={() => setOpen((prev) => !prev)}
        aria-expanded={open}
        aria-label="Model and provider settings"
        data-testid="health-indicator"
        whileHover={{ y: -1 }}
        whileTap={{ scale: 0.97 }}
      >
        <span className={`dot dot-${tone}`} />
        <span className="corner-pill-text">{statusLabel}</span>
        <span className="corner-gear" aria-hidden="true">
          &#9881;
        </span>
      </motion.button>

      <AnimatePresence>
        {open && (
          <motion.div
            className="corner-popover"
            initial={{ opacity: 0, y: -8, scale: 0.97 }}
            animate={{ opacity: 1, y: 0, scale: 1 }}
            exit={{ opacity: 0, y: -8, scale: 0.97 }}
            transition={{ duration: 0.18, ease: [0.16, 1, 0.3, 1] }}
          >
            <div className="corner-popover-head">
              <strong>LLM Settings</strong>
              <button
                type="button"
                className="btn-link"
                onClick={onRefresh}
                disabled={loading}
              >
                {loading ? "Checking..." : "Recheck"}
              </button>
            </div>

            <p className="corner-status-line">
              {health
                ? health.provider_reachable
                  ? health.model_installed
                    ? `${health.provider} (${health.model}) connected`
                    : `${health.provider} reachable, "${health.model}" not found`
                  : `${health.provider} unreachable at ${health.base_url}`
                : "Server unreachable"}
            </p>

            <div className="field-compact">
              <label htmlFor="provider-select">Provider</label>
              <select
                id="provider-select"
                className="ice-input ice-input-sm"
                value={provider}
                onChange={(e) => onFieldChange("provider", e.target.value)}
              >
                <option value="ollama">Ollama (default)</option>
                <option value="lmstudio">LM Studio</option>
              </select>
            </div>

            <div className="field-compact">
              <label htmlFor="model-input">Model</label>
              <input
                id="model-input"
                className="ice-input ice-input-sm"
                type="text"
                value={model}
                onChange={(e) => onFieldChange("model", e.target.value)}
                placeholder="qwen2.5-coder:7b"
              />
            </div>

            <div className="field-compact">
              <label htmlFor="base-url-input">Base URL (optional)</label>
              <input
                id="base-url-input"
                className="ice-input ice-input-sm"
                type="text"
                value={baseUrl}
                onChange={(e) => onFieldChange("baseUrl", e.target.value)}
                placeholder={
                  provider === "lmstudio"
                    ? "http://localhost:1234/v1"
                    : "http://localhost:11434"
                }
              />
            </div>
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}
