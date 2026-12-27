import type { CapturePreset } from "./contracts.ts";

// Source-compiled, user-reviewed feedback stamps. This is not a runtime-config file.
// The original qualified 0.1.0 presets remain in historical Git/evidence.
export const DEFAULT_PRESETS: CapturePreset[] = [
  {
    "id": "dislike",
    "slot": 1,
    "label": "I don't like this",
    "stamp": "I DON'T LIKE THIS",
    "promptTokens": [
      "~cf"
    ],
    "route": "feedback",
    "includeMetadataBorder": true
  },
  {
    "id": "fix-this",
    "slot": 2,
    "label": "Fix this",
    "stamp": "FIX THIS",
    "promptTokens": [
      "~cf",
      "~eh"
    ],
    "route": "feedback",
    "includeMetadataBorder": true
  },
  {
    "id": "not-working",
    "slot": 3,
    "label": "Not working",
    "stamp": "NOT WORKING",
    "promptTokens": [
      "~eh"
    ],
    "route": "feedback",
    "includeMetadataBorder": true
  },
  {
    "id": "hard-to-read",
    "slot": 4,
    "label": "Hard to read",
    "stamp": "HARD TO READ",
    "promptTokens": [
      "~cf"
    ],
    "route": "feedback",
    "includeMetadataBorder": true
  },
  {
    "id": "too-small",
    "slot": 5,
    "label": "Too small",
    "stamp": "TOO SMALL",
    "promptTokens": [
      "~cf"
    ],
    "route": "feedback",
    "includeMetadataBorder": true
  },
  {
    "id": "alignment-off",
    "slot": 6,
    "label": "Alignment is off",
    "stamp": "ALIGNMENT IS OFF",
    "promptTokens": [
      "~cf"
    ],
    "route": "feedback",
    "includeMetadataBorder": true
  },
  {
    "id": "confusing",
    "slot": 7,
    "label": "Confusing",
    "stamp": "CONFUSING",
    "promptTokens": [
      "~cf"
    ],
    "route": "feedback",
    "includeMetadataBorder": true
  },
  {
    "id": "improve-this",
    "slot": 8,
    "label": "Improve this",
    "stamp": "IMPROVE THIS",
    "promptTokens": [
      "~cf",
      "~eh"
    ],
    "route": "feedback",
    "includeMetadataBorder": true
  },
  {
    "id": "keep-this",
    "slot": 9,
    "label": "Keep this",
    "stamp": "KEEP THIS",
    "promptTokens": [
      "~cf"
    ],
    "route": "feedback",
    "includeMetadataBorder": true
  }
];
