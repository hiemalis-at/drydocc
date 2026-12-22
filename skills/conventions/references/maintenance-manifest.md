# Node Maintenance Manifest Convention

## Path

The maintenance posture is declared in two layers, merged at read time —
the same shape `backup-targets.yaml` uses, and for the same reason:

- **`nodes/maintenance.yaml`** — the fork-wide posture. This is the standard
  every node in the infrastructure is held to. Lives under `nodes/` (not the
  repo root) so the generic layer stays framework-only:
  a fork's own data lives under `nodes/`.
- **`nodes/<node>/maintenance.yaml`** — this node's deviations. Optional; a
  node with no file inherits the fork-wide posture exactly.

Both are authored by `/node-maintenance`'s first-run walkthrough and tuned by
the admin afterwards. Neither holds secret values.

The split is the point. A fork exists so its nodes are held to one bar; a node
exists because it is not identical to its siblings. The fork file carries the
bar, the node file carries the exception, and because an exception is a
*file-level diff* rather than an improvised omission, `/node-maintenance`
reports every deviation on every run. A posture item turned `off` on one box is
a decision somebody can see, not a silence.

## Merge rule

1. Read the fork file. If it doesn't exist, every catalog item defaults to
   `mode: report` — the safe posture, which assesses everything and changes
   nothing unattended.
