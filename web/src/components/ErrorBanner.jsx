import React from "react";
import { describeApiError } from "../utils/status.js";

export default function ErrorBanner({ error, onDismiss }) {
  if (!error) return null;

  const info = describeApiError(error);

  return (
    <div
      className={`error-banner error-${info.code}`}
      role="alert"
      data-error-code={info.code}
    >
      <div className="error-banner-head">
        <div>
          <span className="error-code-tag">{info.code}</span>
          <strong>{info.title}</strong>
        </div>
        {onDismiss && (
          <button
            type="button"
            className="btn-link"
            onClick={onDismiss}
            aria-label="Dismiss error"
          >
            Dismiss
          </button>
        )}
      </div>
      <p className="error-banner-message">{info.message}</p>
      <p className="error-banner-hint">{info.hint}</p>
    </div>
  );
}
