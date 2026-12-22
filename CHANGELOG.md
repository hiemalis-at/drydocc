# Changelog

All notable changes to `drydocc` are recorded here. Each release is one snapshot
of the framework, published to `hiemalis-at/drydocc`. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html). While the major
version is 0, a minor release may change conventions or the command surface.

## [Unreleased]

## [0.8.4] - 2026-12-22

### Commands

- **Telemetry `mem_bytes` now measures non-reclaimable memory, not file cache.**
  `podman stats` `MemUsage` includes reclaimable file-backed page cache (such
  as mapped binary pages), which settles on a different plateau after every
  routine restart and falsely tripped `mem-over-baseline` on healthy
  containers. `/node-maintenance`'s telemetry sampler now reads each
  container's unified cgroup `memory.stat` directly and sums non-reclaimable
  memory (`anon`, `shmem`, `slab_unreclaimable`, `kernel_stack`, `pagetables`,
  `sock`). OOM-proximity trends in `mem-growth` compare the same figure against
  `mem_limit_bytes`. Upgrading an existing sampler moves pre-v3 `.samples`
  files aside so old cgroup-total readings never mix into a fresh baseline.
- **`restart-or-oom` and `mem-growth` now detect quadlet crashes and OOM kills.**
  Quadlet units run `podman run --rm --replace` with systemd restarting the
  unit, so podman's `RestartCount` was always `0` and `OOMKilled` vanished with
  the removed container. `/node-maintenance` now reads automatic-restart and
  OOM-kill events from the user service manager's journal by standard
  `MESSAGE_ID` exact-matched on `USER_UNIT` (manual stops and `consistency:
  stop` backups log neither), reports any declared non-oneshot container whose
  unit is `failed`, `inactive`, or absent, falls back to `podman inspect` only
  for unitless containers (recognised by a missing `.container` quadlet file
  rather than `podman ps` label templates), populates sampler fields 7–8 with
  per-interval journal event counts to repair `mem-growth`'s restart guard,
  and treats an unreadable or empty user journal or missing quadlet discovery
  as a `DRIFT` finding rather than `OK`. Both `maintenance.sh` and
  `telemetry.sh` bump their `# drydocc-contract:` marker to `3`, so existing
  nodes re-render both scripts automatically on their next `/node-maintenance`
  run.

### Guidance and conventions

- `<slug>.audit.yaml` gains an optional `telemetry.baseline.metric_version`
  field (currently `2`; absent baselines read as `1`). Existing baselines
  without it automatically report *"re-baselining since sampler metric
  changed"* and rebuild once from post-upgrade samples instead of raising
  false findings across incompatible metrics.

## [0.8.3] - 2026-12-19

### Commands

- **Nodes get a host swap safety net.** Small cloud images often ship with
  no swap at all, leaving a JVM or a PHP pool next to a database with no OOM
  safety net. `/bootstrap-node` now establishes swap on a swapless box: a
  swap file sized half of RAM, capped at 8 GiB, persisted across reboot,
  with `vm.swappiness = 10` pinned in its own sysctl drop-in — a safety net
  that does not compete with the page cache. Existing swap (including a
  compressed-RAM device) is recorded exactly as found, never resized and
  never doubled with a second carrier. The admin can decline: a deliberate
  opt-out is recorded as `hardening.swap: disabled` with its reason, and a
  filesystem that cannot carry a verified swap file is a stated refusal, not
  a silent skip. `/onboard-node` adopts existing swap the same way, and
  `/rebuild-node` replays swap through bootstrap like every other baseline
  item — the ad-hoc manual journal entries forks wrote for swap are no
  longer needed.
- **Swap drift is detected.** `/node-maintenance`'s `node-hardening-holds`
  item now checks swap too: active, persisted, and matching the recorded
  kind, device, size and swappiness. A swap file dropped from the boot mount
  table, or swappiness reset by a release upgrade, is reported as drift with
  the `/bootstrap-node <node>` invocation that repairs it; a recorded
  opt-out is honored, not reported.
- **`memory_swap_max` warns when the host has no swap.** `/apply-use-case`
  prints an advisory — never a refusal — when a document declares
  `resources.memory_swap_max` on a node recorded without swap, naming the
  containers and pointing at the bootstrap re-run that establishes it.

### Guidance and conventions

- The node profile gains `hardening.swap` (`enabled | disabled | unknown`)
  and a box-bound `swap:` block recording the carrier's kind, device,
  `size_mb`, `swappiness` and whether drydocc provisioned or adopted it.
  Profiles written before this release read the field as `unknown`; the next
  `/bootstrap-node` audit-&-repair run probes and establishes it, so older
  nodes catch up on their own. A `hardware.swap_mb` difference is swap
  drift, not box-replacement evidence — the swap item accounts for it and
  refreshes the value.

## [0.8.2] - 2026-12-19

### Commands

- **SSH lockdown works on servers that print CamelCase config keywords.**
  Current OpenSSH (10.x) prints its effective-config dump's keywords in
  CamelCase (`AuthorizedKeysFile`, `PermitRootLogin`, …) where older releases
  print lowercase. `/bootstrap-node`'s root-key retirement matched only the
  lowercase form, so on such a server it silently left root's
  `authorized_keys` in place while recording the lockdown as done; the
  retirement now matches keywords case-insensitively, and its verification
  re-reads the locations with an independent parse instead of re-using the
  retirement's own, so one broken match can no longer pass both. The sshd
  facts `/onboard-node` and `/node-maintenance` read from the same dump parse
  either case too, and any key the dump did not yield is now reported as
  `unknown` instead of going missing — a failed or partial dump surfaces as
  `unknown`, never as silence.

