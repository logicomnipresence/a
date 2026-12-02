import { Hono } from "hono";
import type { VerifiedEvent } from "nostr-tools/pure";
import { isPublicKey, ModerationError, parseSignedEvent } from "./moderation-auth.ts";

type Bindings = { Bindings: Env };
type ProfileFields = { name: string | null; about: string | null; picture: string | null };
type IdentityRow = { event_json: string };

const allowedKinds = new Set([0, 10002, 10050, 30078]);
const recommendedRelayConfigurationIdentifier = "a:official-recommended-relays";
const maxRecommendedRelays = 8;
const maxBodyBytes = 64 * 1024;
const maxProfileContentBytes = 32 * 1024;
const maxAppConfigurationContentBytes = 16 * 1024;

export const identityEventsAPI = new Hono<Bindings>().basePath("/api/identity-events");

identityEventsAPI.onError((error, context) => {
  if (error instanceof ModerationError) return context.json({ error: error.message }, error.status);
  return context.json({ error: "Identity recovery is temporarily unavailable." }, 503);
});

identityEventsAPI.use("*", async (context, next) => {
  context.header("X-Content-Type-Options", "nosniff");
  await next();
});

identityEventsAPI.post("*", async context => {
  context.header("Cache-Control", "no-store");
  const body = await boundedJSON(context.req.raw);
  const event = parseSignedEvent(body.event);
  if (!allowedKinds.has(event.kind)) throw new ModerationError(400, "Unsupported identity event kind.");
  if (event.kind === 30078 && event.pubkey !== context.env.MODERATION_OWNER_PUBLIC_KEY) {
    throw new ModerationError(403, "Only the official owner may publish recommended relays.");
  }
  if (event.created_at > Math.floor(Date.now() / 1000) + 60 * 10) {
    throw new ModerationError(400, "The identity event timestamp is in the future.");
  }
  const profile = validateIdentityEvent(event);
  const identifier = event.kind === 30078 ? recommendedRelayConfigurationIdentifier : "";
  const eventJSON = JSON.stringify(event);
  const now = Math.floor(Date.now() / 1000);
  await context.env.REPORTS_DB.prepare(`INSERT INTO identity_events
    (pubkey, kind, identifier, event_id, created_at, event_json, profile_name, profile_about, profile_picture, stored_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(pubkey, kind, identifier) DO UPDATE SET
      event_id=excluded.event_id, created_at=excluded.created_at, event_json=excluded.event_json,
      profile_name=excluded.profile_name, profile_about=excluded.profile_about,
      profile_picture=excluded.profile_picture, stored_at=excluded.stored_at
    WHERE excluded.created_at > identity_events.created_at
       OR (excluded.created_at = identity_events.created_at AND excluded.event_id > identity_events.event_id)`)
    .bind(event.pubkey, event.kind, identifier, event.id, event.created_at, eventJSON,
      profile.name, profile.about, profile.picture, now).run();
  const current = await context.env.REPORTS_DB.prepare(
    "SELECT event_id FROM identity_events WHERE pubkey=? AND kind=? AND identifier=?",
  ).bind(event.pubkey, event.kind, identifier).first<{ event_id: string }>();
  return context.json({ accepted: true, current: current?.event_id === event.id }, 202);
});

identityEventsAPI.get("/:pubkey", async context => {
  const pubkey = context.req.param("pubkey").toLowerCase();
  if (!isPublicKey(pubkey)) throw new ModerationError(400, "Invalid public key.");
  const rows = await context.env.REPORTS_DB.prepare(
    "SELECT event_json FROM identity_events WHERE pubkey=? ORDER BY kind",
  ).bind(pubkey).all<IdentityRow>();
  const events = rows.results.map(row => JSON.parse(row.event_json));
  context.header("Cache-Control", "public, max-age=60, must-revalidate");
  return context.json({ events });
});

function validateIdentityEvent(event: VerifiedEvent): ProfileFields {
  if (event.kind === 0) return validateProfile(event);
  if (event.kind === 30078) return validateRecommendedRelayConfiguration(event);
  if (event.content !== "") throw new ModerationError(400, "Relay-list content must be empty.");
  if (event.tags.length === 0 || event.tags.length > 32) {
    throw new ModerationError(400, "Invalid relay list.");
  }
  if (event.kind === 10050 && event.tags.length > 3) {
    throw new ModerationError(400, "A DM inbox list may contain at most three relays.");
  }
  for (const tag of event.tags) {
    if (event.kind === 10002) {
      if (tag[0] !== "r" || tag.length < 2 || tag.length > 3
        || (tag[2] !== undefined && tag[2] !== "read" && tag[2] !== "write")) {
        throw new ModerationError(400, "Invalid NIP-65 relay tag.");
      }
    } else if (tag[0] !== "relay" || tag.length !== 2) {
      throw new ModerationError(400, "Invalid NIP-17 inbox relay tag.");
    }
    validateRelayURL(tag[1]);
  }
  return { name: null, about: null, picture: null };
}

