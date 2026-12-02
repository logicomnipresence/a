# Service Database Operations

The D1 database stores private App Store safety operations and the current
signed public identity events explicitly published through a: profile metadata
(kind 0), NIP-65 relay lists (kind 10002), NIP-17 inbox lists (kind 10050),
and a’s official app-specific relay recommendations (NIP-78 kind 30078).
It is not a general Nostr mirror and must not store private keys, decrypted
messages, arbitrary relay traffic, analytics, social graphs, or device IDs.

## Apply migrations

Local:

```sh
npx wrangler d1 migrations apply a-moderation-production --local
```

Production:

```sh
npx wrangler d1 migrations apply a-moderation-production --remote
```

## Review

The accountable Product Safety operator reviews rows in `reports` ordered by
`status` and `created_at`. No public administration UI is part of version 1.

Closing a report requires setting `status`, `resolution_code`, `resolved_at`,
`updated_at`, and `delete_after`. Under the current draft retention policy,
`delete_after` is 90 days after resolution unless a documented legal hold
applies.

## Retention

Deletion is an explicit moderation runbook task for version 1. Do not add a cron
or queue until report volume demonstrates that manual enforcement is unreliable.
The release is not operationally ready until a named owner has exercised review,
resolution, and deletion against non-production test data.
