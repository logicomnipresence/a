import {
  readBoundedJSON,
  ReportValidationError,
  validateReport,
} from "../_lib/report.ts";

const responseHeaders = {
  "cache-control": "no-store",
  "content-type": "application/json; charset=utf-8",
  "referrer-policy": "no-referrer",
  "x-content-type-options": "nosniff",
} as const;

export const onRequestPost: PagesFunction<Env> = async ({ env, request }) => {
  if (request.headers.get("content-type")?.split(";", 1)[0].trim() !== "application/json") {
    return jsonResponse(415, { error: "Content-Type must be application/json." });
  }

  try {
    const input = await readBoundedJSON(request);
    const report = validateReport(input);
    const receipt = crypto.randomUUID();
    const now = Math.floor(Date.now() / 1_000);

    await env.REPORTS_DB.prepare(
      `INSERT INTO reports (
        id,
        target_type,
        target_id,
        target_author_pubkey,
        reason,
        user_context,
        status,
        created_at,
        updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, 'open', ?, ?)`,
    )
      .bind(
        receipt,
        report.targetType,
        report.targetID,
        report.targetAuthorPublicKey,
        report.reason,
        report.context,
        now,
        now,
      )
      .run();

    return jsonResponse(202, { receipt, status: "received" });
  } catch (error) {
    if (error instanceof ReportValidationError) {
      return jsonResponse(400, { error: error.message });
    }

    return jsonResponse(503, {
      error: "The report could not be received. Your local hide remains active.",
    });
  }
};

export const onRequest: PagesFunction<Env> = async () =>
  jsonResponse(405, { error: "Method not allowed." }, { Allow: "POST" });

function jsonResponse(
  status: number,
  body: Record<string, string>,
  additionalHeaders: HeadersInit = {},
): Response {
  return Response.json(body, {
    status,
    headers: {
      ...responseHeaders,
      ...additionalHeaders,
    },
  });
}