## [0.8.1] - 2026-12-18

### Commands

- **Nodes record their hardware capacity.** `/bootstrap-node` and
  `/onboard-node` probe the box at OS discovery and write a `hardware:` block
  to `node.yaml`: CPU model, physical cores and logical threads, RAM, swap,
  and whole-disk sizes. Capacity is discovered, never assumed from the distro
  or a VM request; a re-run warns on capacity drift — a box with different
  RAM or core counts is a different box — and a VM whose probe disagrees with
  its provisioned request warns rather than refuses.
- **One resource-drain KPI per node.** `node.yaml:resource_drain` holds a
  single percent — the tightest of the memory, CPU and disk utilization axes
  — with the axes, the binding constraint and each use-case's contribution
  stored beside it. `/create-use-case` projects it from the new declaration's
  resource limits and the node's capacity, and warns loudly when a projection
  exceeds the box — limits are ceilings, not reservations, so overcommit is
  reported, never refused. `/modify-use-case` and `/remove-use-case` refresh
  the projection when demand changes. `/node-maintenance` gains a
  `resource-drain-current` posture item that replaces the estimate with
  observed drain at every sweep, once telemetry baselines exist. A node with
  no `hardware` block reports the estimate as unavailable until a bootstrap
  re-run records capacity.

### Guidance and conventions

- The node profile schema gains the `hardware` and `resource_drain` blocks.
  Both are box-bound: a runbook moved to another machine strips them, and the
  new box re-probes and recomputes.
- The maintenance posture catalog grows to twenty items;
  `resource-drain-current` defaults to `report` like the rest, and its drift
  thresholds (85% warn, 95% critical) are catalog constants.

## [0.8.0] - 2026-12-18

### Commands

- **A use-case's operations no longer touch a sibling's artifacts.** Every
  read, diff, removal and verification now selects the exact file and
  container names the use-case's document declares, instead of everything
  matching the `<slug>-` prefix. On a node where one slug extends another
  (`app` and `app-worker`), `/modify-use-case`'s diff no longer reports the
  sibling's quadlets as `dropped`, `/remove-use-case` and the apply rollback
  recipe delete only the retiring use-case's own files (`.build` units
  included), `/audit-use-case` no longer offers to capture the sibling's
  containers into the wrong document, and rebuild triage counts only the
  use-case's own survivors. Sweeps for undeclared artifacts still use the
  prefix to collect candidates, but drop anything another use-case on the
  node declares.

### Guidance and conventions

- **Prefix-related slugs are refused.** Two non-retired slugs on a node must
  not be prefix-related — one equals the other plus `-…` (`app` vs
  `app-worker`): their `<slug>-<name>` artifacts cannot be told apart, and
  two documents can even render the same file name. `/create-use-case`
  refuses a conflicting slug, and `validate_use_case` reports an existing
  pair; the remedy is to retire and re-create one use-case under a
  non-conflicting slug. Until then, exact-name matching keeps reads and
  removals on such a node safe.

## [0.7.2] - 2026-12-10

### Commands

- **`/upgrade-node` — move a node to a newer OS release, in place.** It first
  refuses unless the node is ready: within-release updates applied with no
  reboot pending, every active use-case's data backed up and proven
  restorable, and room on disk. Then it:
  - resolves the target from the releases the box's own sources offer;
  - downloads and stages the transaction without prompts, resumably;
  - journals the staged state before anything goes down;
  - reboots only on a separate, explicit confirmation, never unattended.

  Once the node is back, it verifies that the node runs the target with
  nothing pending. It then re-probes `system_facts`, rewrites
  `node.yaml:distro_version`, checks every use-case's units came back, and
  re-initialises the file-integrity database. Run it from the laptop, so it
  can wait for the reboot; on the node, run it again after reconnecting and
  it resumes. `--report-only` shows the readiness checks and the plan without
  changing anything. No package manager's release-upgrade path has been
  verified yet, so every step derives and verifies its idiom on the box first.
- **`/node-maintenance` re-baselines after an upgrade.** A `/upgrade-node`
  run that re-initialised the integrity database now counts like a rebuilt
  box: the next sweep records a fresh security baseline instead of reporting
  every file the release changed.

## [0.7.1] - 2026-12-10

### Guidance and conventions

- **A use-case can be exempted from one maintenance posture item.** The
  node-layer `nodes/<node>/maintenance.yaml` accepts an optional `exclude:
  [<slug>]` on a posture entry, e.g. on `data-recoverable` for a use-case whose
  data is disposable by design. The excluded use-case leaves that item's scope
  entirely: no finding, no DRIFT, no alert. The item still holds every other
  use-case on the node to the bar, which `mode: off` cannot do. Four rules keep
  an exemption honest, and each breach is a refusal:
  - it is node-layer only, never fork-wide;
  - it needs a `note`;
  - every slug must name a use-case doc on the node;
  - it is accepted only on items the posture catalog marks per-use-case,
    which today is `data-recoverable` alone.

  `/node-maintenance` reports every exclusion as a deviation, with its note,
  on every run. The field is optional, so existing manifests need no edits.

## [0.7.0] - 2026-12-09

### Commands

