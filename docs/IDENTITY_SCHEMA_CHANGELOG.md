# identity.schema.v1.json — design changelog

This document records the design history of the operator identity
manifest schema (`/api/identity.schema.v1.json`). Within this
repository it is the design-history reference for changes within
schema v1 and the rationale for any future major version bump. It is
not a chain-anchored attestation and not equivalent to an external
append-only log: see the retention note below.

## 2026-12-11 — the anchors are on the XPR Network, not on "Metal A-chain"

### Summary

No schema change. Wording only. Entries below, written from 2026-06 to
2026-12, say the DAG root is inscribed on "Metal A-chain". That was not
true when it was written and is not true now. Measured on 2026-12-11,
Metal mainnet and the Tahoe testnet run only the avm, evm and platform
VMs and have no chain under the alias A. Every anchor sits on the XPR
Network (chain_id `384da888…`), a standalone Antelope chain. Metallicus
calls that chain Metal's A-Chain and plans to move it onto PulseVM on
Metal (pulsevm PR #129, still open); its cutover runbook keeps history
from before the move as an XPR archive, so past anchors stay XPR Network
anchors either way. The entries below are kept as written, as a record;
read "Metal A-chain" in them as "the XPR Network". The schema value
`metal-a-chain` and the `/api/legacy-a-chain/` path are unchanged,
because past receipts and third-party verify steps read them. The
public pages, `llms.txt`, the OpenAPI description, the Constitution
(v0.11) and the reader-facing docs now name the XPR Network.

## 2026-12-08 — schema v2: `verification_pq.algorithm` accepts all three FIPS 204 levels

### Summary

Compatible relaxation within v2; no v3. `verification_pq.algorithm` changes
from enum `["ML-DSA-65", "ML-DSA-87"]` to enum
`["ML-DSA-44", "ML-DSA-65", "ML-DSA-87"]`. Every document that was valid stays
valid. The current key does not change: it is still ML-DSA-87, published at
`/api/identity.json.mldsa87.sig` and `/.well-known/operator-identity-mldsa87.pub`.
The level in `algorithm` must match the number in the public key and signature
file names (`operator-identity-mldsa<NN>.pub`, `identity.json.mldsa<NN>.sig`).
The `description` of `algorithm`, `pubkey_url` and `signature_url` now say so.

### Why

The verifying side (schema, `scripts/check-identity-pq.sh`, CI, tests) is
aligned with PulseVM PR #116 (MetalBlockchain/pulsevm), which implements
ML-DSA-44, -65 and -87 as equal key types. That PR is not merged as of this
entry, and no network is known to accept ML-DSA account keys yet; this change
is about what this repository can verify, not about any network's support. The
design is `docs/superpowers/specs/2026-12-08-identity-mldsa-all-levels-design.md`.

### Compatibility

Compatible for documents, not for pinned schema bytes: a consumer that pinned
the schema document by SHA-256 must re-pin to accept an ML-DSA-44 manifest.
No ML-DSA-44 or ML-DSA-65 key is published today; the signing key stays
ML-DSA-87.

## 2026-10-16 — schema v2: `verification_pq.algorithm` accepts ML-DSA-87 (current key)

### Summary

Compatible relaxation within v2; no v3. `verification_pq.algorithm` changes
from const `ML-DSA-65` to enum `["ML-DSA-65", "ML-DSA-87"]`. Every document
that was valid stays valid, including the manifest signed with ML-DSA-65 on
2026-10-15. The current key is ML-DSA-87: the detached signature is published
at `/api/identity.json.mldsa87.sig` and the public key at
`/.well-known/operator-identity-mldsa87.pub`. Schema descriptions that name the
current paths and command now name the ML-DSA-87 ones.

### Why

The parameter was re-selected on its own merits. ML-DSA-87 is the highest
ML-DSA level and the level NSA CNSA 2.0 specifies for all classification
levels. The identity PQ signature is a record meant to be checked by third
parties against published guidance, so the level that guidance names is the
one to use. The 2026-10-15 entry below said the algorithm
"follows Metallicus' basic choice" of ML-DSA-65. That premise was wrong:
PulseVM PR #116 (MetalBlockchain/pulsevm) implements ML-DSA-44, -65 and -87
as equal key types with no default among them; ML-DSA-65 only appeared in
examples. The change of key is a normal key
rotation, not a schema bump.

### Compatibility

Compatible. A consumer that validated against the 2026-10-15 v2 schema keeps
validating the 2026-10-15 manifest. Compatibility holds for documents, not
for pinned schema bytes: a consumer that pinned the 2026-10-15 schema by
SHA-256 (as the schema advises) must re-pin to accept ML-DSA-87 manifests. A consumer that hard-coded `ML-DSA-65`
must accept `ML-DSA-87` for manifests issued from 2026-10-16. The ML-DSA-65
public key and signature from 2026-10-15 are no longer published. The
verification command is unchanged except for the two file names
(`docs/IDENTITY_VERIFICATION.md` Step 2b).

## 2026-10-15 — schema v2: additive ML-DSA-65 signature

### Summary

`identity.schema.v2.json` is `identity.schema.v1.json` with `schema_version`
const `2` and a required `verification_pq` object next to the unchanged
`verification` block. `verification_pq` names the algorithm (`ML-DSA-65`),
standard (`FIPS 204`), context string (`freedom-yield/validator-identity`),
the public key URL and its `sha256:` fingerprint (of the DER SPKI), the
signature URL, the OpenSSL verify command, and the minimum OpenSSL version
(`3.5`). `identity.json` is additionally signed with ML-DSA-65; the detached
signature is published at `/api/identity.json.mldsa65.sig` and the public key at
`/.well-known/operator-identity-mldsa65.pub`.

### Why

The identity manifest is a long-lived, publicly verifiable record. A second,
post-quantum signature over the same bytes lets a verifier check it with
standard OpenSSL 3.5+, without project-specific tooling, while the existing
ed25519 signature stays the primary one. The algorithm follows Metallicus'
basic choice; a change of algorithm is a normal key rotation, not a schema bump.
(Superseded 2026-10-16: this premise was wrong; see the entry above.)

### Compatibility

Additive. The ed25519 signature, `identity.json.sig` and the `verification`
block are unchanged, so a v1 consumer ignores `verification_pq` and keeps
working. The v1 schema stays published for manifests issued before this entry.
A v2 verifier requires the ML-DSA-65 signature to verify.

### What changed

- New: `identity.schema.v2.json`; `/api/identity.json.mldsa65.sig`;
  `/.well-known/operator-identity-mldsa65.pub`.
- `verification_pq` is covered by the ed25519 signature, so the existing key
  vouches for the PQ key; the PQ signature over the same bytes proves
  possession.
- `/api/evidence.json` `live_artifacts.identity_manifest` gains
  `pq_signature_url` and `pq_pubkey_url`, and `formal_schema_url` points at
  the v2 schema.
- Verification recipe: `docs/IDENTITY_VERIFICATION.md` Step 2b.

## 2026-08-17 — `anchor.chain_backend` is a protocol family, not an execution engine

### Summary

`anchor-receipt.schema.v*.json` and `anchor-history.schema.v*.json` described
`chain_backend` as "the execution engine running the chain" and documented its
value for `metal-a-chain` as `pulsevm`. `scripts/gen-anchor-receipt.sh` wrote
that literal unconditionally, and `scripts/append-anchor-history.sh` carried it
as its fallback default. Both now write `antelope`, and the field is described
as the **protocol family observed serving the inscribing transaction**.

### Why

PulseVM is an execution engine announced for Metal A-chain, not the stack
observed serving it. The receipt generator resolves every transaction through
Antelope/EOSIO history interfaces (Hyperion `/v2/history/get_actions`, then
`/v1/history/get_transaction`) and its gates 3–4 assert the Antelope action
model (`eosio.token::transfer` authorized by `actor@permission`). It reads no
engine identifier at all — it never calls `/v1/chain/get_info`. So `antelope`
is the strongest label the pipeline can actually support, and `pulsevm` was a
forward-looking label published as present-tense fact, contrary to the public
claims standard in `docs/CONSTITUTION.md`.

Family and engine are different axes. A later engine change does **not** by
itself make `antelope` false: it stays true for as long as the two gates keep
passing on Antelope-shaped actions. `scripts/gen-anchor-receipt.sh` carries a
`WHEN TO CHANGE THIS` note defining the change condition in terms the script
can evaluate, plus the list of sites to update together.

### Compatibility

**No schema constraint changed.** `chain_backend` is `{"type": "string"}` with
no enum in all four schemas, before and after; the edits are `description`
text plus one `x-revision-history` entry and an `x-baseline-revision` bump in
each v1 schema. Verified by validating a document carrying
`chain_backend: "pulsevm"` against the revised `anchor-receipt.schema.v1.json`,
`anchor-receipt.schema.v2.json` and `anchor-history.schema.v1.json` — all three
still pass, so `x-stability: additive-only-within-v1` holds and every
previously valid document remains valid.

Already-published records are **not** rewritten and keep `pulsevm`: the two
lines of `/api/anchor-history.jsonl` (the cycle 3 anchor of 2026-07-04 and the
cycle 4 anchor of 2026-08-04) are append-only, and
`api/archive/anchor-receipt-<tx_id>.json` is content-addressed. The first
receipt carrying the corrected value is the cycle 5 anchor. Note the resulting
asymmetry: regenerating a receipt from one of those older transactions after
this change yields `antelope` in the archive while the corresponding ledger
line keeps `pulsevm`; both schemas say so explicitly.

Separately, the loose pairing `Metal A-chain (PulseVM / XPRNetwork)` is
replaced everywhere by `Metal A-chain (an Antelope/EOSIO-family chain, reached
at XPR Network endpoints)`. The intermediate wording `= XPR Network` was
rejected: it asserts an identity that `public/about-metal/` contradicts, where
the two are contrasted as Layer-0 and Layer-1.

One instance remains in `docs/CONSTITUTION.md` §3.4 (the broadcast definition),
which under §9 only the operator may amend — "AI assistance MAY draft proposed
amendments but MAY NOT enact them." A drafted amendment has been prepared for
the operator; this repository is unchanged there until the operator enacts it.

### What changed

| Surface | Change |
| --- | --- |
| `scripts/gen-anchor-receipt.sh` | composed literal `pulsevm` → `antelope`; provenance + `WHEN TO CHANGE THIS` note |
| `scripts/append-anchor-history.sh` | fallback default `// "pulsevm"` → `// "antelope"` |
| `public/api/anchor-receipt.schema.v1.json` | `chain` + `chain_backend` + top-level descriptions (no constraint change); `x-revision-history` entry |
| `public/api/anchor-receipt.schema.v2.json` | `chain_backend` description added |
| `public/api/anchor-history.schema.v1.json` | `chain_backend` description; `x-revision-history` entry |
| `public/api/anchor-history.schema.v2.json` | `chain_backend` description added |
| `public/api/anchor-receipt.example.json`, `.v2.example.json`, `.phase-beta.example.json` | example `chain_backend` value |
| `public/api/anchor-history.example.jsonl` | example `chain_backend` value (all three lines) |
| `public/verify/index.html` (en + ja) | chain identification; re-verification note moved out of the parenthetical |
| `public/selection-evidence/index.html` (en + ja) | chain identification |
| `docs/MERKLE_DAG_SPEC.md`, `docs/IDENTITY_VERIFICATION.md`, `docs/OPERATOR_IDENTITY_SETUP.md` | chain identification |
| `tests/gen-anchor-receipt/test-r13-r18-schema-archive.sh` | pins the composed value; pins `chain_backend` across all four published examples |
| `tests/append-anchor-history/test-append-anchor-history.sh` | pins the mirrored value and the fallback default |

The value was a hardcoded literal that nothing derived at runtime and no test
asserted on, which is why it survived from `ac2ef0c` (2026-06-23) unnoticed.
The regression tests above close that specific gap.

## 2026-07-06 — Retire cycles-history.json + cycles_history_url (design-stocktake #1: single-DAG completion)

### Summary

The 2-branch DAG snapshot `/api/cycles-history.json` and identity.json's
`cycles_history_url` pointer are removed. `gen-identity.sh` no longer computes
the 2-branch `dag_root_hash` nor writes cycles-history.json; it retains only the
`identity-history.jsonl` bootstrap and the `FY_EXPECT_CYCLE` ordering guard.
`gen-anchor-source.sh` no longer hashes cycles-history.json into
`artifacts_branch`, and `/api/cycles-history.schema.v1.json` + its example are
retired.

### Why

This completes the collapse begun in the entry below (retiring identity.json's
own `dag_root_hash`). cycles-history.json was the *published snapshot* of that
same retired 2-branch root; leaving it in place kept two competing DAG
namespaces alive across the generation pipeline and every doc/example pointing
at it. The single authoritative root is now
`anchor-source.json.dag_root_computed` (3-branch over identity / observations /
artifacts, memo `fya<S>c<N>:`), surfaced to verifiers via `anchor-receipt.json`.
Verifier cross-references that pointed at cycles-history.json now point at
anchor-source.json.

### Compatibility

No live consumer read *data* from cycles-history.json — the references were a
published-artifact hash entry (`gen-anchor-source.sh` `API_FILES`), a
cross-reference URL (`gen-evidence.sh`), and operator git-add / doc
instructions, all repointed or removed. Historical Phase-α snapshots and
on-chain receipts that recorded cycles-history.json remain valid as dated
records.

## 2026-07-06 — Retire `dag_root_hash` from identity.json (design-stocktake #1: DAG-root collapse)

### Summary

`identity.json` stops advertising its own `dag_root_hash`. The field is
retained in the schema as **optional / RETIRED** (for backward-compatibility
with earlier Phase-α snapshots that still carry it), and `gen-identity.sh` no
longer emits it.

### Why

The pre-v2 model treated identity.json's 2-branch root
`SHA-256(raw(identity_branch_root) || raw(cycles_branch_root))` as the value
anchored on-chain via memo `fyid1:<dag_root_hash>`. After the v2 migration this
became **false**: the value actually inscribed on Metal A-chain is
`anchor-receipt.json.dag_root_hash` (= `anchor-source.json.dag_root_computed`,
a 3-branch DAG over identity/observations/artifacts, memo `fya<S>c<N>:`).
identity.json was therefore publishing a **second root that appears nowhere
on-chain**, breaking the anchor's one job — a verifier reading identity.json's
`dag_root_hash` and searching for it on-chain would never find it. This is
trouble #1/#3 of the 2026-07-04 design stock-take.

### What changed

- `scripts/operator-local/gen-identity.sh`: removed the `dag_root_hash` field
  from the identity.json object; removed the misleading `anchor memo:
  fyid1:<dag>` console line (gen-identity does not produce the v2 memo).
  The 2-branch root is still computed and written to
  `cycles-history.json.dag_root_hash` (an un-advertised cycle summary).
- `public/api/identity.schema.v1.json`: `dag_root_hash` description rewritten to
  RETIRED; `artifact_root` and `cycles_history_url` descriptions corrected to
  stop asserting the 2-branch root is the on-chain value.
- `public/api/identity.example.json`: `dag_root_hash` removed; `_comment` updated.
- `scripts/operator-local/test-gen-identity.sh`: asserts `dag_root_hash` is
  **absent** from identity.json and that cycles-history.json still carries a
  64-hex 2-branch summary.

### Verification path (unchanged intent, now unambiguous)

A verifier reaches the on-chain root via `anchor_receipt_url` /
`audit.anchor_receipt` → `anchor-receipt.json.dag_root_hash` → the A-chain tx.
No competing root is advertised on identity.json.

### Transition note

The live signed `identity.json` still carries the old field until the operator
next runs `gen-identity.sh` (it cannot be edited without re-signing). Schema
`additionalProperties: true` + the retained optional property keep both the
current (field-present) and future (field-absent) snapshots valid. Removing the
old anchored value from identity.json's bytes will shift the next
`dag_root_computed` by one (identity.json is a hashed leaf of the artifacts
branch) — a one-time, self-consistent change, to land before the cycle-4 anchor.

## 2026-06-22 — Phase 5 pre-execution doc + .gitignore fixes (audit GAP-1 + GAP-3)

### Summary

Three small pre-Phase-5 fixes, triggered by an independent audit review
of the Phase 5 execution plan:

1. **GAP-1 (medium)**: `scripts/operator-local/gen-identity.sh` post-run
   "Next steps" message (lines 594-595) was inconsistent with the
   actual five files the script produces. The next-steps text listed
   only three (`identity.json`, `identity.json.sig`,
   `operator-identity.pub`) and silently omitted
   `cycles-history.json` + `identity-history.jsonl`. If an operator
   followed the on-screen guidance verbatim, the omitted two files
   would not be staged, and Phase α `post-anchor-event.sh` would 404
   on its `cycles-history.json` fetch. The HOLD reminder block at
   lines 599-602 had the same gap. Both blocks updated to list five
   files explicitly.

2. **GAP-1 (medium, cont.)**: `docs/PHASE5_CHECKLIST.md` Section E4
   carried the same 3-file `git add` command. Updated to five files
   with an inline comment explaining that the extra two are required
   by Phase α (deploy ownership matrix + verifier branch-root
   recompute).

3. **GAP-3 (medium)**: `.gitignore` claimed (via the Phase 5 audit
   report §4.5) to protect the operator identity ed25519 private key
   from accidental commit "via extension blocks", but the actual
   `.gitignore` patterns are `*.key` / `*.pem` / etc. — the operator
   identity file
   (`~/.ssh/freedom-yield-operator-identity`, no extension) would not
   match. The real protection is path-based (key lives outside the
   repo at `~/.ssh/`). Added explicit `.gitignore` patterns for
   `freedom-yield-operator-identity` and
   `freedom-yield-operator-identity.pub` as a defense-in-depth safety
   net against operator copy-paste error. The `.pub` published to the
   web is renamed to `public/.well-known/operator-identity.pub` during
   copy, so it does not match the newly-added patterns.

### What changed

| File | Change |
| --- | --- |
| `.gitignore` | added explicit `freedom-yield-operator-identity` + `.pub` patterns |
| `scripts/operator-local/gen-identity.sh` | Next-steps message (line 594) + HOLD reminder (line 599) updated to list 5 files |
| `docs/PHASE5_CHECKLIST.md` | Section E4 `git add` extended to 5 files with rationale comment |

### What did NOT change

- No schema constraint changed
- No script behaviour changed (= the 5-file output already happened; only the on-screen guidance text changed)
- No on-chain action taken
- No operator key material involved

### Migration impact

None. These are pre-Phase-5 doc + .gitignore hardening; no live
artifact references any of the changed text.

## 2026-06-22 — Production account names confirmed: operator `<anchor-account>` + sink `<anchor-sink>`

### Summary

Two related renames were applied in one revision:

1. **Operator XPR account**: in-repo references renamed from
   `freedomyield` to `<anchor-account>`. The operator decided the
   production account name during the Phase α mainnet rollout
   (2026-06-22); the previous identifier `freedomyield` was held by
   an unrelated project.
2. **Sink account name** (Phase α `eosio.token::transfer` `to`):
   placeholder `fyldsink` reconciled to the confirmed mainnet sink
   `<anchor-sink>` (testnet rehearsal sink remains `<rehearsal-anchor-sink>`).
   Operator judgment #1 (sink name choice) is now resolved; the
   `_comment` in `anchor-receipt.example.json` no longer describes
   the sink as "candidate under operator judgment."

**No schema constraint changed** — `anchor-receipt.schema.v1.json`
`actor` / `from` / `to` fields had already been generalized to the
XPR account name pattern (`^[a-z1-5.]{1,12}$`) by the audit-C/F-E2
revision, so all forms (old `freedomyield`/`fyldsink`, new
`<anchor-account>`/`<anchor-sink>`) validate. This entry is recorded for
traceability only.

### What changed

| Surface | Change |
| --- | --- |
| `public/api/anchor-receipt.schema.v1.json` | descriptions updated (no constraint change) |
| `public/api/anchor-receipt.example.json` | example `from`/`actor` values + `to` value + `_comment` rewritten to drop "candidate" language |
| `public/api/anchor-receipt.phase-beta.example.json` | example `account`/`actor` values |
| `public/selection-evidence/index.html` (en + ja) | permission reference text |
| `scripts/sign-anchor-event.sh` | header comments only (code already reads xpr-account config) |
| `scripts/operator-local/contract/freedomyield-anchor.spec.md` | **file renamed** → `<anchor-account>-anchor.spec.md`; Phase β contract namespace `freedomyield::inscribe` → `<anchor-account>::inscribe` |
| `tests/post-anchor-event/fixtures/stub-signer.sh` | test fixture `actor` + `to` values |
| `tests/sign-anchor-event/test-xpr-account-config.sh` | test case names + assertion strings + sink config |
| `tests/sign-anchor-event/test-block-time-failclosed.sh` | comment + sink config |
| `tests/sign-anchor-event/test-quantity-config.sh` | sink config |
| `docs/PHASE_ALPHA_TESTNET_DRY_RUN.md` | narrative + example commands |
| `docs/PHASE_ALPHA_AUDIT_HANDOFF.md` | narrative (sink: "pending" → "confirmed") |
| `docs/MERKLE_DAG_SPEC.md` | narrative |
| `docs/IDENTITY_VERIFICATION.md` | narrative + verification table |
| `docs/OPERATOR_IDENTITY_SETUP.md` | narrative + example commands + account-tree diagram |

### What did NOT change

- Brand name `Freedom Yield` (UI / copyright lines)
- Domain `freedom-yield.com` / `metal.freedom-yield.com`
- GitHub org `freedomyield` and repository path
  `freedomyield/metal.freedom-yield.com`
- Schema constraints (pattern `^[a-z1-5.]{1,12}$` accepted both
  `freedomyield` and `<anchor-account>`)
- Schema `$id`, `schema_version`, `x-stability`,
  `x-baseline-revision`
- `anchor.inscribe_action.permission.permission` const value
  `"anchor"` (the permission name on the account remains `anchor`)

### Migration impact for evaluators

None at the data layer. Any anchor receipt or identity manifest
parser that pinned `actor == "freedomyield"` or `to == "fyldsink"`
(off-schema) needs to update its expected values to `<anchor-account>`
and `<anchor-sink>` respectively. The schema-conformant path (pattern
check) was unaffected.

### Rationale

XPR account names on Metal A-chain mainnet are operator choices and
are publicly visible on every anchor inscription. Both names are now
the production reality (operator-controlled `<anchor-account>` and
receive-only sink `<anchor-sink>`, both created 2026-06-22). The in-repo
design documents are aligned to reflect that production reality;
the placeholder language ("candidate", "pending") that was
appropriate during pre-rollout design is now retired.

## 2026-06-21 — Phase α additive: Merkle DAG anchor fields

### Summary

Three additive properties were added to `/api/identity.schema.v1.json`,
and three new sibling schemas were published, to support the Phase α
A-chain Merkle DAG anchor specified in `docs/MERKLE_DAG_SPEC.md`. No
fields were removed; no `required` list was changed; the `$id`,
`schema_version` `const`, `x-stability`, and `x-baseline-revision`
values are unchanged. The revision is **additive within v1**.

### What changed in /api/identity.schema.v1.json

| Property | Type | Status |
| --- | --- | --- |
| `dag_root_hash` | 64-hex pattern | added (additive, optional) |
| `cycles_history_url` | URI | added (additive, optional) |
| `anchor_receipt_url` | URI | added (additive, optional) |

The `artifact_root` field's description was expanded with a note
clarifying that `artifact_root` and `dag_root_hash` coexist within
v1 and commit to different evidentiary corpora (current-set vs
cumulative-DAG). No type, pattern, or semantics of `artifact_root`
itself was changed.

`x-issued-at` was advanced to `2026-06-21T00:00:00Z`. The
`x-baseline-revision` value remained `"2026-06-20-pre-production-correction"`
because additive field additions do not introduce a new baseline; the
2026-06-21 revision continues to honor the additive-only stability
contract established by the prior baseline.

### What changed in /api/cycle-history.schema.v1.json

Two additive optional properties were added:

| Property | Type | Status |
| --- | --- | --- |
| `signed_by_key_seq` | integer ≥ 1 | added (additive, optional) |
| `signed_by_pubkey_fingerprint` | `^SHA256:[A-Za-z0-9+/=]+$` | added (additive, optional) |

These fields bind each cycle leaf to the operator-identity key
authoritative at the cycle's `start_iso`. The schema `description`
was extended to reference `docs/MERKLE_DAG_SPEC.md §2.2`.
`x-issued-at` was advanced to `2026-06-21T00:00:00Z`. The
`required` list was not changed; operators SHOULD include these
fields for `cycle_n >= 3` (= first cycle after Phase α activation),
but the schema tolerates their absence on earlier cycle leaves.

### New sibling schemas published

| Schema | Purpose |
| --- | --- |
| `/api/anchor-receipt.schema.v1.json` | A-chain inscription receipt. Republishes the most recent A-chain transaction anchoring a `dag_root_hash`, including `tx_id`, `block_num`, `block_time`, `explorer_url`, and the structured `inscribe_action` (account / name / from / to / quantity / memo / permission). Discriminator `anchor.method` distinguishes Phase α (`phase_alpha_token_transfer`) from Phase β (`phase_beta_sc_inscribe`). || `/api/identity-history.schema.v1.json` | Per-line schema for `/api/identity-history.jsonl`. Each line represents one operator-identity ed25519 key entry, keyed by monotone `key_seq`. Append-only within v1; serves as the leaf source for the identity branch of the DAG. |

All three new schemas declare `x-stability: "additive-only-within-v1"`,
`x-issued-at: "2026-06-21T00:00:00Z"`, and
`x-baseline-revision: "2026-06-21-phase-alpha-initial"`.

### Anchor mechanism note (BLOCK-1 awareness)

The Phase α `anchor.inscribe_action.to` field is required to be
distinct from `from` because XPRNetwork's `eosio.token::transfer`
rejects self-transfer at the contract level
(`check( from != to, "cannot transfer to self" )`,
`eosio.token.cpp` line 99). The schema is shape-stable regardless of
which specific sink account the operator chooses; the schema's
`to` field is constrained only by the XPR account-name pattern
(`^[a-z1-5.]{1,12}$`). The example file uses a placeholder sink
name; the production receipt will substitute the operator-selected
sink account at first inscription.

### Why this is additive, not a v2 bump

- All new properties are optional; documents valid against the prior
  schema remain valid against this revision.
- No existing field's type, pattern, enum, or `const` was narrowed.
- `required` was not extended.
- The three sibling schemas are at new `$id` URLs; they do not affect
  the binding of `/api/identity.schema.v1.json`.

### IC-3 incorporation (anchor-receipt Phase β shape, same-day extension)

After the initial publication of `anchor-receipt.schema.v1.json`, the
IC-3 deliverable from the on-chain track (= `scripts/operator-local/contract/<anchor-account>-anchor.spec.md`
§8 ABI fragment, lives on `phase-alpha-onchain`) landed. The
anchor-receipt schema was extended in-place (same baseline revision,
no x-issued-at change) with:

- New optional properties in `anchor.inscribe_action`:
  - `data` — six-field structured payload for Phase β
    (`cycle_id`, `event_type`, `root_hash`, `prev_root`,
    `leaf_hash`, `payload`), each constrained per the contract
    spec.
  - `authorization` — Antelope action.authorization array of
    `{actor, permission}` pairs (Phase β uses
    `authorization[0] = {actor: '<anchor-account>', permission: 'anchor'}`).
- Method-discriminated `if/then/else` blocks at the `anchor` object
  level that re-add the Phase α required list
  (`from`/`to`/`quantity`/`memo`/`permission`) when
  `method == "phase_alpha_token_transfer"` and add the Phase β
  required list (`data`/`authorization`) when
  `method == "phase_beta_sc_inscribe"`. The unconditional
  `inscribe_action.required` was relaxed from seven fields to two
  (`account`, `name`) so that the discriminator dispatch can apply
  the correct, non-overlapping requirements per method without a
  single document needing to satisfy both shapes.
- Existing Phase α documents continue to validate: the
  `phase_alpha_token_transfer` arm of the if/then/else re-imposes
  the same seven required fields the previous schema imposed
  unconditionally.
- Phase β documents now validate (= newly admissible), demonstrating
  the additive expansion.
- A new sibling example file `public/api/anchor-receipt.phase-beta.example.json`
  was added to document the Phase β shape concretely; the original
  `anchor-receipt.example.json` continues to demonstrate the
  Phase α shape.

Negative-test confirmation: a document with `method = phase_alpha_token_transfer`
but missing `from` is correctly rejected by the dispatched
requirement (verified at commit time).

### Related (this revision)

- `docs/MERKLE_DAG_SPEC.md` — canonical spec for the two-branch
  Merkle DAG, leaf canonical encoding, tree construction, and
  A-chain memo binding (`fyid1:<dag_root_hash>`).
- `scripts/operator-local/contract/<anchor-account>-anchor.spec.md`
  (lives on `phase-alpha-onchain` branch as of 2026-06-21) —
  Phase β `<anchor-account>::inscribe` action specification whose §8
  ABI fragment is the source for the `anchor.inscribe_action.data`
  structure in the IC-3 extension above.
- `project_merkle_dag_identity_anchor_design` memory — Phase α / β
  design memo (operator-side).
- `project_phase_alpha_coordination_log` memory — Phase α
  cross-Claude coordination state.

## 2026-06-20 — schema v1 pre-production correction

### Summary

The `chain_anchor` block was removed from
`/api/identity.schema.v1.json` and `/api/identity.example.json`. The
identity v1 model is now an **operator-signed artifact snapshot
WITHOUT a P-Chain anchor**.

This revision is treated as a **pre-production correction**: the
runtime `/api/identity.json` was never published prior to this
revision, so the schema's content at the URL had not yet been bound
to any operator-tracked external consumer. The
`x-baseline-revision: "2026-06-20-pre-production-correction"`
metadata field on the schema marks this revision as the start point
for the `additive-only-within-v1` stability policy. Changes within v1
from this revision onward will be additive only.

The `x-baseline-revision` value is uniquely defined by this changelog
entry. Future revisions within v1 will, if they introduce a new
baseline, use distinct `x-baseline-revision` values mapped 1-to-1 to
their corresponding changelog entries.

### Why

The original v1 model was designed around a four-layer scheme whose
top layer was a `chain_anchor` populated from a P-Chain
`AddPermissionlessValidatorTx` memo at each renewal cycle. Read-only
verification of `MetalBlockchain/metalgo` source showed this is **not
possible on the current mainnet**:

- `vms/components/avax/base_tx.go` `VerifyMemoFieldLength` rejects
  any non-empty memo when Durango is active
  (`len(memo) != 0 -> ErrMemoTooLarge`).
- `vms/platformvm/txs/executor/staker_tx_verification.go`
  `verifyAddPermissionlessValidatorTx` applies this gate with the
  dynamic `isDurangoActive` flag.
- `upgrade/upgrade.go` sets Metal mainnet Durango activation to
  `2024-05-06 08:00:00 UTC` — already in effect.

Cycle 1 (committed 2026-05-19) and cycle 2 (committed 2026-06-04)
AddValidator transactions were submitted with empty memo fields as
required by the current protocol rules.

### What changed

| Surface | Change |
| --- | --- |
| `/api/identity.schema.v1.json` `chain_anchor` block (was at L148-162) | Removed. The block carried `chain`, `tx_type`, `tx_id`, `memo_prefix`, `explorer_url`. It was never listed in `required`. The top-level `additionalProperties: true` means a document still carrying `chain_anchor` continues to validate against the revised schema; the field is no longer documented as a declared property. |
| `/api/identity.schema.v1.json` `description` | Updated to describe the model as an operator-signed artifact snapshot without P-Chain anchor, to point at this changelog, and to note that the companion `/api/identity.example.json` is a synthetic schema example. |
| `/api/identity.schema.v1.json` `artifact_manifest.description` | "Merkle DAG hub" rephrased to "Merkle-rooted artifact manifest". The structure is a Merkle-rooted manifest, not a general Merkle DAG; the prior wording was inaccurate. |
| `/api/identity.schema.v1.json` `x-issued-at` | Updated to `2026-06-20T00:00:00Z`. |
| `/api/identity.schema.v1.json` `x-baseline-revision` | New metadata field set to `"2026-06-20-pre-production-correction"`. Marks the start point for the `additive-only-within-v1` policy. |
| `/api/identity.example.json` `chain_anchor` block | Removed. |
| `/api/identity.example.json` `_comment` | Rewritten to make explicit that the file is a synthetic schema example, not a production snapshot. All sha256, fingerprint, and timestamp values shown in the example are intentional placeholders. |
| `scripts/operator-local/gen-identity.sh` | `chain_anchor` JSON composition, `--argjson chain_anchor` invocation, the field on the output object, and the trailing display branch were removed. `CHAIN_ANCHOR_TX_ID` and `CHAIN_ANCHOR_EXPLORER` env vars are no longer documented or consumed. If either env is set, the script prints an ERROR line to stderr listing the retired variables and an `unset` hint, and exits non-zero before any output is produced. See "Retired env handling" below. |
| `scripts/operator-local/test-gen-identity.sh` | Assertions added: output identity.json must not contain `chain_anchor`; setting retired env must produce ERROR exit and no output file. Pre-commit schema validations were redirected from the live URL to the local revised schema. AJV compile + example validate + synthetic output validate are mandatory (pinned `ajv-cli@5.0.0` + `ajv-formats@3.0.1` via npx; pre-flight checked). |

### What did NOT change

- `$id` (still `https://metal.freedom-yield.com/api/identity.schema.v1.json`).
- `schema_version` (still `const: 1`).
- `required` field list (unchanged 13 entries; `chain_anchor` was never `required`).
- `additionalProperties: true` at the top level (unchanged).
- `artifact_manifest` and `artifact_root` field semantics. The Merkle
  root computation is unchanged: leaves are each entry.sha256,
  ordered alphabetically by key, odd counts duplicate the last leaf,
  parents are SHA-256 over raw-byte concatenation of children,
  hex-encoded at the root.
- All other identity manifest fields (operator key fingerprint,
  verification block, iat / exp / revoked block, brand, network,
  node_id, generated_at).
- The `x-stability: "additive-only-within-v1"` value. The semantics
  are scoped to revisions on or after the
  `x-baseline-revision: "2026-06-20-pre-production-correction"` date
  marker.

### Pre-production correction framing

Prior to 2026-06-20 the `/api/identity.schema.v1.json` URL served
content that documented a `chain_anchor` block intended for a P-Chain
memo embed. That intent was incompatible with current protocol rules.
The runtime `/api/identity.json` was never published during that
pre-correction window. Within this repository, the prior content is
treated as a pre-production draft. This revision establishes the v1
initial production contract; the `additive-only-within-v1` policy
applies from the `x-baseline-revision` date forward.

The operator does not know of any integration pinned to the prior
shape and does not know of any production consumer. The schema URL
is publicly reachable, and an external automated reviewer may have
fetched it; whether any such reviewer pinned to the prior
`chain_anchor` block is not knowable from the operator side.

A previously produced document containing `chain_anchor` would still
validate against the revised schema because the top-level schema
permits additional properties (`additionalProperties: true` at the
top level). A consumer that pinned the **prior schema document
bytes** is holding a different historical schema document and should
use that pinned digest, or the corresponding repository commit, as
the authority for that historical interpretation. The schema URL
itself reflects the currently declared canonical shape.

### Why v1 was revised in place rather than bumping to v2

- The runtime `/api/identity.json` was never published; no
  consumer-side migration path was needed.
- `chain_anchor` was not in `required`. Removing an optional,
  unused field is not a validation-breaking change for any document
  ever produced under v1.
- A new schema URL (`v2.json`) would have implied a meaningful
  semantic transition; this revision is a pre-production correction,
  not a new semantic. Bumping to v2 would also have required
  maintaining two schema endpoints with a deprecation timeline.

### Retired env handling

`scripts/operator-local/gen-identity.sh` previously consumed two
environment variables that controlled the `chain_anchor` block:
`CHAIN_ANCHOR_TX_ID` and `CHAIN_ANCHOR_EXPLORER`. Both are retired
as of this revision.

The script now prints an ERROR and exits non-zero (exit code 6)
before any output is produced if either retired variable is set in
the environment. This was chosen over a silent ignore or a stderr
warning because the script is intended for manual operator
execution; if a retired variable is set, the operator's mental model
still expects an anchored output, and producing a non-anchored
output without halting risks the operator publishing a manifest
under a misperceived shape. The ERROR message includes an
`unset CHAIN_ANCHOR_TX_ID CHAIN_ANCHOR_EXPLORER` hint so the
operator can clear the environment and re-run.

## Schema URL stability and immutability

The schema URL
`https://metal.freedom-yield.com/api/identity.schema.v1.json` is a
**stable discovery endpoint**. An automated reviewer can fetch this
URL to retrieve the currently declared canonical shape.

The URL is **not** an immutability guarantee. Content at this URL
may be revised within `schema_version: 1` (additive field
additions, description corrections, stability-metadata updates)
from the `x-baseline-revision` date forward. All such revisions are
recorded in this changelog.

A consumer that requires **immutable schema semantics** (for
example, a long-term audit baseline that needs to verify against
the exact schema document the operator declared at a known point in
time) SHOULD pin one or both of:

- the SHA-256 of the schema document bytes as fetched at a known
  time, and / or
- the specific repository commit SHA at
  `github.com/freedomyield/metal.freedom-yield.com` where the
  schema content was authored.

A consumer that only needs the currently declared canonical shape
MAY rely on the URL alone.

A future breaking change will use a new major-version schema URL.
Retention and deprecation policy for superseded schema versions
will be documented when such a version is introduced.

### Note on changelog retention

This changelog and the repository history are recorded in the
public Git repository and in each clone of it. Durability against
single-host loss improves with independent clones or mirrors.
Repository history is not an external timestamp service and is not
equivalent to an append-only public log: repository owners retain
the technical ability to rewrite or delete history. Consumers that
need a timestamped immutable record SHOULD combine the
repository-based design history with an external mechanism of
their own choosing.

## Future anchor model

If a chain anchor or external timestamp is introduced later, the
following constraints apply:

- The retired `chain_anchor` single-object field name will not be
  reintroduced.
- The future anchor will be a new versioned structure designed in
  its own audit cycle. Its concrete fields and shape are
  intentionally not fixed in advance of that audit.
- The future anchor design must not create a circular reference
  with the snapshot it anchors. The signed snapshot is content-
  addressed by its document SHA-256; an anchor that requires
  inserting its own reference back into the snapshot before signing
  is excluded by design.

Whether to introduce a chain anchor at all, and which mechanism to
use, is an open design question. Candidate mechanisms under
independent read-only review include but are not limited to:

- XPR Network transfer memo or a dedicated XPR contract action
- Metal C-Chain self-transaction calldata
- OpenTimestamps Bitcoin proof
- Sigstore Rekor transparency log entry
- Signed Git tag

None of these has been selected. Each mechanism has its own audit,
operational, and verification trade-offs that will be evaluated
before any introduction.

The v1 signed-snapshot model is independently verifiable without an
external anchor: an evaluator who fetches `/api/identity.json` and
its detached signature, plus the operator pubkey at
`/.well-known/operator-identity.pub`, can verify the snapshot via
`ssh-keygen -Y verify` against the operator-declared pubkey. The
snapshot does not provide an independently anchored existence-time
proof; whether to add one is an open extension under separate
review.

## Related

- `docs/IDENTITY_VERIFICATION.md` — verifier-side procedure.
- `docs/OPERATOR_IDENTITY_SETUP.md` — operator-side runbook.
- `docs/PHASE5_CHECKLIST.md` — Phase 5 (signed-manifest publish)
  execution checklist.
- Constitution §3.3 (key separation): the operator identity ed25519
  key is distinct from validator staking and BLS signing keys and
  is unaffected by this revision.
