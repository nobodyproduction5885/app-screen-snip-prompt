const { contextBridge, ipcRenderer } = require("electron") as typeof import("electron");

const STAGE_CHANNEL = "screen-snip:stage";
const RENDERER_READY = "screen-snip:renderer-ready";
const COMPLETE_SELECTION = "screen-snip:complete-selection";
const SELECT_PRESET = "screen-snip:select-preset";
const CANCEL = "screen-snip:cancel";

contextBridge.exposeInMainWorld("screenSnip", {
  onStage(callback: (stage: unknown) => void) {
    ipcRenderer.removeAllListeners(STAGE_CHANNEL);
    ipcRenderer.on(STAGE_CHANNEL, (_event, stage) => callback(stage));
  },
  clearStageListeners() {
    ipcRenderer.removeAllListeners(STAGE_CHANNEL);
  },
  ready() {
    return ipcRenderer.invoke(RENDERER_READY);
  },
  completeSelection(start: { x: number; y: number }, end: { x: number; y: number }) {
    return ipcRenderer.invoke(COMPLETE_SELECTION, { start, end });
  },
  selectPreset(slot: number, originLabel: string) {
    return ipcRenderer.invoke(SELECT_PRESET, { slot, originLabel });
  },
  cancel() {
    return ipcRenderer.invoke(CANCEL);
  },
});