2. Read the node file if present.
3. For each `posture[]` entry in the node file, match by `id` against the fork
   list:
   - same `id` → the node entry's fields **override** the fork entry's, field
     by field.
   - new `id` → added, provided the `id` is in the catalog (see
     `node-maintenance/references/maintenance-recipes.md` § "The posture
     catalog"). An unknown `id` is a refusal, naming the id and the file it
     came from — it is almost always a typo, and silently ignoring it would
     drop a maintenance outcome the admin believes is covered.
   - a `mode` or `severity` value outside its enum is a refusal naming the
     value and the file, for the same reason.
   - a catalog `id` absent from **both** files → `mode: report`.
   - an `exclude` list is checked against four rules. A breach is a refusal
     naming the file and the rule:
     - **node layer only** — `exclude` in the fork-wide file is refused. An
       exclusion is by definition a deviation from the bar.
     - **per-use-case items only** — the `id` must be one the catalog marks
       per-use-case (`node-maintenance/references/maintenance-recipes.md`
       § "The posture catalog"). On any other item, `exclude` is refused, not
       ignored.
     - **every slug resolves** — each slug must name a use-case doc at
       `nodes/<node>/use-cases/<slug>.md`. A slug found only under
       `_retired/`, or nowhere, is refused with the slug named: it is a typo
       or a stale exemption.
     - **a note is mandatory** — the merged entry must carry a `note`. An
       exemption without a reason is indistinguishable from an oversight.
4. After merging, every `id` with `mode: auto` must also appear in the **node**
   file's `verified_auto` list. If one does not, refuse and name it: an item
   may only run unattended on a node where it has already been watched to
   succeed. See "The promotion gate" below.
5. Record which items came from the node layer — a `mode` or an `exclude`.
   These are the run's reported deviations.

`/node-maintenance` reads this merged view once per run.

## Schema

```yaml
# nodes/maintenance.yaml — the fork-wide layer
schema: 1

# ─── authored by /node-maintenance (first run) and admin tuning; safe to hand-edit ───

schedule: "04:30"             # local time, or a raw OnCalendar= expression
posture:
  - id: container-images-current
    mode: report              # report | auto | off
  - id: os-packages-current
    mode: report
  - id: logs-bounded
    mode: report
  - id: node-facts-fresh
    mode: report
  - id: tls-material-valid
    mode: report
  - id: intrusion-prevention-reviewed
    mode: report
  - id: tailnet-healthy
    mode: report
  - id: data-recoverable
    mode: report
  - id: credentials-within-rotation-window
    mode: report
  - id: resources-within-baseline
    mode: report
  - id: logs-within-baseline
    mode: report
  - id: resource-drain-current
    mode: report
  - id: node-hardening-holds
    mode: report
  - id: access-reviewed
    mode: report
  - id: privileged-files-within-baseline
    mode: report
  - id: persistence-reviewed
    mode: report
  - id: exposure-matches-declaration
    mode: report
  - id: auth-events-reviewed
    mode: report
  - id: file-integrity-verified
    mode: report
  - id: build-toolchain-absent
    mode: report
```

```yaml
# nodes/<node>/maintenance.yaml — this node's layer
node: vps-fra-01
schema: 1

# ─── authored by /node-maintenance (first run) and admin tuning; safe to hand-edit ───

schedule: "05:15"             # overrides the fork-wide time on this node only
posture:
  - id: logs-bounded
    mode: auto                # promoted after one watched interactive success
  - id: tls-material-valid
    mode: off                 # this node terminates no TLS; nothing to check
    note: "edge proxy terminates TLS; this box is upstream-only"
  - id: node-hardening-holds
    severity: gating          # override: hardening drift on this box pages the admin
  - id: data-recoverable
    exclude: [oauth-gateway]  # this use-case only; every other one is still held to the bar
    note: "client registry and signing keys are disposable; loss only forces clients to re-register"

# ─── written by /node-maintenance; do not hand-edit ───

automation_rendered_commit: null
last_maintenance: null
last_maintenance_outcome: null
verified_auto: [logs-bounded]
security_baseline:            # null until the first security-audit run
  recorded: 2026-09-12
  machine_id_hash: "sha256:…"
  suid_sgid: [/usr/bin/passwd, /usr/bin/su, /usr/bin/sudo]
  world_writable: []
  persistence: [timer:logrotate.timer]
  accounts:
    login_shell: [root, doccap]
    authorized_keys: [doccap]
  listeners: []
  integrity_db_hash: "sha256:…"
  rebased:
    file-integrity-verified: 2026-09-12
```

## Field descriptions

### Authored half

- **`node`** — Must equal the containing directory name and `node.yaml:name`.
  Present only in the node layer; the fork-wide file has no `node` key.
- **`schema`** — Integer schema version. Currently always `1`.
- **`schedule`** — When the unattended assessment runs. Either a plain `HH:MM`
  (24h, node-local, rendered into a daily `OnCalendar=*-*-* HH:MM:00`) or a
  literal `OnCalendar=` expression for anything less common. The second form
  is passed through verbatim — `OnCalendar=` is a systemd feature, and systemd
  is the framework's one hard capability requirement, so this is not a
  dialect concern.
- **`posture[]`** — The per-item modes. Order is irrelevant; `id` is the key.
- **`posture[].id`** — A catalog id. The catalog is closed and is defined in
  `node-maintenance/references/maintenance-recipes.md` § "The posture
  catalog" — not here, and not extensible per fork. A new maintenance outcome
  is a change to the skill, because the skill is what knows how to derive and
  verify it.
- **`posture[].mode`** — One of:
  - `report` (default) — assess it, report findings, and offer to act only
    with an admin present. Never acts unattended.
  - `auto` — the unattended timer may execute this item's derived work on
    this node. Gated on `verified_auto`.
  - `off` — skip entirely. The item is still listed in the report as
    deliberately disabled, with its `note` if one is set.
- **`posture[].severity`** — Optional; one of `gating`, `note`. Classifies
  the item's **DRIFT** for unattended notification, independently of its
  `mode`: `gating` means unattended operation of the node depends on this
  outcome, and its drift publishes `admin-attention` (the admin's topic);
  `note` drift publishes `maintenance-drift` (the agent's topic). Absent →
  the item's catalog default, declared in
  `node-maintenance/references/maintenance-recipes.md` § "The posture
  catalog". Either layer may set it; the node layer overrides the fork-wide
  one like any other field. Severity never changes what an item *does* —
  only who hears about its drift.
- **`posture[].note`** — Free text, human-read only. Strongly encouraged
  alongside `off`: a disabled maintenance outcome with no stated reason is
  indistinguishable from an oversight six months later. Mandatory alongside
  `exclude`.
- **`posture[].exclude`** — Optional, **node layer only**: a list of use-case
  slugs this item does not judge on this node. It is for data or state that is
  disposable by design, e.g. a use-case whose volume only caches what it can
  rebuild. Each listed slug leaves the item's per-use-case scope entirely, and
  every one of its findings goes with it. The item still runs, and still fires,
  for every other use-case. Only items the posture catalog marks per-use-case
  accept it. The merge rule above lists the refusals. Because it lives in the
  node layer, every run reports it as a deviation, together with its note.
  Narrower than `off`, which silences the item for the whole node.

### Skill-written half

Present only in the node layer. `/node-maintenance` owns these; hand-editing
them makes the node lie about itself.

- **`automation_rendered_commit`** — Short SHA of the manifest state the
  on-node service and timer were last rendered from. When the merged manifest
  no longer matches this, the live automation is stale and the next run
  re-renders it — as it is when either the maintenance sweep script's or the
  telemetry sampler script's `# drydocc-contract:` marker differs from the
  render contract's current version. Same mechanism as the backup manifest's
  field of the same name.
- **`last_maintenance`** — ISO-8601 UTC timestamp of the most recent
  *journaled* run (interactive, or an unattended run caught up from the run
  log). `null` until the first run completes.
- **`last_maintenance_outcome`** — `success`, `partial`, or `failed`, matching
  the journal entry's `outcome`. `partial` is the normal result when one
  posture item failed and the rest completed.
- **`verified_auto`** — The ids proven on this node: each has completed
  successfully at least once in an **interactive** run here. Append-only in
  practice; `/node-maintenance` adds an id after a watched success and never
  removes one on its own. Removing an id by hand is how an admin revokes
  unattended permission.
- **`security_baseline`** — What the security-audit items compare against:
  this node's own last accepted state, never an expected count for a kind of
  system. `null` until the first run records it. Box-bound: it describes one
  machine, so a runbook bundle resets it (`references/runbook-bundle.md`).
  Holds paths, identifiers, account names and digests, never a command
  line, a key or a password hash. Each list is sorted, so a diff reads
  cleanly.
  - **`recorded`** — ISO date the baseline was first recorded.
  - **`machine_id_hash`** — `node.yaml:identity.machine_id_hash` at that time.
    A different value on a later run means the box was replaced, and the
    baseline is recorded afresh.
  - **`suid_sgid`**, **`world_writable`** — absolute paths
    (`privileged-files-within-baseline`).
  - **`persistence`** — scheduled-job identifiers in the form the recipe
    defines (`timer:<unit>`, `user-timer:<unit>`, `cron-file:<path>`,
    `crontab:<account>:sha256:<digest>`, `at:<account>:sha256:<digest>`).
    Framework-owned `drydocc-*` units are exempt by name and never listed.
  - **`accounts.login_shell`**, **`accounts.authorized_keys`** — account names
    (`access-reviewed`).
  - **`listeners`** — `<proto>:<addr>:<port>` entries the admin accepted
    beyond what the declarations explain (`exposure-matches-declaration`).
  - **`integrity_db_hash`** — `sha256:` of the integrity database as last
    initialised or re-based. It mirrors the journal entry that recorded it,
    and `file-integrity-verified` checks the two agree before trusting the
    database.
  - **`rebased.<id>`** — ISO date of each item's last accepted re-base.

  Policy for these items lives in `posture[]` like any other item: `off`
  with a `note` is how a node that builds software opts out of
  `build-toolchain-absent`. The baselines themselves are only ever written
  by `/node-maintenance`, on a first run or an accepted re-base.

## The promotion gate

`mode: auto` is only legal for an id already in `verified_auto`, and only the
node layer can contain `verified_auto`. The fork-wide file therefore **cannot**
turn anything on unattended across the fleet — it can express the intent by
setting `auto`, but each node still refuses until that specific box has watched
the item succeed once.

This is deliberate. A maintenance outcome derives different concrete work on
every node; "it worked on the other box" is not evidence about this one. The
gate converts unattended execution from a policy decision into an observed
fact.

The consequence worth stating plainly: a fresh node runs assess-only until an
admin has sat through an interactive run with it, no matter what the fork-wide
posture says.

## Lifecycle

| Event | Effect |
|---|---|
| First `/node-maintenance` on any node in the fork | First-run walkthrough authors `nodes/maintenance.yaml` at the default posture (everything `report`) |
| First `/node-maintenance` on this node | Authors `nodes/<node>/maintenance.yaml` with an empty `posture[]` and the skill-written half nulled |
| First security-audit run on this node | Records `security_baseline` and lists all of it in the report |
| Accepted security re-base (`[s] accept <id>`) | Replaces that item's part of `security_baseline` and stamps `rebased.<id>` |
| Each interactive run | Updates `last_maintenance*`; appends to `verified_auto` on a watched success; re-renders automation and updates `automation_rendered_commit` if the merged manifest changed |
| Each unattended run | Writes to the on-node run log only. The manifest is updated when the next interactive run catches that log up — the node's working copy is not a place unattended jobs commit from |
| `/node-maintenance --setup` | Discards and re-renders the on-node automation, then proceeds as if `automation_rendered_commit` were null. Never edits the authored half |

## References

- Posture catalog and the work each item derives:
  `skills/node-maintenance/references/maintenance-recipes.md`.
- The two-layer merge this file copies:
  `conventions/references/backup-targets.md`.
- Journal entries for maintenance runs: `conventions/references/journal.md`
  (`scope: maintenance`).