- **Client-mode commands reuse one SSH connection.** The `node-exec` wrapper
  and every `drydo.py` node operation now multiplex the keyed SSH connection
  (`ControlMaster=auto`, a per-node control socket, `ControlPersist=120`): a
  burst of short probes, or a polled long step, reuses one master connection
  instead of opening one per command. An adopted node that rate-limits new
  connections per source on the fallback SSH port no longer refuses the run
  mid-burst and locks the agent out. The `tailscale ssh` preference is
  unchanged.
- **`/node-maintenance` — drift that matters now pages a human.** Every
  posture item declares a DRIFT severity: `gating` (unattended operation
  depends on it — `tailnet-healthy`, `tls-material-valid`, `data-recoverable`
  by default) or `note`. The unattended sweep publishes one coalesced alert
  per run when the DRIFT set changes — gating drift to the admin topic via
  `admin-attention`, note drift to the agent topic as before — and reminds
  every 7 unchanged runs while a gating item drifts, carrying the
  consecutive-run count instead of paging identically forever. The sweep
  timer is now enabled on an assess-only node too, when notification is set
  up and a gating item applies; previously such a node had no watcher at all.
  `logs-bounded` also audits evidence retention: it resolves how far back
  each journal actually reaches, reports drift below one sweep interval plus
  a day, and journals the resolved numbers.
- **Failure alerts are self-contained.** The sweep, use-case jobs and backup
  timers keep a bounded evidence tail (the failing probe's or step's last 40
  output lines) in a node-local store, `/var/lib/drydocc/evidence/`, and the
  alert carries the sanitized finding, the consecutive-failure count and the
  evidence path inline — no more "see the journal" reference to a store that
  may already be rotated away. After 3 consecutive failures, and every 7
  thereafter, the failing job also escalates to `admin-attention`. The raw
  tail never leaves the node: messages still carry no log line, IP address,
  foreign hostname or certificate content.
- **Rendered automations survive a root-owned state directory.**
  `/var/lib/drydocc` is `root:root` on a fresh node, and the unprivileged
  automations could not create their own state under it — the first run exited
  1 with `Permission denied`. Every renderer now brings its state up first,
  owned by the account that runs it: `/node-maintenance` (the sweep's and
  telemetry sampler's `telemetry/`, lock, run-log, drift and failure-counter
  files), `/node-notify` (`notify/` and `notify.log`), and the backup and
  use-case job timers (the shared `evidence/` store). State files are created
  only when absent, never truncated. Existing sweep, backup and job scripts
  re-render on their next interactive run; `/node-notify --setup` brings its
  state up even when the helper is current.

### Guidance and conventions

- **The maintenance manifest gains an optional `posture[].severity`**
  (`gating` | `note`), merged like `mode`; absent means the catalog default.
  Existing manifests stay valid and get the new behaviour without edits.
- **`admin-attention` now also carries unattended alarms** — gating drift
  and repeated-failure escalations — so silencing it (`to: []`) silences
  those too; a note is strongly encouraged on such an override. No new event
  id, and no `/node-notify` re-setup is needed.
- **Authorize transfers by credential, never by source address.** A node's
  address changes when it rejoins the network or is rebuilt; a location pin
  on a transfer key then breaks silently with a generic error. The rsync
  backup-target convention forbids it for framework-managed keys, jobs that
  transfer between nodes follow the same rule, and `/audit-use-case` names
  the authorization inputs to check on the authority side when a cross-node
  transfer fails. Forks with their own transfer contracts should name their
  authorization inputs in the use-case doc.
- **Rendered automation carries a contract marker.** Sweep, job and backup
  scripts are re-rendered by their owning command when the render contract
  changes, even if no manifest changed — that is how this release's alert
  behaviour reaches an existing fork on its next `/node-maintenance`,
  `/apply-use-case`, `/modify-use-case` or `/backup-use-case` run.

## [0.6.1] - 2026-11-26

### Commands

- **`/compact-journal` — sanctioned journal body compaction.** Audits a node's
  journal for ambiguities, contradictions and outdated statements, then
  compacts verbose entry bodies in place: frontmatter and filenames stay
  verbatim (one added `compacted:` date), every original stays recoverable
  from git history, and the journal's derived queries answer unchanged.
  Resolution annotations cite the settling entry by filename; unsettled items
  are reported for a later on-node audit, never acted on. Repo-only — no SSH
  even from the client surface. The journal convention gains § Compaction,
  `commit_after: self`, and an open `<harness>/<model>` actor vocabulary;
  invariant 2's append-only rule carries the one exception. Proven on three
  live nodes of a fork before generalization. — thanks @max-win-at

### Guidance and conventions

- **The distro-agnosticism contract names its exemptions.** Helper sections
  (probes, connection models, cut-over routines) and report-only posture items
  are now defined beside the outcome contract instead of leaving "every
  section" to interpretation; the fact-vocabulary marker region is documented
  where the blocklist lives; and the blocklist gained the non-systemd init
  systems and the firewall/package-manager aliases it had missed. The onboard
  inventory probe's service-manager candidates are Observed-dialects evidence
  like every other dialect, and `/node-notify` records its verified HTTPS
  client the same way. `native-services.md` is now
  `native-services-recipes.md`, matching the rule that concrete syntax lives
  only in recipe files.
- **One home for the fallback-port default.** The `ssh_fallback_port` default
  is stated in the node-profile schema; the architecture document, the
  bootstrap scaffold, and the hardening baseline refer to it instead of
  restating it.
- **Leaner always-in-context invariant.** `AGENTS.md` invariant 5 states the
  same distro-agnosticism rules in fewer words and links the full contract.

### Use-case specs

