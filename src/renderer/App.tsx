import { useEffect, useMemo, useRef, useState } from "react";
import type { CaptureStage, Point, Rect } from "../shared/contracts";

function rectFromPoints(start: Point, end: Point): Rect {
  const x = Math.min(start.x, end.x);
  const y = Math.min(start.y, end.y);
  return { x, y, width: Math.abs(end.x - start.x), height: Math.abs(end.y - start.y) };
}

export function App() {
  const [stage, setStage] = useState<CaptureStage>();
  const [dragStart, setDragStart] = useState<Point>();
  const [dragCurrent, setDragCurrent] = useState<Point>();
  const [originLabel, setOriginLabel] = useState("");
  const [message, setMessage] = useState<string>();
  const surface = useRef<HTMLDivElement>(null);

  useEffect(() => {
    window.screenSnip.onStage((next) => {
      if (next.stage === "preset") {
        setOriginLabel(next.originLabel);
        setMessage(undefined);
      }
      setStage(next);
    });
    void window.screenSnip.ready();
    return () => window.screenSnip.clearStageListeners();
  }, []);

  const choose = (slot: number) => {
    setMessage(undefined);
    void window.screenSnip.selectPreset(slot, originLabel).catch((error: unknown) => {
      setMessage(error instanceof Error ? error.message : "Unable to copy this feedback stamp.");
    });
  };

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        event.preventDefault();
        void window.screenSnip.cancel();
        return;
      }
      // Number keys inside the optional origin input must remain normal text input.
      if (event.target instanceof HTMLInputElement || event.target instanceof HTMLTextAreaElement) {
        return;
      }
      if (stage?.stage === "preset" && /^[1-9]$/.test(event.key)) {
        event.preventDefault();
        choose(Number(event.key));
      } else if (stage?.stage === "preset" && event.key === "Enter" &&
                 stage.lastPresetSlot !== undefined) {
        event.preventDefault();
        choose(stage.lastPresetSlot);
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [stage, originLabel]);

  const selection = useMemo(() => {
    if (!dragStart || !dragCurrent) return undefined;
    return rectFromPoints(dragStart, dragCurrent);
  }, [dragCurrent, dragStart]);

  if (!stage) return <div className="loading">Preparing capture…</div>;

  if (stage.stage === "preset") {
    return (
      <main className="preset-stage">
        <img className="preview" src={stage.previewDataUrl} alt="Selected crop preview" />
        <section className="preset-panel" aria-label="Quick screenshot feedback">
          <h1>Stamp feedback</h1>
          <p className="panel-intro">One number copies an image with its feedback and origin stamp.</p>
          <div className="preset-grid" role="group" aria-label="Feedback stamps">
            {stage.presets.map((preset) => (
              <button key={preset.id} type="button" onClick={() => choose(preset.slot)}>
                <span className="slot">{preset.slot}</span>
                <span className="preset-label">{preset.label}</span>
              </button>
            ))}
          </div>
          <label className="origin-label" htmlFor="feedback-origin">
            Origin label <span>(optional; provided by you, not verified)</span>
          </label>
          <input
            className="origin-input"
            id="feedback-origin"
            type="text"
            value={originLabel}
            maxLength={48}
            autoComplete="off"
            spellCheck={false}
            placeholder="Screen, app or repository label"
            onChange={(event) => setOriginLabel(event.currentTarget.value)}
          />
          {message && <p className="feedback-error" role="alert">{message}</p>}
          <p className="preset-tip">1–9 copy stamped PNG · Enter repeats last stamp · Esc cancels</p>
          <p className="preset-tip">Full prompt context stays in a custom clipboard format; it is not pasted as plain text.</p>
        </section>
      </main>
    );
  }

  return (
    <main
      ref={surface}
      className="capture-stage"
      onPointerDown={(event) => {
        if (event.button !== 0) return;
        event.currentTarget.setPointerCapture(event.pointerId);
        const point = { x: event.clientX, y: event.clientY };
        setDragStart(point);
        setDragCurrent(point);
      }}
      onPointerMove={(event) => {
        if (!dragStart) return;
        setDragCurrent({ x: event.clientX, y: event.clientY });
      }}
      onPointerUp={(event) => {
        if (!dragStart) return;
        const end = { x: event.clientX, y: event.clientY };
        void window.screenSnip.completeSelection(dragStart, end).catch(() => {
          setDragStart(undefined);
          setDragCurrent(undefined);
        });
      }}
    >
      <img className="frozen-capture" src={stage.screenshotDataUrl} alt="" draggable={false} />
      <div className="veil" />
      {selection && (
        <div className="selection" style={{
          left: selection.x, top: selection.y, width: selection.width, height: selection.height,
        }} />
      )}
      <div className="instruction">Drag to capture · Esc to cancel</div>
    </main>
  );
}
