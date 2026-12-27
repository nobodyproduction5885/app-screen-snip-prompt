import type { CaptureStage, Point } from "../shared/contracts";

interface ScreenSnipBridge {
  onStage(callback: (stage: CaptureStage) => void): void;
  clearStageListeners(): void;
  ready(): Promise<{ ok: true }>;
  completeSelection(start: Point, end: Point): Promise<{ ok: true }>;
  selectPreset(slot: number, originLabel: string): Promise<{ ok: true }>;
  cancel(): Promise<{ ok: true }>;
}

declare global {
  interface Window {
    screenSnip: ScreenSnipBridge;
  }
}

export {};