- **Images built on the node, from a Containerfile kept in the fork.** A
  use-case may declare `spec.images.<name>` — `{ context: <files volume>,
  file: <relative path, default Containerfile>, memory: <optional build cap> }`
  — and a container then sets `build: <name>` in place of `image:`. The
  renderer emits one `<slug>-<name>.build` quadlet per image, tagged
  `localhost/drydocc/<slug>-<name>:<ctx>` where `<ctx>` is a digest of the
  build context, so any change to the Containerfile or its context changes
  the render and `/modify-use-case` and `/audit-use-case` see it. Quadlet
  starts the build before the container that needs it, and only then. The
  reproducibility contract moves from the tag to the Containerfile: every
  `FROM` — and every image a `COPY`/`ADD --from=` or `RUN --mount=…,from=`
  names — pins a digest or names an earlier stage, which validation refuses
  to accept otherwise, together with a `context` that is not a files volume,
  a non-relative `file`, a container setting both `image` and `build`, and a
  `build` naming no declared image. Frontmatter gains the matching `images:`
  summary list. Documents that build nothing render byte-identically. See
  `podman-quadlets` § "Built images". — thanks @max-win-at
- **`isolate:` on a network.** A network may set `isolate: true` (no traffic
  to other isolated networks) or `isolate: strict` (none to any other network
  on the node), rendered as `Options=isolate=…` on the network unit. Without
  it, podman routes between bridge networks by default, so a container on one
  network reaches another network's containers by IP. Outbound internet is
  unaffected either way. See `podman-quadlets` § "Render from spec".
  — thanks @max-win-at
- **A shared volume may name the use-cases that write to it.** A volume
  declared `shared: true` is mounted read-only by other use-cases; the owner
  may now add `writers: [<slug>, …]` to let those slugs mount it without
  `ro`. Use it when one service provisions data another owns — an account
  file, a mailbox list — instead of an unmanaged extra mount. A listed writer
  edits only the files the owner's `## Runbook` names as its contract, keeps
  the owner's modes and ownership, and coordinates with the owner's own
  writers; the owner's audit manifest names it on those config surfaces.
  Validation reads the owner's document to decide: the mount must name
  `<owner>/<volume>`, the owner must declare that volume `shared: true`, and
  the read-write form needs this use-case in its `writers`. An owner document
  that cannot be read is a finding, never a pass. Documents that declare no
  `writers` render byte-identically. See `podman-quadlets` § "Shared
  volumes". — thanks @max-win-at

## [0.6.0] - 2026-11-05

### Use-case specs

- **Per-container `resources:` in the use-case spec.** A container may now
  declare `resources:` with any subset of `memory_max`, `memory_high`,
  `memory_swap_max`, `cpus` and `cpu_weight`, rendered into the quadlet's
  `[Service]` section as `MemoryMax=`/`MemoryHigh=`/`MemorySwapMax=`/
  `CPUQuota=`/`CPUWeight=`: memory sizes render as plain bytes (`4.5GiB` ->
  `4831838208`), `cpus: 2.5` renders as `CPUQuota=250%` (single `%` — the
  quota parser takes it literally), and `infinity`
  passes through. A burst then degrades inside the container's own cgroup —
  throttled at the soft limit, OOM-killed at the hard one, optionally never
  swapping — instead of driving the host into swap. Validation refuses a
  document with an unknown key, a non-size memory value, `memory_high` above
  `memory_max`, `cpus` under 0.01 cores, `cpu_weight` outside 1..10000, or
  `cpus` and `cpu_weight` set together, naming the container and the key.
  See `podman-quadlets` § "Render from spec". — thanks @max-win-at

## [0.5.0] - 2026-10-24

### Agent tooling

- **The use-case workflows' scriptable steps ship as eleven operations**, under
  `scripts/drydocc/`, reached either as MCP tools (`mcp_server.py`, needs
  python3 with `mcp` and PyYAML) or from a shell (`drydo.py`, needs python3
  with PyYAML). Both expose the same operations with the same arguments; see
  `podman-quadlets` § "The drydocc tools". They cover the quadlet render
  and write (`render_quadlets`, `diff_quadlets`, `write_quadlets`), the `/audit-use-case` Tier 1 probe with
  its quadlet comparison (`audit_probe_run`), the static invariants
  (`validate_use_case`, every finding at once), the `/list-use-cases` table,
  the resume-pointer classification, the journal's "rebuilt, not yet
  restored" query, and `node-exec`'s lingering launch/poll/cleanup. The
  skills' written procedures remain the contract.
- **`write_quadlets` writes only what the admin confirmed.** It takes the
  digest `render_quadlets`/`diff_quadlets` returned and refuses if the
  render changed since, writes only changed and added files, each atomically,
  and leaves removed ones for `/modify-use-case` to take down.
- **A difference only in trailing newlines is never drift.** A quadlet
  written with an extra final newline (as `node-exec`'s by-hand piping can
  do) no longer reads as changed in an audit or a modify.
- **Operations take a node name and a slug, never a path**, and refuse
  anything outside `nodes/<node>/`. The connection details and the tmux/nohup
  choice come from the node's `node.yaml`.
- **A rendering or probing operation returns a `replay` line**: the
  `drydo.py` command that repeats it. A journal's `## Commands` records that
  line instead of a verbatim render snippet or probe script, and an admin can
  re-run it at the entry's commit without an agent.
- **The relabel option's distro-specific choice stays the agent's.** The
  renderer takes a decided `relabel: true|false` for the mount `Z`/`z`
  option; it never reads `system_facts.mac_framework`, an open vocabulary a
  script cannot close. The audit probe takes the firewall read-back from the
  verified dialect table as an argument.
