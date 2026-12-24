import React, { useEffect, useState } from 'react';
import { createPortal } from 'react-dom';
import { excludeFromStrictMode } from '../strictModeSupport';

type HydrationSchedulingEvent = {
  event: 'hydrated' | 'unmounted';
  mode: string;
  testId: string;
};

declare global {
  interface Window {
    __HYDRATION_SCHEDULING_EVENTS__?: HydrationSchedulingEvent[];
  }
}

type HydrationSchedulingProbeProps = {
  fieldId?: string;
  label: string;
  mode: string;
  testId: string;
  withDialog?: boolean;
};

const hydrationSchedulingEventsKey = '__HYDRATION_SCHEDULING_EVENTS__';

const recordHydrationSchedulingEvent = (event: HydrationSchedulingEvent) => {
  window[hydrationSchedulingEventsKey] ||= [];
  window[hydrationSchedulingEventsKey].push(event);
};

function HydrationSchedulingProbe({
  fieldId,
  label,
  mode,
  testId,
  withDialog,
}: HydrationSchedulingProbeProps) {
  const [dialogOpen, setDialogOpen] = useState(Boolean(withDialog));
  const [hydrated, setHydrated] = useState(false);

  useEffect(() => {
    setHydrated(true);
    recordHydrationSchedulingEvent({ event: 'hydrated', mode, testId });

    return () => {
      recordHydrationSchedulingEvent({ event: 'unmounted', mode, testId });
    };
  }, [mode, testId]);

  return (
    <section data-testid={testId} data-hydrated={hydrated ? 'true' : 'false'}>
      <h2>{label}</h2>
      {/* An id inside the component lets a spec check that a Turbo morph copes with it. */}
      {fieldId ? <input id={fieldId} aria-label={fieldId} /> : null}
      {/* An open dialog in document.body, outside the component's container, as dialog libraries do. */}
      {hydrated && dialogOpen
        ? createPortal(
            <div data-testid={`${testId}-dialog`}>
              <button type="button" onClick={() => setDialogOpen(false)}>
                Close {label}
              </button>
            </div>,
            document.body,
          )
        : null}
      <p>{hydrated ? `${mode} hydrated` : `${mode} server rendered`}</p>
      <button type="button" disabled={!hydrated}>
        {hydrated ? 'Hydrated button' : 'Waiting for hydration'}
      </button>
    </section>
  );
}

// Specs count this probe's events, so they must match real mounts and unmounts. React 18 replays
// effects (mount, unmount, mount) under the dummy's StrictMode register wrapper, which would log a
// simulated unmount at page load. React 19 skips that replay because the wrapper component itself
// is not strict. Leaving the probe unwrapped keeps its counts the same on both. Refs #5266.
export default excludeFromStrictMode(HydrationSchedulingProbe);
