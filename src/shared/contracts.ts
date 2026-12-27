export interface Point {
  x: number;
  y: number;
}

export interface Size {
  width: number;
  height: number;
}

export interface Rect extends Point, Size {}

export interface DisplayCapture {
  displayId: string;
  bounds: Rect;
  dipSize: Size;
  pixelSize: Size;
  scaleFactor: number;
}

export interface CaptureRegion extends Rect {}

export interface PhysicalCrop extends Rect {}

export interface CapturePreset {
  id: string;
  slot: number;
  label: string;
  stamp: string;
  promptTokens: string[];
  route: string;
  includeMetadataBorder: boolean;
}

export interface PromptContributor {
  inputToken: string;
  id: string;
  version: string;
  status: "active" | "deprecated" | "disabled";
}

export interface PromptExpansionContext {
  catalog: {
    id: string;
    version: string;
    revision: string;
  };
  inputs: string[];
  contributors: PromptContributor[];
  warnings: string[];
  expansion: string;
}

export interface RoutingContext {
  schemaVersion: 2;
  preset: {
    id: string;
    slot: number;
    label: string;
    stamp: string;
  };
  route: string;
  origin: {
    kind: "screen-region";
    displayId: string;
    userLabel: string | null;
    applicationVerified: false;
  };
  prompt: PromptExpansionContext;
  image: {
    crop: Size;
    processed: Size;
    metadataBorder: {
      present: boolean;
      width: number;
      height: number;
    };
  };
}

export interface SelectStage {
  stage: "select";
  screenshotDataUrl: string;
  display: DisplayCapture;
}

export interface PresetStage {
  stage: "preset";
  previewDataUrl: string;
  presets: CapturePreset[];
  originLabel: string;
  lastPresetSlot?: number;
}

export type CaptureStage = SelectStage | PresetStage;