- **Lingering steps log a compound command whole**, and a poll that finds
  neither a running job nor a log reports the job `killed` instead of failing.
- **The distro-agnosticism gate also covers the shipped scripts**: a
  dialect name in a tool's comment or string is caught the way it is in
  prose.

### Lab

- **The pi adapter runs the fork's drydocc MCP server.** `pi.sh` registers
  `scripts/drydocc/mcp_server.py` (when the ref ships it) in the run's
  isolated home with direct exposure, so the lab agent calls the
  `mcp__drydocc__*` tools like built-ins instead of driving the CLI by
  hand; a ref without the server runs unchanged.

## [0.4.1] - 2026-10-20

### Secrets

- **KeePassXC lookup URLs now name their entry in the host**, most specific
  label first: `drydocc://nextcloud.vps-fra-01` for a use-case,
  `drydocc://cold-s3.backup.vps-fra-01` for a backup target,
  `drydocc://doccap-at-vps-fra-01.ssh.vps-fra-01` for a node's SSH key. Globals
  stay `drydocc://tailscale` and `drydocc://ntfy`. KeePassXC matches a URL by
  its host and ignores the path, so 0.4.0's `drydocc://<node>/<use-case>`
  returned every entry of a node for every lookup, and the agent could read
  another use-case's secret.
- **Each entry's title is its URL without `drydocc://`,** and every lookup
  selects by that title. That closes KeePassXC's fallback from a missing
  entry to its parent. An entry created with `kpxc-agent set-login` gets that
  title automatically.
- **Multi-key values now sit in custom fields named `KPH: <NAME>`.**
  KeePassXC hands custom fields to `kpxc-agent` only under that prefix, and
  only with **Settings → Browser Integration → Advanced → "Return advanced
  string fields"** enabled, which is now required. "Return only best-matching
  credentials" is recommended.
- **Requires the `keepassxc-secrets` skill with `kpxc-agent` 1.1.0 or later.**
  It adds the title selection and custom-field reads. With an older one,
  secrets come from the environment or a `.env` file.
- A use-case may not be named `backup` or `ssh`.
- **To migrate a fork from 0.4.0:**
  - Rewrite every `keepass_entry`: `drydocc://<node>/<a>` becomes
    `drydocc://<a>.<node>`, and `drydocc://<node>/<a>/<b>` becomes
    `drydocc://<b>.<a>.<node>`.
  - In KeePassXC, give each entry the same URL and a title without
    `drydocc://`.
  - Prefix every custom field with `KPH: `.
  - Turn on the two settings.
  
  A value still in the path form is refused with its rewrite named.

## [0.4.0] - 2026-10-19

### Secrets

- KeePassXC lookup URLs follow one standard,
  `drydocc://<node-name>[/<use-case>][/<user-or-detail>]`, and `keepass_entry`
  now holds that URL itself instead of a `drydocc/…` path the agent turned into
  `https://drydo.cc.local/…`. Credentials every node shares sit in the node-name
  position (`drydocc://tailscale`, `drydocc://ntfy`), so a node may not be named
  after one. An entry of its own for one credential uses the detail segment:
  an S3 backup target is `drydocc://<node>/backup/<target>`, a node's admin SSH
  key `drydocc://<node>/ssh/doccap-at-<node>`. A use-case's variables still
  share one entry, one custom field each. **To migrate a fork:** rewrite every
  `keepass_entry` value from `drydocc/<rest>` to `drydocc://<rest>` (backup
  targets from `drydocc/<node>/backup-<target>` to
  `drydocc://<node>/backup/<target>`), and set each KeePassXC entry's URL field
  to the same string. A value still in the old spelling is refused with the
  rewrite named.

### Use-cases

- A container's `spec:` can now describe the services a real box runs, not
  only the simple ones. All new keys are optional, and a document that uses
  none of them renders exactly as before:
  - `network: host` for a service that must share the node's network: a relay
    binding a port range on demand, or a mail server or reverse proxy that
    needs the real client address. Such a container publishes nothing and
    declares what it binds in `listens:`.
  - `networks: [a, b]` to join several of the use-case's networks, and
    `aliases:` for extra DNS names on them.
  - `cap_add:`, `hostname:`, `user:`, `entrypoint:`, `healthcheck:` and
    `start_timeout:`.
  - `subnet:` on a network, so an address range that other configuration
    relies on survives a rebuild.
  - A published port may name a bind address, `127.0.0.1:8080:80/tcp`, for a
    backend that must only be reachable from the node itself.
- The top-level `ports:` list is now explicitly the use-case's firewall list:
  what must be reachable from outside, and nothing else. It may hold a range,
  `49152-65535/udp`, opened as one tagged rule. A loopback-only publish is
  never listed there.
- `/apply-use-case`, `/modify-use-case` and `/audit-use-case` refuse or report
  contradictory combinations (a host-network container with published ports,
  `network` and `networks` both set), naming the container and the key.
- `/onboard-node` now carries all of the above over from a running container:
  host networking and what it listens on, every network a container is on
  (no longer merged into one), aliases, added capabilities, hostname, user,
  entrypoint, healthcheck, bind addresses and network subnets.
- Configuration files can live in git next to the use-case. A volume that
  declares `source: files` holds exactly the files under
  `nodes/<node>/use-cases/<slug>.files/<volume>/`: synced on every apply,
  re-synced by `/modify-use-case` (which restarts whatever mounts it),
  compared file by file by `/audit-use-case`, and rebuilt from git rather
  than restored from a backup. No templating, and never a secret in such a
  file. A mount may set `subpath` to mount a single file of a volume.
