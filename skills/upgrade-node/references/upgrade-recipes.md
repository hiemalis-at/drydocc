# Upgrade Recipes

The probes, outcome contracts and wait routine that `/upgrade-node` composes to
move a node from its running OS release to a newer one its configured sources
offer.

**This file does not duplicate other skills' commands.** It reuses:
- the within-release update query and reboot signal from
  `node-maintenance/references/maintenance-recipes.md` § "Outstanding OS
  package updates are applied";
- the fact probes from `bootstrap-node/references/hardening-recipes.md`
  § "System facts discovery" and § "Package installation";
- the integrity tool's init, promote and check from the same file's § "File
  integrity".

What it adds is the part no other skill does: crossing a release boundary.
Every step whose syntax varies by node branches on
`system_facts.package_manager`, and is selected only after its verification
has passed on this box.

## Contents

- [The bundled upgrade probe](#the-bundled-upgrade-probe)
- [Current and offered releases](#current-and-offered-releases)
- [Upgrade pre-flight](#upgrade-pre-flight)
- [The release is downloaded and staged](#the-release-is-downloaded-and-staged)
- [Rebooting into the upgrade](#rebooting-into-the-upgrade)
- [Waiting for the node to return](#waiting-for-the-node-to-return)
- [The node runs the target release](#the-node-runs-the-target-release)
- [The staged and verified journal entries](#the-staged-and-verified-journal-entries)
- [What this file does NOT do](#what-this-file-does-not-do)

---

## The bundled upgrade probe

One read-only round trip, issued as a single `NODE_RUN`. It emits
`<key>=<value>` lines on stdout and nothing else, so one failing command costs
one key, not the whole probe.

Pass the script as an argument and give it `/dev/null` as stdin
(`bash -c '<probe>' probe </dev/null`). That is the same discipline as
`node-maintenance/references/maintenance-recipes.md` § "The bundled assessment
probe", and for the same reason: a package manager that prompts would
otherwise eat the rest of the script. Give every manager query its own
non-interactive "assume no" option, too.

Header assignments the agent substitutes before sending:

```bash
SLUGS="<space-separated active slugs>"
UNITS="<space-separated user units of those use-cases>"
PKG_CHECK="<verified within-release update-check idiom, or empty>"
REBOOT_SIGNAL="<verified reboot-signal idiom, or empty>"
RELEASES_OFFERED="<verified offered-releases idiom, or empty>"
SOURCES_LIST="<verified configured-sources idiom, or empty>"
STAGE_STATE="<verified staged-transaction idiom, or empty>"
CACHE_DIR="<the manager's download cache directory, or empty>"
```

Leave every unresolved substitution **empty**, never guessed. An empty
substitution makes its key read `no-probe`. A `no-probe` on a key a phase
depends on stops that phase. It is never read as a pass.

Keys the probe emits:

| key | value | feeds |
|---|---|---|
| `node_name` | contents of `/etc/drydocc/node-name`, or `absent` | wrong-box refusal |
| `os_id` | `ID=` from `/etc/os-release` | corroboration only, never a branch |
| `release_running` | `VERSION_ID=` from `/etc/os-release` | § "Current and offered releases" |
| `boot_id` | `/proc/sys/kernel/random/boot_id` | § "Rebooting into the upgrade" |
| `uptime_s` | seconds since boot | report context |
| `packages` | count of pending within-release updates, or `no-probe` | Phase 1 prerequisite |
| `reboot_required` | `yes` / `no` / `unknown` | Phase 1 prerequisite |
| `release_offered:<v>` | `1` per release the configured sources offer | § "Current and offered releases" |
| `source:<id>` | `enabled` per configured source | § "Upgrade pre-flight" |
| `free:/` | free bytes on the root filesystem | § "Upgrade pre-flight" |
| `free:cache` | free bytes on the filesystem holding `CACHE_DIR`, or `no-probe` | § "Upgrade pre-flight" |
| `stage` | `none`, `staged:<release>` or `no-probe` | resume, § "The release is downloaded and staged" |
| `unit:<name>` | `active` / `failed` / `inactive` | § "The node runs the target release" |

The probe **never writes**: it installs nothing, restarts nothing, and never
stages a transaction. Reading `/etc/os-release` and the boot id needs no
privilege. A manager query that needs privilege runs as `sudo -n`. A refused
read emits `no-probe`, never an empty list.

---

## Current and offered releases

**Goal.** The agent knows two things, both answered by this box and not
inferred from the profile:
- the release the node runs now;
- the releases its configured sources offer that are newer than that.

**Fact.** `system_facts.package_manager`, which this section reuses and never
re-derives. When it is absent or `unknown`, run the detection in
`bootstrap-node/references/hardening-recipes.md` § "Package installation",
record the result, and continue. The **running** release needs no dialect: it
is `VERSION_ID=` in `/etc/os-release`, which every systemd host carries.

**Deriving an unseen dialect.** A manager can answer "which releases are
offered" when it has one of these, in order of preference:

1. A **release listing**: a read-only query that names the releases its
   configured sources publish. Some managers have this as an upgrade-helper
   sub-command; for others it is part of the sources' own metadata.
2. A **release override on a read-only metadata fetch**: the manager can be
   told "resolve metadata as if the release were `<N>`" without changing
   anything installed. A candidate release counts as offered when that fetch
   succeeds against every **base** source. Try the candidates from
   `release_running` + 1 upwards, and stop at the first release that is not
   offered.

Either way, the query runs non-interactively and changes no installed package
and no source configuration. Some release schemes are not integers (a
codename, a dated release, a rolling release). Ask the manager for its own
next-release name instead of doing arithmetic. A rolling release has no
release boundary to cross: report that and stop, with nothing to upgrade.

If the manager offers neither property, this section cannot be true on this
box. `/upgrade-node` refuses, naming the missing capability, never the system.

**Verification.** The idiom must reproduce what is already known: asked about
`release_running`, it must report that release as offered. An idiom that
cannot find the release the box is running right now cannot tell "nothing
newer" from "query misused". Do not proceed on an unverified derivation. Then
confirm the chosen target answers a second, different question, for example
the size of the transaction, so one probe artefact cannot pass as a release.

**Record.** Journal the running release, the offered releases and the chosen
target. Append the verified idiom to the table below.

### Observed dialects — evidence, not the supported list

| package_manager | offered-releases query | verified on | date |
|---|---|---|---|
<!-- No rows yet — unexercised against a live node. Add a row the first time
     an idiom is derived and verified on a real box, per the conventions
     skill's references/distro-agnosticism.md. A missing row means nobody
     has been there yet, never that a manager is unsupported. -->

---

## Upgrade pre-flight

**Goal.** Before anything is downloaded, the agent knows that the box has room
for the transaction, which configured sources will not follow it to the target,
and that no within-release work is outstanding. It has said all three to the
admin.

**Fact.** `system_facts.package_manager` again, for:
- the **sources** query;
- the **transaction-size** estimate;
- the cache location.

The within-release check is not new here. It is the query and reboot signal of
`node-maintenance/references/maintenance-recipes.md` § "Outstanding OS
package updates are applied", run exactly as that section verified them.

**Deriving an unseen dialect.** A manager serves this outcome when it can:

1. **List its configured sources** with an identifier per source, read-only.
   Mark each source as **base** (it ships the release itself) or
   **third-party** (anything else: the tailnet daemon's repository, a vendor
   driver repository, a community add-on).
2. **Estimate the transaction** for the target: the download size and the
   installed-size delta. It does this without downloading packages, normally
   as part of the same resolve that § "Current and offered releases" ran
   against the target.
3. **Name its download cache**, the directory where a staged transaction's
   packages will land.

**Disk headroom.** Free space on the cache's filesystem must be at least
1.5 × the download size, and free space on `/` at least the installed-size
delta plus 10 %. The two can be the same filesystem; then both requirements
add up. When the manager cannot estimate sizes, require 5 GiB free on each and
say that the figure is a floor, not an estimate.

**Third-party sources.** For each third-party source, ask whether it serves
the target, with the same read-only metadata fetch. A source that does not is
**reported by its identifier**. The admin decides whether to wait for it or to
let the manager skip it for the transaction. This section never disables a
source on its own.

**Profile staleness.** When `release_running` differs from
`node.yaml:distro_version`, the node was already upgraded outside the
framework. Report it. Phase 5 rewrites the profile anyway.

**Verification.** Re-run the sources query and confirm it is unchanged, which
shows the pre-flight changed nothing. Confirm the size figures came from the
manager (or are the stated floor), and confirm the within-release query exits
zero with nothing pending.

**Record.** Nothing in git at this point. The pre-flight figures go into the
plan the admin confirms and into the staged journal entry. Append the
verified idioms to the table below.

### Observed dialects — evidence, not the supported list

| package_manager | sources query | transaction-size estimate | cache dir | verified on | date |
|---|---|---|---|---|---|
<!-- No rows yet — unexercised against a live node. -->

---

## The release is downloaded and staged

**Goal.** Every package the target release needs is on the node, the
transaction resolved without an interactive prompt, and the manager holds it
**staged**, ready to apply on the next boot. Nothing installed has changed
yet.

**Fact.** `system_facts.package_manager`. Staging is the manager's job, never
a script that fetches packages itself.

**Deriving an unseen dialect.** A manager serves this outcome when it has:

1. A **download-and-stage** operation for a named target release. It resolves
   the full transaction, downloads it into the cache, and arms nothing yet.
   It must run without prompts: an "assume yes" for the transaction, and an
   explicit answer for key imports. A new release often brings a new signing
   key, and the manager may ask to import it. Accept a key only when it comes
   from the configured base sources' own key location, and journal its
   fingerprint.
2. **Resumability.** Re-running the same operation after a dropped connection
   fetches only what is missing. Most managers keep a download cache; confirm
   it by re-running after the first success and watching it download nothing.
3. A **staged-state query**: a read-only answer to "is a transaction staged,
   and for which release". It is the `STAGE_STATE` key of § "The bundled
   upgrade probe".

Some managers cannot stage offline and only upgrade a running system in
place. That shape is a materially riskier operation: the box runs a
half-old, half-new userspace until the reboot. It is **out of scope**:
`/upgrade-node` refuses with the missing capability ("the package manager
offers no staged release upgrade"). It never falls back to an in-place
upgrade on its own.

Run the operation under `node-exec`'s lingering contract as
`dd-upgrade-stage`. It can take a long time on a slow link or an emulated
board, and a dropped connection must not kill it. A re-run of the command
re-attaches to a live `dd-upgrade-stage` session; it never launches a second
one.

**Verification.** After the operation exits zero:
- the staged-state query reports `staged:<target>`;
- a second run of the stage operation downloads nothing (resumability shown);
- the within-release query still shows nothing pending, because nothing
  installed changed.

A stage for any other release than the confirmed target is a failure. Never
reboot into it.

**Do not proceed on an unverified derivation.** A staged-state query that has
never been seen to report `none` on a clean box cannot tell "not staged" from
"query misused". Watch it report `none` before the stage, then the target
after it.

**Record.** Write the staged release, the download size and any key imported
(its fingerprint, never its material) into the staged journal entry. Append
the verified stage, re-run and staged-state idioms to the table below.

### Observed dialects — evidence, not the supported list

| package_manager | download + stage | staged-state query | key import | verified on | date |
|---|---|---|---|---|---|
<!-- No rows yet — unexercised against a live node. -->

---

## Rebooting into the upgrade

**Goal.** The node reboots exactly once into the staged transaction, applies
it, and comes back running the target release. The reboot happens only after
the admin's explicit confirmation, which is taken separately from the
confirmation of the target.

**Fact.** `system_facts.service_manager`, which must be systemd (the one hard
gate), and `system_facts.package_manager`. Offline application is a boot-time
feature of the service manager, and the package manager arms it.

**Deriving an unseen dialect.** The manager's **reboot-to-apply** operation
must:

1. **Arm** the staged transaction for the next boot. Under systemd this
   usually means a marker that pulls the system into a dedicated offline-update
   boot target.
2. **Reboot**.

A plain reboot of an unarmed stage boots straight back into the old release,
with the download wasted and nothing reported. So never substitute a plain
reboot when the manager has an operation that arms. When the manager arms and
reboots as separate operations, run the arm operation, confirm the marker
exists, then reboot through the service manager.

Before issuing it:
- record `boot_id` from § "The bundled upgrade probe";
- close the client's multiplexed SSH master for the node
  (`ssh -O exit` on its control path). Its socket dies with the box anyway,
  and a stale master makes the first reconnect hang.

Issue the operation as a detached one-shot (`nohup … &`), not a lingering
job. The session that issued it is about to be killed, and a lingering
sentinel can never be written.

**Verification.** § "Waiting for the node to return" sees a **different**
`boot_id`, and § "The node runs the target release" then holds. The same
`boot_id` means the box never rebooted. A different `boot_id` with the old
release still running means the box rebooted without applying the stage:
report it, check the staged-state query, and never retry the reboot without a
fresh confirmation.

**Record.** Journal the pre-reboot `boot_id`'s first 8 characters (enough to
tell two boots apart, not an identifier worth keeping), when the reboot was
issued, and how long the box took to answer again. Append the verified
reboot-to-apply idiom to the table below.

### Observed dialects — evidence, not the supported list

| package_manager | reboot-to-apply | arm marker | verified on | date |
|---|---|---|---|---|
<!-- No rows yet — unexercised against a live node. -->

---

## Waiting for the node to return

Only on the `on_client` surface. On the node itself, the agent's session ends
with the reboot. The admin reconnects and re-runs `/upgrade-node`, and the
command resumes on its journal evidence.

1. **Fresh connections only.** Every attempt connects without the
   multiplexed master (`-o ControlMaster=no -o ControlPath=none`) and with a
   short `ConnectTimeout` (10 s), using the same route preference as
   `node-exec` § "Running a one-shot node command — `NODE_RUN`": the tailnet
   first, then the fallback port.
2. **Schedule.** Wait 60 s after the reboot was issued, then try every 30 s.
   Applying a whole release offline is slow: allow **60 minutes** before
   giving up, and on an emulated architecture three times that. Each attempt
   only reads `boot_id` and `uptime_s`.
3. **The node is back** when it answers with a `boot_id` different from the
   recorded one. The tailnet daemon can come up after the SSH daemon, so
   answering on the fallback port first is normal.
4. **The node is not back** within the bound. Stop, but not as a failure: the
   staged entry is already off the box. Tell the admin that an offline
   upgrade shows its progress only on the console, and to look there. A
   re-run of `/upgrade-node` resumes at Phase 5 once the node answers. Never
   power-cycle the box from here. An offline upgrade cut off half-way is the
   one way this command can turn a slow box into a broken one.

While waiting, publish `admin-attention` once, if the node has notification
set up and the bound is about to pass. The message carries the node's name and
"upgrade reboot not back after <N> min", and nothing more.

---

## The node runs the target release

**Goal.** The node runs the confirmed target release, owes nothing within it,
and its profile and integrity record describe the box as it is now:
- `distro_version` and `system_facts` are re-probed and written;
- every active use-case's units are active again;
- the integrity database was rebuilt and its hash left the node.

**Fact.** This section derives nothing new. It reuses:
- `release_running` and the offered-releases idiom from § "Current and
  offered releases";
- the within-release query and reboot signal from
  `node-maintenance/references/maintenance-recipes.md` § "Outstanding OS
  package updates are applied";
- the fact probes of `bootstrap-node/references/hardening-recipes.md`
  § "System facts discovery" and the manager detection of its § "Package
  installation";
- the init, promote and check of its § "File integrity".

Run each from scratch: a major release can rename a manager generation, a
firewall tool or a MAC framework's mode. A fact carried over from before the
upgrade is the failure this section exists to prevent.

1. **Release.** `release_running` equals the confirmed target. The
   staged-state query reports `none`. The within-release query exits zero with
   nothing pending (run its refresh first; the new release's sources are
   new), and the reboot signal reads `no`.
2. **Facts.** Re-run every probe of § "System facts discovery" as the
   framework account with `sudo -n` (root login is off on a hardened node),
   plus the manager detection. Compare each value against `node.yaml` and
   write back the keys that changed, verbatim (open vocabulary). Then write
   `distro_version` from `release_running`, quoted. An `os_id` that changed is
   reported and never acted on: the profile's `distro` records, it never
   selects. `service_manager` no longer being systemd is a refusal finding,
   reported at the top.
3. **Use-cases.** Each `unit:<name>` of an active use-case reads `active`.
   A unit that does not is reported with the last lines of its user journal,
   on the admin's terminal only, and handed to `/audit-use-case`. The
   container engine may have moved a major version. Re-rendering quadlets is
   `/modify-use-case`'s decision after the audit, never this section's.
4. **Integrity database.** Only when `hardening.file_integrity` is
   `enabled`: run § "File integrity" exactly as written. Init under the
   lingering contract as `dd-upgrade-integrity`, promote, and require a clean
   first check. Hash the database (`sha256:`). Every system file in scope
   changed with the release, so comparing against the old database proves
   nothing. The new one is the only honest baseline.

**Verification.**
- Re-read `node.yaml` and confirm every written key parses and holds the
  probed value.
- Confirm `system_facts.detected` was set to today only after that write.
- Re-run the within-release query.
- Confirm the integrity check is clean against the database whose hash is
  about to be journaled.

**Record.**
- `node.yaml`: `distro_version`, the changed `system_facts` keys, and
  `system_facts.detected`.
- The verified journal entry: the changed keys (old → new), the integrity
  database path and its `sha256:` hash, and every unit that did not come back.

The verified journal entry is the record that
`node-maintenance/references/maintenance-recipes.md` § "Security audit"
recognises as a new integrity database. On its next sweep `/node-maintenance`
records a fresh security baseline, the way it does for a rebuilt box.

---

## The staged and verified journal entries

Both are `scope: node` entries, per `conventions/references/journal.md`,
with `trigger: /upgrade-node <args>`.

**Staged entry** — `YYYY-MM-DD-HHMM-upgrade-staged.md`, `outcome: partial`.
It is written, committed and pushed **before** `[decision:
upgrade-node.reboot]` is asked, so the record is off the box before the box
goes down. `## What was done` carries a first line that Phase 0 parses on a
re-run:

```
### staged: <release_running> → <target>
```

Below it: the pre-flight figures, the third-party sources reported, any
signing key imported (fingerprint only), and the `dd-upgrade-stage` exit code.
A declined reboot changes nothing in this entry. The decline is journaled by
the next run.

**Verified entry** — `YYYY-MM-DD-HHMM-upgrade-verified.md`. Its outcome:
- `success`: § "The node runs the target release" holds in full;
- `partial`: the release is right but a unit did not come back, or a fact
  probe returned `unknown`;
- `failed`: the node runs a different release than the target, or never
  answered and the admin abandoned the run.

`## What was done` carries:
- `### release: <old> → <new>`;
- `### facts: …`, listing the changed keys;
- `### integrity: <path> sha256:<hex>`;
- `### use-cases: …`.

The entry names the staged entry by filename.

**Resume rule** (Phase 0): a staged entry with no later `/upgrade-node`
entry for the same node means the run is unfinished. Never journal a root or
VM password, key material, a source address, or the raw machine id.

---

## What this file does NOT do

- **Detect when a release leaves its support window.** Reporting that is a
  maintenance-posture question, and the posture catalog does not carry it.
- **Upgrade in place, on a running system.** Only staged, offline-applied
  release upgrades are in scope (§ "The release is downloaded and staged").
- **Roll back.** A release upgrade that applied cannot be reversed by the
  package manager in any supported way. Recovery from a box that no longer
  boots is the admin's, from the console, and then `/rebuild-node`.
- **Disable or re-point a source**, or edit any configuration the release
  ships. The admin decides what happens to a third-party source that does
  not follow the release.
- **Re-base the security audit.** It records the new integrity database's
  hash. The baseline is `/node-maintenance`'s, on its next sweep.
