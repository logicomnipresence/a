export const maximumReportBytes = 4_096;
export const maximumContextLength = 500;

export const reportReasons = [
  "spam",
  "nudity",
  "profanity",
  "illegal",
  "malware",
  "impersonation",
  "other",
] as const;

export type ReportReason = (typeof reportReasons)[number];

export type ValidatedReport = {
  targetType: "event" | "pubkey";
  targetID: string;
  targetAuthorPublicKey: string | null;
  reason: ReportReason;
  context: string | null;
};

export class ReportValidationError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "ReportValidationError";
  }
}

export async function readBoundedJSON(
  request: Request,
  maximumBytes = maximumReportBytes,
): Promise<unknown> {
  const declaredLength = request.headers.get("content-length");
  if (declaredLength !== null && Number(declaredLength) > maximumBytes) {
    throw new ReportValidationError("Report is too large.");
  }

  if (request.body === null) {
    throw new ReportValidationError("Report body is required.");
  }

  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let byteCount = 0;

  while (true) {
    const { done, value } = await reader.read();
    if (done) break;

    byteCount += value.byteLength;
    if (byteCount > maximumBytes) {
      await reader.cancel();
      throw new ReportValidationError("Report is too large.");
    }
    chunks.push(value);
  }

  const bytes = new Uint8Array(byteCount);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }

  try {
    return JSON.parse(
      new TextDecoder("utf-8", { fatal: true, ignoreBOM: false }).decode(bytes),
    );
  } catch {
    throw new ReportValidationError("Report body must be valid JSON.");
  }
}

export function validateReport(input: unknown): ValidatedReport {
  if (!isRecord(input) || !hasOnlyKeys(input, ["schemaVersion", "target", "reason", "context"])) {
    throw new ReportValidationError("Report has an invalid shape.");
  }
  if (input.schemaVersion !== 1) {
    throw new ReportValidationError("Unsupported report schema.");
  }
  if (!isRecord(input.target) || !hasOnlyKeys(input.target, ["type", "id", "authorPublicKey"])) {
    throw new ReportValidationError("Report target is invalid.");
  }

  const targetType = input.target.type;
  if (targetType !== "event" && targetType !== "pubkey") {
    throw new ReportValidationError("Report target type is invalid.");
  }
  if (!isNostrHexID(input.target.id)) {
    throw new ReportValidationError("Report target identifier is invalid.");
  }

  let targetAuthorPublicKey: string | null = null;
  if (targetType === "event" && input.target.authorPublicKey !== undefined) {
    if (!isNostrHexID(input.target.authorPublicKey)) {
      throw new ReportValidationError("Target author identifier is invalid.");
    }
    targetAuthorPublicKey = input.target.authorPublicKey.toLowerCase();
  }
  if (targetType === "pubkey" && input.target.authorPublicKey !== undefined) {
    throw new ReportValidationError("Public-key targets cannot include an author.");
  }

  if (typeof input.reason !== "string" || !isReportReason(input.reason)) {
    throw new ReportValidationError("Report reason is invalid.");
  }

  let context: string | null = null;
  if (input.context !== undefined && input.context !== null) {
    if (typeof input.context !== "string") {
      throw new ReportValidationError("Report context is invalid.");
    }
    const trimmedContext = input.context.trim();
    if (trimmedContext.length > maximumContextLength) {
      throw new ReportValidationError("Report context is too long.");
    }
    context = trimmedContext.length > 0 ? trimmedContext : null;
  }

  return {
    targetType,
    targetID: input.target.id.toLowerCase(),
    targetAuthorPublicKey,
    reason: input.reason,
    context,
  };
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function hasOnlyKeys(value: Record<string, unknown>, keys: readonly string[]): boolean {
  const allowedKeys = new Set(keys);
  return Object.keys(value).every((key) => allowedKeys.has(key));
}

function isNostrHexID(value: unknown): value is string {
  return typeof value === "string" && /^[0-9a-fA-F]{64}$/.test(value);
}

function isReportReason(value: string): value is ReportReason {
  return (reportReasons as readonly string[]).includes(value);
}