function validateRecommendedRelayConfiguration(event: VerifiedEvent): ProfileFields {
  if (event.tags.length !== 1 || event.tags[0].length !== 2
    || event.tags[0][0] !== "d" || event.tags[0][1] !== recommendedRelayConfigurationIdentifier) {
    throw new ModerationError(400, "Invalid recommended relay configuration identifier.");
  }
  if (new TextEncoder().encode(event.content).byteLength > maxAppConfigurationContentBytes) {
    throw new ModerationError(413, "Recommended relay configuration is too large.");
  }

  let input: unknown;
  try { input = JSON.parse(event.content); } catch {
    throw new ModerationError(400, "Invalid recommended relay configuration.");
  }
  if (!input || typeof input !== "object" || Array.isArray(input)) {
    throw new ModerationError(400, "Invalid recommended relay configuration.");
  }
  const document = input as Record<string, unknown>;
  if (document.version !== 1 || !Array.isArray(document.relays)
    || document.relays.length > maxRecommendedRelays) {
    throw new ModerationError(400, "Invalid recommended relay configuration.");
  }

  const relayURLs = new Set<string>();
  for (const inputRelay of document.relays) {
    if (!inputRelay || typeof inputRelay !== "object" || Array.isArray(inputRelay)) {
      throw new ModerationError(400, "Invalid recommended relay.");
    }
    const relay = inputRelay as Record<string, unknown>;
    if (typeof relay.address !== "string" || typeof relay.posts !== "boolean"
      || typeof relay.directMessages !== "boolean" || (!relay.posts && !relay.directMessages)) {
      throw new ModerationError(400, "Invalid recommended relay.");
    }
    validateRelayURL(relay.address);
    const normalized = new URL(relay.address).toString().toLowerCase();
    if (relayURLs.has(normalized)) throw new ModerationError(400, "Duplicate recommended relay.");
    relayURLs.add(normalized);
  }
  return { name: null, about: null, picture: null };
}

function validateProfile(event: VerifiedEvent): ProfileFields {
  if (new TextEncoder().encode(event.content).byteLength > maxProfileContentBytes) {
    throw new ModerationError(413, "Profile metadata is too large.");
  }
  let metadata: unknown;
  try { metadata = JSON.parse(event.content); } catch { throw new ModerationError(400, "Invalid profile metadata."); }
  if (!metadata || typeof metadata !== "object" || Array.isArray(metadata)) {
    throw new ModerationError(400, "Invalid profile metadata.");
  }
  const value = metadata as Record<string, unknown>;
  const optionalString = (key: string, limit: number): string | null => {
    const candidate = value[key];
    if (candidate === undefined || candidate === null || candidate === "") return null;
    if (typeof candidate !== "string" || candidate.length > limit) {
      throw new ModerationError(400, `Invalid profile ${key}.`);
    }
    return candidate;
  };
  const name = optionalString("display_name", 256) ?? optionalString("name", 256);
  const about = optionalString("about", 10_000);
  const picture = optionalString("picture", 2048);
  if (picture) {
    let url: URL;
    try { url = new URL(picture); } catch { throw new ModerationError(400, "Invalid profile picture URL."); }
    if (url.protocol !== "https:" && url.protocol !== "http:") {
      throw new ModerationError(400, "Invalid profile picture URL.");
    }
  }
  return { name, about, picture };
}

function validateRelayURL(value: string | undefined) {
  if (!value || value.length > 2048) throw new ModerationError(400, "Invalid relay URL.");
  let url: URL;
  try { url = new URL(value); } catch { throw new ModerationError(400, "Invalid relay URL."); }
  if (url.protocol !== "wss:" || !url.hostname || url.username || url.password || url.hash) {
    throw new ModerationError(400, "Invalid relay URL.");
  }
}

async function boundedJSON(request: Request): Promise<Record<string, unknown>> {
  const declared = Number(request.headers.get("content-length"));
  if (Number.isFinite(declared) && declared > maxBodyBytes) throw new ModerationError(413, "Request body is too large.");
  const text = await request.text();
  if (new TextEncoder().encode(text).byteLength > maxBodyBytes) throw new ModerationError(413, "Request body is too large.");
  let input: unknown;
  try { input = JSON.parse(text); } catch { throw new ModerationError(400, "Invalid JSON body."); }
  if (!input || typeof input !== "object" || Array.isArray(input)) throw new ModerationError(400, "A JSON object is required.");
  return input as Record<string, unknown>;
}
