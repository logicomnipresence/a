import assert from "node:assert/strict";
import { test } from "node:test";
import { DatabaseSync } from "node:sqlite";
import { readFileSync } from "node:fs";
import { finalizeEvent, generateSecretKey, getPublicKey } from "nostr-tools/pure";
import { identityEventsAPI } from "./identity-events-api.ts";

class TestDatabase {
  sql = new DatabaseSync(":memory:");
  constructor() {
    this.sql.exec(readFileSync(new URL("../../migrations/0005_identity_events.sql", import.meta.url), "utf8"));
    this.sql.exec(readFileSync(new URL("../../migrations/0006_recommended_relays.sql", import.meta.url), "utf8"));
  }
  prepare(query) {
    const sql = this.sql;
    let values = [];
    const statement = {
      bind(...args) { values = args; return statement; },
      async first() { return sql.prepare(query).get(...values) ?? null; },
      async all() { return { results: sql.prepare(query).all(...values) }; },
      async run() { return { meta: sql.prepare(query).run(...values) }; },
    };
    return statement;
  }
}

function fixture() {
  const key = generateSecretKey();
  const pubkey = getPublicKey(key);
  const env = { REPORTS_DB: new TestDatabase(), MODERATION_OWNER_PUBLIC_KEY: pubkey };
  const request = (method, path, event = undefined) => identityEventsAPI.fetch(new Request(
    `https://example.com/api/identity-events${path}`,
    { method, headers: { "Content-Type": "application/json" },
      ...(event ? { body: JSON.stringify({ event }) } : {}) },
  ), env);
  return { key, env, request, pubkey };
}

test("stores and returns the newest signed profile metadata", async () => {
  const f = fixture();
  const old = finalizeEvent({ kind: 0, created_at: 10, tags: [],
    content: JSON.stringify({ name: "old", about: "first" }) }, f.key);
  const current = finalizeEvent({ kind: 0, created_at: 20, tags: [],
    content: JSON.stringify({ name: "alice", display_name: "Alice", about: "hello", picture: "https://cdn.example/avatar.jpg" }) }, f.key);
  assert.equal((await f.request("POST", "/", current)).status, 202);
  assert.equal((await f.request("POST", "/", old)).status, 202);
  const result = await (await f.request("GET", `/${f.pubkey}`)).json();
  assert.equal(result.events.length, 1);
  assert.equal(result.events[0].id, current.id);
  const row = f.env.REPORTS_DB.sql.prepare("SELECT profile_name, profile_about, profile_picture FROM identity_events").get();
  assert.equal(row.profile_name, "Alice");
  assert.equal(row.profile_about, "hello");
  assert.equal(row.profile_picture, "https://cdn.example/avatar.jpg");
});

test("stores NIP-65 and NIP-17 lists independently", async () => {
  const f = fixture();
  const outbox = finalizeEvent({ kind: 10002, created_at: 10, content: "",
    tags: [["r", "wss://both.example"], ["r", "wss://write.example", "write"]] }, f.key);
  const inbox = finalizeEvent({ kind: 10050, created_at: 11, content: "",
    tags: [["relay", "wss://dm.example"]] }, f.key);
  assert.equal((await f.request("POST", "/", outbox)).status, 202);
  assert.equal((await f.request("POST", "/", inbox)).status, 202);
  const result = await (await f.request("GET", `/${f.pubkey}`)).json();
  assert.deepEqual(result.events.map(event => event.kind), [10002, 10050]);
});

test("stores only the owner's official NIP-78 recommended relay configuration", async () => {
  const f = fixture();
  const current = finalizeEvent({ kind: 30078, created_at: 12,
    content: JSON.stringify({ version: 1, relays: [
      { address: "wss://relay.example", posts: true, directMessages: true },
      { address: "wss://inbox.example", posts: false, directMessages: true },
    ] }),
    tags: [["d", "a:official-recommended-relays"]] }, f.key);
  assert.equal((await f.request("POST", "/", current)).status, 202);

  const otherKey = generateSecretKey();
  const unauthorized = finalizeEvent({ kind: 30078, created_at: 13,
    content: JSON.stringify({ version: 1, relays: [
      { address: "wss://other.example", posts: true, directMessages: false },
    ] }),
    tags: [["d", "a:official-recommended-relays"]] }, otherKey);
  assert.equal((await f.request("POST", "/", unauthorized)).status, 403);

  const malformed = finalizeEvent({ kind: 30078, created_at: 14,
    content: JSON.stringify({ version: 1, relays: [
      { address: "wss://relay.example", posts: false, directMessages: false },
    ] }),
    tags: [["d", "a:official-recommended-relays"]] }, f.key);
  assert.equal((await f.request("POST", "/", malformed)).status, 400);

  const result = await (await f.request("GET", `/${f.pubkey}`)).json();
  assert.equal(result.events.find(event => event.kind === 30078).id, current.id);
});

test("rejects tampering, unsupported kinds, and malformed relay lists", async () => {
  const f = fixture();
  const profile = finalizeEvent({ kind: 0, created_at: 10, tags: [], content: "{}" }, f.key);
  assert.equal((await f.request("POST", "/", { ...profile, content: "tampered" })).status, 401);
  const note = finalizeEvent({ kind: 1, created_at: 10, tags: [], content: "note" }, f.key);
  assert.equal((await f.request("POST", "/", note)).status, 400);
  const insecure = finalizeEvent({ kind: 10002, created_at: 10, content: "", tags: [["r", "ws://relay.example"]] }, f.key);
  assert.equal((await f.request("POST", "/", insecure)).status, 400);
  const tooMany = finalizeEvent({ kind: 10050, created_at: 10, content: "",
    tags: [1, 2, 3, 4].map(value => ["relay", `wss://dm${value}.example`]) }, f.key);
  assert.equal((await f.request("POST", "/", tooMany)).status, 400);
});

test("returns an empty set for an unknown public key", async () => {
  const f = fixture();
  const result = await (await f.request("GET", `/${f.pubkey}`)).json();
  assert.deepEqual(result.events, []);
});
