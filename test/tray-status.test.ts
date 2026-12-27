import assert from "node:assert/strict";
import test from "node:test";
import { describeTrayShortcut } from "../src/shared/tray-status.ts";

test("registered normal shortcut produces informative tray status", () => {
  const labels = describeTrayShortcut({ accelerator: "Alt+Shift+S", registered: true });
  assert.equal(labels.shortcut, "Shortcut available: Alt+Shift+S");
  assert.match(labels.tooltip, /Alt\+Shift\+S/);
  assert.equal(labels.capture, "Capture region now");
});

test("occupied shortcut has visible failure state and accessible capture action", () => {
  const labels = describeTrayShortcut({ accelerator: "Alt+Shift+S", registered: false });
  assert.equal(labels.shortcut, "Shortcut unavailable: Alt+Shift+S");
  assert.equal(labels.tooltip, "Screen Snip Prompt — shortcut unavailable");
  assert.equal(labels.capture, "Capture region now");
});

test("untrusted or excessive shortcut strings are not displayed verbatim", () => {
  for (const accelerator of ["", "Alt+Shift+S\nInjected", "X".repeat(81)]) {
    const state = describeTrayShortcut({ accelerator, registered: false });
    assert.equal(state.shortcut, "Shortcut unavailable: custom shortcut");
    assert.doesNotMatch(state.tooltip, /Injected|XXXX/);
  }
});

test("non-sensitive labels contain neither capture data nor origin state", () => {
  const state = describeTrayShortcut({ accelerator: "Ctrl+Alt+Shift+F12", registered: true });
  assert.equal(Object.keys(state).sort().join(","), "capture,shortcut,tooltip");
  assert.ok(Object.values(state).every((value) => value.length < 100));
});