- One use-case can read another's files. A volume declared `shared: true`
  can be mounted read-only by another use-case with `from: <owner>/<volume>`,
  provided the owner is listed in its `depends_on` and is active.
  `/remove-use-case` will not retire an owner that a consumer still mounts.
- A use-case can declare its own scheduled jobs under `spec.jobs`. A job can
  run a container that exists only for it (`oneshot: true`, never started at
  boot), or `exec` a command in a running container. It can watch a volume,
  or a shared volume it reads, and run follow-up actions (restart, exec) only
  when that content changed. A certificate renewal reloads the proxy only
  when a certificate actually changed, and a consumer of those certificates
  restarts itself when they change.
  - Jobs get the same treatment as the backup automation: a lock, a run log,
    a failure notification and a missed-run alarm.
  - `/apply-use-case` runs every job once while you watch.
  - `/audit-use-case` reports failing and missed runs.
  - `/remove-use-case` takes the jobs down with the use-case.
- `/apply-use-case` can adopt containers that another user runs as rootless
  quadlets, the way a box set up by hand before drydocc usually looks. The
  use-case's `## Migration` section names them:
  - `owner:` is the user whose podman runs them (`root` for rootful).
  - `containers:` maps the document's container names to the names they
    carry today (`app=systemd-wiki`).
  - `units:` lists every host unit to switch off with the cut-over, a user's
    own as `<user>/<unit>`. A single `unit:` still works.

  The cut-over stops the old unit and moves its quadlet file aside as
  `.preadopt`, so the old stack can still be started again. Data is copied
  through both users' namespaces, so files keep the owner the containers
  expect. **Changed for host services:** files copied from a host service's
  `config:`/`data:` paths now take the volume's declared owner, instead of
  keeping host ids that no rootless container can use.
- A volume's `owner` may be written `container:<uid>:<gid>`, for a volume
  whose root a container's own user must own (`www-data`, a database user).
  The audit checks it as the containers see it.
- `/onboard-node` now finds the containers and user timers of every
  lingering user, not only the user it connects as. Quadlet containers are
  grouped by the network they share rather than by their common `systemd-`
  name prefix, and their documents get the `owner:` and `containers:` lines
  they need.
- `/modify-use-case` and `/remove-use-case` now mark their confirmations with
  decision ids, so a lab scenario can answer them. So does `/audit-use-case`'s
  capture-back menu: a scenario that expects drift can now run a full audit.
- A `%` in a spec value, such as `date +%s` in a container's command, now
  reaches the container as written. Before, systemd expanded it as a unit-file
  specifier.
- A volume that two containers of one use-case mount, a job's container
  included, now gets the shared relabel on a node whose MAC framework
  relabels mounts. With the private one, the container that started second
  locked the other out. An existing use-case with such a volume shows as
  quadlet drift in `/audit-use-case`; `/modify-use-case` renders it again.
- `/audit-use-case` no longer reports drift on a container nobody touched.
  Every container showed a changed `/etc`, which is where podman puts its own
  `hosts`, `hostname` and `resolv.conf`, and every changed path also listed its
  parent directories. It also accepts a quadlet's unit as `generated`, the
  only state such a unit reports, and counts a legacy quadlet unit that is
  still in place as live, since it starts at boot. A job's `oneshot`
  container, removed after every run, is no longer reported as unknown.
- After adopting another user's quadlet stack, the prune list also names that
  user's network quadlets the adopted containers used. They stay in place
  until you remove them, so a rollback can still start the old stack.

### Hardening

- `/bootstrap-node` no longer bans its own commissioning client when it
  enables fail2ban. A jail reads the auth log back when it starts; the
  lockdown's own check that root is refused logs up to three failures each
  time, and two such checks were enough to ban the admin's address on the
  spot. The client is now exempt while the jail starts, the exemption is
  dropped once the jail is up, and a fresh connection must succeed before the
  step counts as done. Found when a lab bootstrap locked itself out;
  reproduced and verified on a lab node.

### Lab

- Lab runs no longer see each other. A run's fork is now a standalone clone
  in the lab store instead of a worktree of your checkout, so an agent can no
  longer read another run's branch — a model in the first qualification
  copied an earlier model's work that way. Your repository gains no lab
  branches; forks made before this are still cleaned up.
- In a lab run, a check that must come from off the node (a published port
  answers) is made from a peer node when the run has one, and otherwise
  named in the journal as not verifiable in the lab instead of being skipped
  silently or turning the apply into `partial`.
- Agents in a lab run can no longer reach the hypervisor. `virsh`, the
  disk-image tools and the libvirt connection are out of reach, so an agent
  that loses a node cannot "repair" it from the host — a real box has no host.
  A node that stops answering is recorded as a finding and ends the step.

- The lab can run on free models: a new agent adapter, `pi`, drives pi
  (pi.dev) on OpenRouter's free models — or on any cheap paid model there. Lab runs no longer have to cost money
  per request. Free models get withdrawn and throttled, so it falls back
  through a ranked list (`scripts/lab/agents/pi/models`) within the same
  session. A shared daily cap or a bad key ends the step as an
  infrastructure error, never as a test failure. Setup is in
  `scripts/lab/agents/README.md` — including the privacy notice: free
  providers log what the lab agent sees.
