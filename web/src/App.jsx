import React, { useCallback, useEffect, useRef, useState } from "react";
import { MotionConfig } from "motion/react";
import {
  cancelRun,
  confirmRules,
  getHealth,
  getReportText,
  getRun,
  listRuns,
  startRun,
  subscribeRunEvents
} from "./api/client.js";
import CloudStatement from "./components/CloudStatement.jsx";
import HeroSection from "./components/HeroSection.jsx";
import NightFooter from "./components/NightFooter.jsx";
import PipelineTrack from "./components/PipelineTrack.jsx";
import ScrollChrome from "./components/ScrollChrome.jsx";
import WorkbenchSection from "./components/WorkbenchSection.jsx";
import { isActiveStatus } from "./utils/status.js";

const INITIAL_FORM = {
  repo: "",
  changelogText: "",
  provider: "ollama",
  model: "qwen2.5-coder:7b",
  baseUrl: "",
  dryRun: false,
  allowDirty: false,
  trustRepoCode: false
};

export default function App() {
  const [form, setForm] = useState(INITIAL_FORM);
  const [health, setHealth] = useState(null);
  const [healthLoading, setHealthLoading] = useState(false);

  const [recentRuns, setRecentRuns] = useState([]);
  const [activeRun, setActiveRun] = useState(null);
  const [events, setEvents] = useState([]);
  const [reportText, setReportText] = useState("");
  const [error, setError] = useState(null);
  const [busyAction, setBusyAction] = useState(false);

  const sseCleanupRef = useRef(null);

  const refreshHealth = useCallback(async () => {
    setHealthLoading(true);
    try {
      const data = await getHealth({
        provider: form.provider,
        model: form.model || "qwen2.5-coder:7b",
        baseUrl: form.baseUrl
      });
      setHealth(data);
    } catch {
      setHealth(null);
    } finally {
      setHealthLoading(false);
    }
  }, [form.provider, form.model, form.baseUrl]);

  const refreshRuns = useCallback(async () => {
    try {
      const data = await listRuns();
      setRecentRuns(data.runs || []);
    } catch {
      // Non-fatal
    }
  }, []);

  useEffect(() => {
    const timer = setTimeout(() => {
      refreshHealth();
    }, 200);
    return () => clearTimeout(timer);
  }, [refreshHealth]);

  useEffect(() => {
    refreshRuns();
    return () => {
      sseCleanupRef.current?.();
    };
  }, [refreshRuns]);

  const loadRunDetail = useCallback(async (runId) => {
    const detail = await getRun(runId);
    setActiveRun(detail);

    if (detail.result_paths?.report_available) {
      try {
        const md = await getReportText(runId);
        setReportText(md);
      } catch {
        setReportText("");
      }
    } else {
      setReportText("");
    }

    return detail;
  }, []);

  const attachEventStream = useCallback(
    (runId) => {
      sseCleanupRef.current?.();
      setEvents([]);

      sseCleanupRef.current = subscribeRunEvents(runId, {
        onEvent: (ev) => {
          setEvents((prev) =>
            prev.some((existing) => existing.id === ev.id) ? prev : [...prev, ev]
          );

          if (
            ev.type === "confirmation_required" ||
            ev.type === "rules_confirmed" ||
            ev.type === "scan_finished" ||
            ev.type === "attempt_finished" ||
            ev.type === "report_written" ||
            ev.type === "warning"
          ) {
            loadRunDetail(runId).catch(() => {});
          } else {
            setActiveRun((prev) =>
              prev && prev.id === runId
                ? { ...prev, status: ev.status, phase: ev.phase }
                : prev
            );
          }
        },
        onTerminal: async () => {
          await loadRunDetail(runId).catch(() => {});
          await refreshRuns();
        },
        onError: async () => {
          await loadRunDetail(runId).catch(() => {});
          await refreshRuns();
        }
      });
    },
    [loadRunDetail, refreshRuns]
  );

  const handleFieldChange = (field, value) => {
    setForm((prev) => ({ ...prev, [field]: value }));
  };

  const scrollToId = (id) => {
    setTimeout(() => {
      document.getElementById(id)?.scrollIntoView({ behavior: "smooth", block: "start" });
    }, 60);
  };

  const handleStartRun = async (event) => {
    event.preventDefault();
    setError(null);
    setBusyAction(true);
    setReportText("");

    try {
      const created = await startRun({
        repo: form.repo.trim(),
        changelog_text: form.changelogText,
        provider: form.provider,
        model: form.model.trim(),
        base_url: form.baseUrl.trim() || null,
        dry_run: form.dryRun,
        allow_dirty: form.allowDirty,
        trust_repo_code: form.trustRepoCode
      });

      await loadRunDetail(created.id);
      attachEventStream(created.id);
      await refreshRuns();
      scrollToId("workbench");
    } catch (err) {
      setError(err);
    } finally {
      setBusyAction(false);
    }
  };

  const handleConfirmRules = async (approvedRuleIds) => {
    if (!activeRun) return;
    setError(null);
    setBusyAction(true);

    try {
      await confirmRules(activeRun.id, approvedRuleIds);
      await loadRunDetail(activeRun.id);
      await refreshRuns();
    } catch (err) {
      setError(err);
    } finally {
      setBusyAction(false);
    }
  };

  const handleCancelRun = async () => {
    if (!activeRun) return;
    setError(null);
    setBusyAction(true);

    try {
      await cancelRun(activeRun.id);
      await loadRunDetail(activeRun.id);
      await refreshRuns();
    } catch (err) {
      setError(err);
    } finally {
      setBusyAction(false);
    }
  };

  const handleSelectRecent = async (runId) => {
    setError(null);
    try {
      const detail = await loadRunDetail(runId);
      if (isActiveStatus(detail.status)) {
        attachEventStream(runId);
      } else {
        sseCleanupRef.current?.();
      }
      scrollToId("workbench");
    } catch (err) {
      setError(err);
    }
  };

  const activeRunError = activeRun?.error
    ? { code: activeRun.error.code, message: activeRun.error.message }
    : null;

  return (
    <MotionConfig reducedMotion="user">
      <div className="sky-app-shell">
        <ScrollChrome />

        <HeroSection
          health={health}
          healthLoading={healthLoading}
          onRefreshHealth={refreshHealth}
          form={form}
          onFormChange={handleFieldChange}
          onSubmit={handleStartRun}
          submitting={busyAction}
          runDisabled={isActiveStatus(activeRun?.status)}
          error={error || activeRunError}
          onDismissError={() => setError(null)}
          recentRuns={recentRuns}
          onSelectRun={handleSelectRecent}
        />

        <PipelineTrack activePhase={activeRun?.phase} />

        <WorkbenchSection
          activeRun={activeRun}
          recentRuns={recentRuns}
          events={events}
          reportText={reportText}
          onSelectRun={handleSelectRecent}
          onConfirmRules={handleConfirmRules}
          onCancelRun={handleCancelRun}
          busyAction={busyAction}
          onJumpForm={() => scrollToId("hero")}
        />

        <CloudStatement
          kicker={activeRun ? activeRun.status : "Local worktree ready"}
          nextAction={
            activeRun?.status === "AWAITING CONFIRMATION"
              ? "Confirm the extracted rules"
              : activeRun
                ? "Inspect the live migration"
                : "Paste a repo and a changelog"
          }
          actionLabel={
            activeRun?.status === "AWAITING CONFIRMATION"
              ? "Confirm Extracted Rules"
              : "Start a Migration"
          }
          onAction={() => scrollToId(activeRun ? "workbench" : "hero")}
        />

        <NightFooter onJumpForm={() => scrollToId("hero")} />
      </div>
    </MotionConfig>
  );
}
