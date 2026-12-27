export type ErrorDetail = Record<string, unknown>;
export declare class AppError extends Error {
    readonly code: string;
    readonly detail?: ErrorDetail;
    constructor(code: string, message: string, detail?: ErrorDetail);
}
export declare function asAppError(error: unknown): AppError;
