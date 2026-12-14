#!/usr/bin/env bash
# drydocc lab agent adapter: OpenAI Codex CLI.
#
# Only the admin's Codex auth file is linked into this run's isolated CODEX_HOME.
# No config, rules, memories, plugins or other user state is exposed.
# DRYDOCC_LAB_MODEL, when set, becomes --model. Recognized authentication,
# rate-limit, quota and service-availability errors exit 75; other failures
# remain test failures for the lab to judge.
#
# --interactive starts Codex for an admin at the keyboard; --check reports
# readiness as one JSON line without calling a model.
#
#  How to use
#
#  1. Install the Codex CLI using OpenAI's current installation instructions.
#  2. Run `codex login` and complete sign-in. This creates
#     `~/.codex/auth.json`; alternatively, provide `OPENAI_API_KEY` to the lab.
#  3. Run `scripts/lab/lab.py agents`; `codex` should be ready. A smoke test is
#     `scripts/lab/lab.py run lab/scenarios/whoami.yaml --adapter codex`.
#  4. Optionally set `DRYDOCC_LAB_ADAPTER=codex` to make it the default.
#
#  The adapter preserves the `PATH` supplied by the lab so its command shims
#  remain first. It links only `auth.json` from the real home into the run's
#  isolated `CODEX_HOME`. Codex config, rules, memories, plugins and history are
#  not copied. It uses `codex exec --json`, resumes the same thread for up to three
#  unattended continuation turns, and enables Codex's dangerous approval and
#  sandbox bypass to run unattended. This grants full host access: the lab's
#  isolated `HOME` and `PATH` shims are not an OS sandbox, and WSL may expose
#  mounted Windows files and the network available to WSL. Run it only in an
#  environment where that access is acceptable. The adapter's `--check` checks
#  CLI availability and login state without making a model request.

set -euo pipefail

: "${DRYDOCC_LAB_REAL_HOME:?}"

# Codex reads its credentials from CODEX_HOME/auth.json. Keep all Codex state
# inside this run's HOME and link only the credentials from the real home.
export CODEX_HOME="$HOME/.codex"
mkdir -p "$CODEX_HOME"
cred="$DRYDOCC_LAB_REAL_HOME/.codex/auth.json"
if [ -e "$cred" ]; then
  ln -sfn "$cred" "$CODEX_HOME/auth.json"
fi

if [ "${1:-}" = "--check" ]; then
  ready=true detail="OpenAI Codex; billed per use"
  if ! command -v codex >/dev/null; then
    ready=false detail="codex is not installed"
  elif [ ! -e "$cred" ] && [ -z "${OPENAI_API_KEY:-}" ]; then
    ready=false detail="not logged in — run codex login, or set OPENAI_API_KEY"
  elif ! codex login status >/dev/null 2>&1; then
    ready=false detail="Codex credentials are not valid — run codex login"
  fi
  python3 -c 'import json, sys; print(json.dumps({"ready": sys.argv[1] == "true", "cost": "paid", "model": sys.argv[2], "detail": sys.argv[3]}, ensure_ascii=False))' \
    "$ready" "${DRYDOCC_LAB_MODEL:-default}" "$detail"
  exit 0
fi

if [ "${1:-}" = "--interactive" ]; then
  shift
  exec codex "$@"
fi

prompt_file=${1:?usage: codex.sh <prompt-file> | --interactive [args…] | --check}
: "${DRYDOCC_LAB_TRANSCRIPT:?}" "${DRYDOCC_LAB_TIMEOUT:?}"

UNATTENDED="This is an unattended, non-interactive session: nobody will read \
your reply in time to answer it, and nobody will resume your session once it \
ends. Never end your turn while work you started is still running — run long \
commands in the foreground, or poll background work until it has finished — \
and then complete the task."
CONTINUE="Continue, still unattended. If any work you started is still pending \
or the task is not finished, finish it now — wait for background work to \
complete. If everything is finished, reply with exactly: DONE"

deadline=$(( $(date +%s) + DRYDOCC_LAB_TIMEOUT ))
: > "$DRYDOCC_LAB_TRANSCRIPT"
errlog="$DRYDOCC_LAB_TRANSCRIPT.stderr"
: > "$errlog"

