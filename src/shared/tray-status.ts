// Human-readable status only. Capture, shortcut ownership and exit remain in Electron main.
export interface TrayShortcutState {
  accelerator: string;
  registered: boolean;
}

export interface TrayStatusLabels {
  shortcut: string;
  tooltip: string;
  capture: string;
}

export function describeTrayShortcut(state: TrayShortcutState): TrayStatusLabels {
  // Never interpolate arbitrary environment text/control characters into a native menu.
  const accelerator = /^[\x20-\x7e]{1,80}$/.test(state.accelerator)
    ? state.accelerator
    : "custom shortcut";

  return {
    shortcut: state.registered
      ? `Shortcut available: ${accelerator}`
      : `Shortcut unavailable: ${accelerator}`,
    tooltip: state.registered
      ? `Screen Snip Prompt — ${accelerator}`
      : "Screen Snip Prompt — shortcut unavailable",
    capture: "Capture region now",
  };
}
