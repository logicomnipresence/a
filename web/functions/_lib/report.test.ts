import assert from "node:assert/strict";
import test from "node:test";

import {
  maximumContextLength,
  readBoundedJSON,
  ReportValidationError,
  validateReport,
} from "./report.ts";

const eventID = "a".repeat(64);
const authorPublicKey = "b".repeat(64);

test("validates the minimum event report", () => {
  assert.deepEqual(
    validateReport({
      schemaVersion: 1,
      target: { type: "event", id: eventID, authorPublicKey },
      reason: "spam",
    }),
    {
      targetType: "event",
      targetID: eventID,
      targetAuthorPublicKey: authorPublicKey,
      reason: "spam",
      context: null,
    },
  );
});

test("validates a public-key report without a reporter identity", () => {
  assert.deepEqual(
    validateReport({
      schemaVersion: 1,
      target: { type: "pubkey", id: authorPublicKey },
      reason: "impersonation",
      context: "  Misleading profile  ",
    }),
    {
      targetType: "pubkey",
      targetID: authorPublicKey,
      targetAuthorPublicKey: null,
      reason: "impersonation",
      context: "Misleading profile",
    },
  );
});

test("rejects unknown fields instead of collecting them", () => {
  assert.throws(
    () =>
      validateReport({
        schemaVersion: 1,
        target: { type: "event", id: eventID },
        reason: "other",
        reporterPublicKey: authorPublicKey,
      }),
    ReportValidationError,
  );
});

test("rejects invalid Nostr identifiers and reasons", () => {
  assert.throws(
    () =>
      validateReport({
        schemaVersion: 1,
        target: { type: "event", id: "note1invalid" },
        reason: "harassment",
      }),
    ReportValidationError,
  );
});

test("rejects context over the documented limit", () => {
  assert.throws(
    () =>
      validateReport({
        schemaVersion: 1,
        target: { type: "event", id: eventID },
        reason: "other",
        context: "x".repeat(maximumContextLength + 1),
      }),
    ReportValidationError,
  );
});

test("reads a bounded JSON body", async () => {
  const request = new Request("https://a.logicomnipresence.com/api/reports", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ schemaVersion: 1 }),
  });

  assert.deepEqual(await readBoundedJSON(request), { schemaVersion: 1 });
});

test("rejects a streamed body that exceeds its byte limit", async () => {
  const request = new Request("https://a.logicomnipresence.com/api/reports", {
    method: "POST",
    body: "12345",
  });

  await assert.rejects(() => readBoundedJSON(request, 4), ReportValidationError);
});