- `lab.py qualify` measures which models can run drydocc: scenarios × models,
  one pinned model per run, and a pass-rate matrix with requests and minutes.
  An overloaded model is skipped, not fatal; it resumes after a daily cap. A
  model stuck repeating one tool call is stopped and fails its step. Its
  runs are independent: it starts only when no other lab run's work is
  readable, and cleans up each run once recorded. First results: Nemotron 3
  Ultra (free), DeepSeek V4.1 Flash and Claude Haiku 5.5 (about 4 cents a
  scenario) pass `whoami` and `web-db`.
- The lab now tells you your agent options. `lab.py agents` lists every
  adapter: ready or not, paid or free, its model and qualification. `run`,
  `up`, `verify-runbook` and `qualify` open with the agent in use, its cost,
  and the alternatives. `/lab` asks which agent to use and recommends the
  cheapest qualified one.
- `DRYDOCC_LAB_ADAPTER` sets the default adapter, and `run --model` /
  `DRYDOCC_LAB_MODEL` the model. Reports name the models a step used and its
  request count.

## [0.3.0] - 2026-10-15

### Hardening

- `ssh_root_login: disabled` now also means that root holds no authorized
  SSH key. `/bootstrap-node` moves root's keys aside to a dated file (never
  deletes them) once the lockdown is verified, and journals their
  fingerprints. Provisioning, cloud images and hosting providers often leave
  such keys behind. `/onboard-node` does the same as part of the
  `ssh_root_login` item, with the admin's approval.
- A new baseline field, `name_responders: disabled`: no LLMNR or mDNS
  responder answers beyond loopback. The responder is switched off in the
  daemon that owns the listener, found by socket, not only blocked by the
  firewall. Ordinary name resolution keeps working.
- Nodes bootstrapped earlier pick up both on their next `/bootstrap-node`
  audit & repair. `/node-maintenance`'s `node-hardening-holds` checks both.
- `/onboard-node` initialises the file-integrity database as the last thing
  it does on the box, after the fork clone. It first creates `doccap`'s
  config directories, so the first check on an adopted box is clean.

### Maintenance

- `/node-maintenance`'s questions carry decision ids
  (`maintenance.act`, `.reboot`, `.promote`, `.enable-sampler`), and
  `/onboard-node`'s forwarding question does too
  (`onboard.forwarding-consumer`), so lab scenarios can answer them.
- An accepted file-integrity re-base (`[s] accept file-integrity-verified`)
  now runs last in the sweep, after the maintenance automation is rendered.
  Before, the new database missed the run's own files and the next check
  flagged them.

### Lab

- Commissioned clones no longer get the lab's key for root. The lab reaches
  them as `doccap`, and root keeps no key, as bootstrap left it.

## [0.2.0] - 2026-10-14

### Hardening

- `/bootstrap-node` adds three items to the baseline, each a new
  `hardening.*` field in `node.yaml`:
  - `kernel_hardening` — a drydocc sysctl drop-in: address-space
    randomisation, restricted kernel pointers and kernel log, SYN cookies, no
    ICMP redirects. Packet forwarding is turned off only when nothing on the
    node forwards. A docker host, or a node advertising tailnet routes, keeps
    it on with loose reverse-path filtering.
  - `ssh_session_policy` — sshd refuses empty passwords and X11 forwarding,
    requires public keys, and drops dead peers through keepalive probes.
    Idle sessions stay connected.
  - `file_integrity` — a file-integrity database, initialised last on the
    hardened box. Its hash goes in the journal, so a later check can tell if
    the database was rewritten.
- sshd's lockdown also writes `KbdInteractiveAuthentication no`.
  `PasswordAuthentication no` alone left password login open through PAM's
  keyboard-interactive prompt. `ssh_password_auth: disabled` now needs both
  to be off. Existing nodes get the line on their next audit-&-repair run.
- `/onboard-node` classifies and reconciles all eight fields. It never turns
  forwarding off under a running consumer, and it initialises the integrity
  database after everything else the run changes.
- Nodes bootstrapped earlier read the new fields as `unknown`. Re-run
  `/bootstrap-node <node>` (audit & repair) to establish them.
- The `doccap` sudo rule is documented as what it is: passwordless, for any
  command, and the one such rule the framework writes.

### Maintenance

- `/node-maintenance` gains eight security-audit posture items:
  `node-hardening-holds`, `access-reviewed`,
  `privileged-files-within-baseline`, `persistence-reviewed`,
  `exposure-matches-declaration`, `auth-events-reviewed`,
  `file-integrity-verified` and `build-toolchain-absent`. Each compares the
  node with its own last accepted state, recorded in the new
  `security_baseline` block of `nodes/<node>/maintenance.yaml`. They report
  and never remove anything. `[s] accept <id>` re-bases one item after
  showing its changes, and critical findings cannot be accepted that way.
- Add the eight ids to `nodes/maintenance.yaml` to set their mode
  fork-wide. Ids absent from both layers default to `report`.

- The bundled probes of `/node-maintenance`, `/onboard-node` and
  `/audit-use-case` are sent as an argument with stdin closed, not as a
  heredoc. A command that prompted on stdin, such as a package manager asking
  to import a repository key, could swallow the rest of the probe.
- The sudo review treats an `ALL` rule for `root`, or for a group with no
  members, as information rather than a finding.

### Lab

- `extract` resets the skill-written half of `maintenance.yaml`
  (`verified_auto`, `security_baseline`, the last-run fields), because it
  describes the lab box. An `auto` item stays refused on the real box until
  that box has watched it succeed.

