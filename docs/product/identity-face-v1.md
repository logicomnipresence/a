# Identity Face v1

Identity Face is the deterministic fallback avatar used by `a`. A canonical public identity always produces the same color, eye geometry, emotion, and gesture sequence without storing profile data.

## Source of truth

The immutable v1 motion catalog lives at `a/identity-face-v1.json` and is bundled with the app. Rendering never depends on a network request. The exact same file may later be published through a versioned CDN path for other clients, but v1 must never be replaced in place.

The catalog has two independent versions:

- `schemaVersion` defines how the JSON is decoded.
- `identityVersion` defines the visual identity contract.

A future schema can add transport or metadata fields without changing existing faces. A future identity version can intentionally introduce new emotions or rendering behavior while v1 remains available.

## Deterministic seed

1. Convert the supplied identity to its canonical public form. Private and public representations of the same key must resolve to the same value.
2. When no canonical value exists, use `a:identity-face:anonymous`.
3. Compute SHA-256 over the UTF-8 string `a:identity-face:v1:<canonical identity>`.

The digest controls the face as follows:

| Bytes | Meaning |
| --- | --- |
| `0...1` | hue |
| `2` | saturation |
| `3` | lightness |
| `5` | eye spacing |
| `6` | base eye height |
| `7, 14` | weighted emotion selector |
| `8` | movement amplitude |
| `9` | initial horizontal direction |
| `10` | initial delay |
| `11` | idle duration |
| `12` | base movement duration |
| `13` | base hold duration |
| `15...16` | weighted gesture selector |

All byte-to-range mappings are linear and inclusive. Color is converted from HSL to sRGB and lightness is increased in `0.015` steps until black eyes reach at least a `5:1` contrast ratio or lightness reaches `0.82`.

## Catalog semantics

Emotion and gesture weights are sampled by mapping an unsigned 16-bit selector to `[0, totalWeight)`, then selecting the first item whose cumulative weight exceeds that value. JSON array order is therefore part of the frozen v1 contract.

For animation cycle `n`, the gesture selector is mixed with wrapping unsigned 16-bit arithmetic:

```text
selector + (n * 40503) + 7919
```

Each step contains normalized `x` and `y` offsets, duration and hold multipliers, and a cubic Bezier curve in CSS-compatible `(x1, y1, x2, y2)` form. The renderer:

1. Multiplies offsets by the identity movement amplitude and avatar diameter.
2. Mirrors horizontal offsets using the identity direction and alternates that direction each cycle.
3. Multiplies `durationScale` by the identity base movement duration.
4. Multiplies `holdScale` by the identity base hold duration.
5. Waits the identity idle duration plus `0`, `0.35`, or `0.70` seconds after each completed gesture.

Animations run only while the avatar is visible, the app is active, and Reduce Motion is disabled. Static fallbacks behind remote images never animate.

## V1 guarantees

- Public and private forms of one identity render identically.
- No runtime randomness, clock value, network response, or persisted state affects the result.
- Eye size stays constant; only spacing, base position, and shared gaze offset vary.
- Invalid catalogs are rejected before use.
- The app retains a minimal compiled fallback so a missing resource cannot crash the UI.
- Tests freeze a known identity-to-emotion and identity-to-gesture vector.

New emotions belong in Identity Face v2. Published v1 weights, ordering, gestures, curves, constants, and seed rules are immutable.
