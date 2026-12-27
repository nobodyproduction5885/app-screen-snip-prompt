export class AppError extends Error {
    code;
    detail;
    constructor(code, message, detail) {
        super(message);
        this.name = "AppError";
        this.code = code;
        if (detail !== undefined)
            this.detail = detail;
    }
}
export function asAppError(error) {
    if (error instanceof AppError)
        return error;
    if (error instanceof Error)
        return new AppError("INTERNAL", error.message);
    return new AppError("INTERNAL", String(error));
}