## [0.1.0] - 2026-10-11

First public release.

### Agents and skills

- 21 skills in the [Agent Skills](https://agentskills.io) format, with
  frontmatter strict enough for any compliant client and for the skills.sh and
  agentskill.sh registries. Each description says what the skill does and when
  to use it.
- `AGENTS.md` holds the invariants every agent keeps: node scoping, the
  append-only journal, secrets out of git, conventions as the authority,
  distro-agnosticism, and one fact, one level. It is aliased as `CLAUDE.md`
  and `VIBE.md`. Skills are exposed through `.claude/skills`, `.vibe/skills`
  and `.agents/skills`.
- *First contact* routing: in a fresh clone, the agent tells a plain clone of
  this repository from a ready private fork, and walks the admin to the right
  step.
- A skill run outside a fork refuses and points to the quickstart, so a skill
  installed on its own from a registry leads to a fork.
- Tested with Claude Code and Mistral Vibe.

### Nodes

- `/provision-vm` provisions a local qemu VM, rootless through the per-user
  libvirt connection wherever the host allows it. It works for the host's own
  architecture or an emulated one, such as an aarch64 node on an x86 laptop.
  It downloads the image, renders the unattended install, and leaves the box
  reachable over SSH.
- `/bootstrap-node` takes a fresh box to the baseline, optionally provisioning
  it as a local VM first. The baseline is:
  - key-only SSH on its own port, with root and password login off;
  - the unprivileged `doccap` user;
  - host hardening;
  - a tailnet join;
  - a clone of the fork that pushes with the node's own deploy key.

  The run is resumable and idempotent, and verifies every hardening line it
  writes.
- `/onboard-node` adopts a box that is already configured without flattening
  it. Running containers and host services are reverse-engineered into
  planned use-cases first. Every hardening difference is then offered as
  apply, skip or defer.
- `/rebuild-node` is whole-node disaster recovery:
  - triage, and repair of the base on replacement hardware;
  - every use-case rebuilt in dependency order, with lost data restored;
  - unattended work re-armed;
  - a report of every volume that did not come back.
- Distribution tooling is probed on the box and recorded as `system_facts`,
  never assumed. systemd is the one hard requirement.

### Use-cases

- `/create-use-case`, `/apply-use-case`, `/modify-use-case`,
  `/remove-use-case` and `/list-use-cases` cover the use-case lifecycle on
  rootless podman quadlets. Each runs on the node itself, or from the admin's
  laptop over SSH.
- `/apply-use-case` cuts over whatever a use-case replaces reversibly. It
  recognises a disaster-recovery rebuild when an active use-case's footprint is
  gone from the box. It lowers the unprivileged port floor only as far as a
  declared host port needs.
- `/audit-use-case` reports drift between a declaration and the live node in
  both directions. It also flags unmanaged configuration that a rebuild would
  silently destroy.

### Data protection

- `/backup-use-case` proposes, tunes and activates per-use-case volume backups
  to an rsync or S3-compatible target.
- `/restore-use-case` restores a sealed snapshot, into scratch space to prove
  the backup (`--test`) or live. It moves current volumes aside and never
  deletes them.

### Operations

- `/node-maintenance` performs recurring upkeep derived from what the node
  actually runs:
  - image currency, package updates and log growth;
  - fact freshness and certificate expiry;
  - intrusion-prevention review and tailnet health;
  - backup coverage and credential rotation windows;
  - per-container telemetry, judged against a learned baseline.

  Every node in the fork is held to one posture.
- `/node-notify` sends optional ntfy push notifications for failed runs,
  telemetry anomalies, and missed-run alarms when a timer, or a whole node,
  goes silent.
- `/continue-last-command` resumes a run that paused for a missing secret, or
  that the agent itself dropped: an unreachable server, exhausted credits, a
  crash, a closed window. It first reconciles what the dead run left behind,
  then resumes the run or journals it as abandoned.
- Secrets are resolved just in time, from the environment, then KeePassXC, then
  a pasted `.env` that never shows a value on screen. The recommended
  `keepassxc-secrets` skill is suggested, never installed.

### Lab

- `/lab` runs `drydocc` on throwaway local VMs, cloned from sealed layers and
  isolated from the admin's real remotes, tailnet and vault.
  - **Scenario test runs.** A headless agent drives the steps, and only
    deterministic assertions judge them. `--repeat` tells a flake from a
    regression. Two example scenarios ship in `lab/scenarios/`.
  - **Prototypes.** Interactive, with named restore points.
  - **Runbook bundles.** Extracted from a prototype, replay-verified on a fresh
    box, and promoted into the fork as a new node on its own branch.
- Multi-node runs, power-cut and reboot fault injection, and optional runs on a
  real tailnet with ephemeral, tagged keys.
- Agent adapters for Claude Code and Mistral Vibe, behind one documented
  contract in `scripts/lab/agents/README.md`.

[Unreleased]: https://github.com/hiemalis-at/drydocc/compare/v0.4.1...HEAD
[0.4.1]: https://github.com/hiemalis-at/drydocc/releases/tag/v0.4.1
[0.4.0]: https://github.com/hiemalis-at/drydocc/releases/tag/v0.4.0
[0.3.0]: https://github.com/hiemalis-at/drydocc/releases/tag/v0.3.0
[0.2.0]: https://github.com/hiemalis-at/drydocc/releases/tag/v0.2.0
[0.1.0]: https://github.com/hiemalis-at/drydocc/releases/tag/v0.1.0