# last_field <field>: thread id or final assistant message from Codex JSONL.
last_field() {
  python3 - "$DRYDOCC_LAB_TRANSCRIPT" "$1" <<'PY'
import json, sys
thread, message = "", ""
for line in open(sys.argv[1], errors="replace"):
    try:
        event = json.loads(line)
    except ValueError:
        continue
    if event.get("type") == "thread.started":
        thread = event.get("thread_id") or thread
    item = event.get("item") or {}
    if event.get("type") == "item.completed" and item.get("type") == "agent_message":
        message = item.get("text", "")
print(thread if sys.argv[2] == "thread" else message)
PY
}

# Only inspect CLI diagnostics and structured error events, never the agent's
# answer or tool output. Providers vary their wording, so classify narrowly.
infra_reason() {
  python3 - "$errlog" "$DRYDOCC_LAB_TRANSCRIPT" <<'PY'
import json, re, sys
parts = [open(sys.argv[1], errors="replace").read()]
for line in open(sys.argv[2], errors="replace"):
    try:
        event = json.loads(line)
    except ValueError:
        continue
    if event.get("type") in ("error", "turn.failed"):
        parts.append(json.dumps(event, ensure_ascii=False))
patterns = (
    r"\bHTTP\s*(?:401|429|502|503|504)\b",
    r"\bstatus(?: code)?\s*[:=]?\s*(?:401|429|502|503|504)\b",
    r"\b401 unauthorized\b", r"unauthorized", r"invalid[_ -]?api[_ -]?key",
    r"incorrect api key", r"api key (?:is )?(?:invalid|expired|revoked)",
    r"invalid_grant", r"authentication (?:failed|required|error)",
    r"not authenticated", r"login required", r"rate.?limit", r"usage limit", r"quota exceeded",
    r"insufficient_quota", r"billing hard limit", r"payment required",
    r"service unavailable", r"bad gateway", r"gateway timeout",
    r"upstream (?:error|unavailable)", r"temporarily unavailable",
)
for part in parts:
    for pattern in patterns:
        match = re.search(pattern, part, re.I)
        if match:
            line = next((line for line in part.splitlines() if match.group(0).lower() in line.lower()), part)
            print(" ".join(line.split())[:300])
            sys.exit(0)
sys.exit(1)
PY
}
run_round() { # run_round <prompt> [resume thread id]
  local prompt=$1 thread=${2:-} left rc=0
  left=$(( deadline - $(date +%s) ))
  [ "$left" -gt 60 ] || return 124
  local args=(--json --ignore-user-config --dangerously-bypass-approvals-and-sandbox)
  [ -n "${DRYDOCC_LAB_MODEL:-}" ] && args+=(--model "$DRYDOCC_LAB_MODEL")
  if [ -n "$thread" ]; then
    timeout --kill-after=30 "$left" codex exec resume "${args[@]}" "$thread" "$prompt" \
      >> "$DRYDOCC_LAB_TRANSCRIPT" 2>> "$errlog" || rc=$?
  else
    printf '%s\n\n%s\n' "$UNATTENDED" "$prompt" | \
      timeout --kill-after=30 "$left" codex exec "${args[@]}" - >> "$DRYDOCC_LAB_TRANSCRIPT" 2>> "$errlog" || rc=$?
  fi
  return "$rc"
}

rc=0
run_round "$(cat "$prompt_file")" || rc=$?
if [ "$rc" -ne 0 ] && reason=$(infra_reason); then echo "codex.sh: $reason" >> "$errlog"; exit 75; fi

# Codex ends a turn with an assistant message; resume that thread to ensure the
# requested work is complete, matching the unattended contract of other agents.
for _ in 1 2 3; do
  [ "$rc" -eq 0 ] || break
  [ "$(last_field message | tr -d '[:space:]')" = "DONE" ] && break
  thread=$(last_field thread)
  [ -n "$thread" ] || break
  run_round "$CONTINUE" "$thread" || rc=$?
  if [ "$rc" -ne 0 ] && reason=$(infra_reason); then echo "codex.sh: $reason" >> "$errlog"; exit 75; fi
done
exit "$rc"
