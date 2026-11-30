import React, { useCallback, useEffect, useRef, useState } from "react";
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
import ErrorBanner from "./components/ErrorBanner.jsx";
import HealthBadge from "./components/HealthBadge.jsx";
import ProgressPanel from "./components/ProgressPanel.jsx";
import RecentRuns from "./components/RecentRuns.jsx";
import ResultView from "./components/ResultView.jsx";
import RuleConfirmation from "./components/RuleConfirmation.jsx";
import RunForm from "./components/RunForm.jsx";
import { isActiveStatus, isTerminalStatus } from "./utils/status.js";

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
    } catch (err) {
      setError(err);
    }
  };

  const activeRunError = activeRun?.error
    ? { code: activeRun.error.code, message: activeRun.error.message }
    : null;

  return (
    <div className="app-shell">
      <header className="top-bar">
        <div className="top-bar-inner">
          <div className="brand">
            <span className="brand-mark">R</span>
            <div>
              <h1>Rubifix</h1>
              <p>Local changelog-driven Ruby AST migration</p>
            </div>
          </div>
          <HealthBadge
            health={health}
            loading={healthLoading}
            onRefresh={refreshHealth}
          />
        </div>
      </header>

      <main className="main-grid">
        <div className="primary-col">
          <ErrorBanner
            error={error || activeRunError}
            onDismiss={() => setError(null)}
          />

          <RunForm
            form={form}
            onChange={handleFieldChange}
            onSubmit={handleStartRun}
            submitting={busyAction}
            disabled={isActiveStatus(activeRun?.status)}
          />

          {activeRun?.status === "AWAITING CONFIRMATION" && (
            <RuleConfirmation
              run={activeRun}
              onConfirm={handleConfirmRules}
              onCancel={handleCancelRun}
              busy={busyAction}
            />
          )}

          {activeRun && (
            <ProgressPanel
              run={activeRun}
              events={events}
              onCancel={handleCancelRun}
              cancelling={busyAction}
            />
          )}

          {activeRun && isTerminalStatus(activeRun.status) && (
            <ResultView run={activeRun} reportText={reportText} />
          )}
        </div>

        <div className="side-col">
          <RecentRuns
            runs={recentRuns}
            activeRunId={activeRun?.id}
            onSelectRun={handleSelectRecent}
          />
        </div>
      </main>

      <footer className="safety-footer">
        <strong>Passing tests do not prove correctness.</strong> Always review{" "}
        <code>migration.patch</code> and <code>MIGRATION_REPORT.md</code> before
        merging. Server stays bound to <code>127.0.0.1</code>.
      </footer>
    </div>
  );
}
