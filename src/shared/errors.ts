export type ErrorDetail = Record<string, unknown>;

export class ProductError extends Error {
  readonly code: string;
  readonly detail?: ErrorDetail;

  constructor(code: string, message: string, detail?: ErrorDetail) {
    super(message);
    this.name = "ProductError";
    this.code = code;
    if (detail !== undefined) this.detail = detail;
  }
}
