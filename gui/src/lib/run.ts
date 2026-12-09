import { useCallback, useEffect, useRef, useState } from 'react';
import type { LogLine } from '../components/LogPanel';
import { onRunDone, onRunOutput, startRun, stopRun } from './api';
import type { RunTarget } from './api';

function stamp(): string {
  return new Date().toLocaleTimeString('en-GB', { hour12: false });
}

export type RunResult = { code: number; ms: number };

/** There is one run at a time in the window, so the shell can find its Stop. */
let activeStop: (() => Promise<void>) | null = null;

/** Stops the run in progress, if any. True when it did something. */
export function stopActiveRun(): boolean {
  if (!activeStop) return false;
  void activeStop();
  return true;
}

export type UseRun = {
  lines: LogLine[];
  running: boolean;
  result: RunResult | null;
  error: string | null;
  start: (argv: string[], target?: RunTarget) => Promise<void>;
  stop: () => Promise<void>;
  clear: () => void;
};

/**
 * One run at a time, keyed by a fresh id so late events from a previous run
 * cannot land in the current log. The first consumer is the Scan screen.
 */
export function useRun(): UseRun {
  const [lines, setLines] = useState<LogLine[]>([]);
  const [running, setRunning] = useState(false);
  const [result, setResult] = useState<RunResult | null>(null);
  const [error, setError] = useState<string | null>(null);
  const current = useRef<string | null>(null);
  const runningRef = useRef(false);
  const counter = useRef(0);

  useEffect(() => {
    let disposed = false;
    let unlisten: Array<() => void> = [];

    Promise.all([
      onRunOutput((event) => {
        if (disposed || event.runId !== current.current) return;
        counter.current += 1;
        const id = counter.current;
        setLines((previous) => [...previous, { id, at: stamp(), stream: event.stream, text: event.line }]);
      }),
      onRunDone((event) => {
        if (disposed || event.runId !== current.current) return;
        runningRef.current = false;
        setRunning(false);
        setResult({ code: event.code, ms: event.ms });
      }),
    ]).then((handles) => {
      if (disposed) handles.forEach((handle) => handle());
      else unlisten = handles;
    });

    return () => {
      disposed = true;
      unlisten.forEach((handle) => handle());
    };
  }, []);

  const start = useCallback(async (argv: string[], target?: RunTarget) => {
    // One run at a time, enforced here and not only by disabled buttons: a
    // second start would orphan the first child (its events stop matching
    // current.current, and Stop then targets only the new run).
    if (runningRef.current) return;
    runningRef.current = true;
    const runId = `run-${Date.now()}-${Math.round(Math.random() * 1e6)}`;
    current.current = runId;
    setLines([]);
    setResult(null);
    setError(null);
    setRunning(true);
    try {
      await startRun(argv, runId, target);
    } catch (reason: unknown) {
      runningRef.current = false;
      setRunning(false);
      setError(String(reason));
    }
  }, []);

  const stop = useCallback(async () => {
    if (!current.current) return;
    try {
      await stopRun(current.current);
    } catch (reason: unknown) {
      setError(String(reason));
    }
  }, []);

  // The shell's Esc reaches the run through this: registered while it runs,
  // removed when it ends, so a finished run leaves nothing behind.
  useEffect(() => {
    if (!running) return;
    activeStop = stop;
    return () => {
      if (activeStop === stop) activeStop = null;
    };
  }, [running, stop]);

  const clear = useCallback(() => {
    setLines([]);
    setResult(null);
    setError(null);
  }, []);

  return { lines, running, result, error, start, stop, clear };
}
