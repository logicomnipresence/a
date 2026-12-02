import { verifyEvent, type VerifiedEvent } from "nostr-tools/pure";

export type ModerationRole = "owner" | "admin" | "moderator";

export class ModerationError extends Error {
  status: 400 | 401 | 403 | 404 | 409 | 413 | 429 | 503;

  constructor(status: ModerationError["status"], message: string) {
    super(message);
    this.status = status;
  }
}

export function isPublicKey(value: unknown): value is string {
  return typeof value === "string" && /^[a-f0-9]{64}$/.test(value);
}

export function parseSignedEvent(input: unknown): VerifiedEvent {
  if (!input || typeof input !== "object" || Array.isArray(input)) {
    throw new ModerationError(400, "A signed Nostr event is required.");
  }
  const candidate = input as Record<string, unknown>;
  if (!isPublicKey(candidate.pubkey) || typeof candidate.id !== "string"
    || typeof candidate.sig !== "string" || typeof candidate.content !== "string"
    || !Number.isSafeInteger(candidate.created_at) || !Number.isSafeInteger(candidate.kind)
    || !Array.isArray(candidate.tags)
    || !candidate.tags.every(tag => Array.isArray(tag) && tag.every(value => typeof value === "string"))) {
    throw new ModerationError(400, "Invalid Nostr event.");
  }
  const event = JSON.parse(JSON.stringify(input));
  if (!verifyEvent(event)) throw new ModerationError(401, "Invalid Nostr signature.");
  return event;
}

export async function authenticate(request: Request, body: string, now: number): Promise<VerifiedEvent> {
  const header = request.headers.get("authorization");
  if (!header?.startsWith("Nostr ") || header.length > 8192) {
    throw new ModerationError(401, "A signed NIP-98 request is required.");
  }
  let input: unknown;
  try {
    input = JSON.parse(new TextDecoder("utf-8", { fatal: true, ignoreBOM: false }).decode(
      Uint8Array.from(atob(header.slice(6)), character => character.charCodeAt(0)),
    ));
  } catch {
    throw new ModerationError(401, "Invalid NIP-98 authorization.");
  }
  const event = parseSignedEvent(input);
  const value = (name: string) => {
    const tags = event.tags.filter(tag => tag[0] === name);
    return tags.length === 1 && tags[0].length === 2 ? tags[0][1] : undefined;
  };
  if (event.kind !== 27235 || event.content !== "" || Math.abs(event.created_at - now) > 60
    || value("u") !== request.url || value("method") !== request.method) {
    throw new ModerationError(401, "The authorization does not match this request.");
  }
  if (body !== "") {
    const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(body));
    const hash = Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join("");
    if (value("payload") !== hash) throw new ModerationError(401, "The request body was not authorized.");
  }
  return event;
}

export function canManageRole(actor: ModerationRole, targetRole: string | null, nextRole: string | null): boolean {
  if (actor === "owner") return nextRole === null || nextRole === "admin" || nextRole === "moderator";
  return actor === "admin" && (targetRole === null || targetRole === "moderator")
    && (nextRole === null || nextRole === "moderator");
}
