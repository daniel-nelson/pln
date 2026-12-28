#!/usr/bin/env bash
# tests/compact-check.sh — bin/pln-compact-check and bin/pln-context-size
# against scratch transcripts.
#
# The transcript lines below are cut-down copies of the records Claude Code
# writes: a router load is a user record carrying the router heading, a
# compaction is a system record with subtype compact_boundary, and the copies
# that follow a compaction (the summary, the re-attached skill, a request
# snapshot) carry the heading too without being a load.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
BIN="$ROOT/bin/pln-compact-check"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/pln-compact-test.XXXXXX")"
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
export TMPDIR="$WORK/tmp"
mkdir -p "$TMPDIR"

fail() { echo "FAIL: $*" >&2; exit 1; }

HEADING='# pln — personal planning workflow'
LOAD='{"type":"user","message":{"role":"user","content":[{"type":"text","text":"Base directory for this skill: /x/pln\n\n'"$HEADING"'\n"}]}}'
READ='{"type":"user","message":{"role":"user","content":[{"tool_use_id":"t1","type":"tool_result","content":"7\t'"$HEADING"'\n"}]}}'
BOUNDARY='{"type":"system","subtype":"compact_boundary","content":"Conversation compacted"}'
SUMMARY='{"type":"user","isCompactSummary":true,"message":{"role":"user","content":"Summary: ran '"$HEADING"'"}}'
ATTACH='{"type":"attachment","attachment":{"type":"invoked_skills","skills":[{"name":"pln","content":"'"$HEADING"'"}]}}'
BLOB='{"type":"api-request-blob","content":[{"type":"text","text":"'"$HEADING"'"}]}'
PROMPT='{"type":"user","message":{"role":"user","content":"c"}}'

transcript() { # transcript <record>... — writes a fresh transcript, prints its path
  local f r
  f="$(mktemp "$WORK/t.XXXXXX")"
  for r in "$@"; do printf '%s\n' "$r" >> "$f"; done
  printf '%s' "$f"
}
run() { # run <transcript-path> — the hook's stdout; fails the test on non-zero
  local out rc=0
  out="$(printf '{"session_id":"s","transcript_path":"%s","hook_event_name":"UserPromptSubmit","prompt":"c"}' "$1" | "$BIN")" || rc=$?
  [ "$rc" -eq 0 ] || fail "pln-compact-check exited $rc; a UserPromptSubmit hook must never block"
  printf '%s' "$out"
}
fires() { [ -n "$(run "$1")" ] || fail "$2"; }
silent() { [ -z "$(run "$1")" ] || fail "$2"; }

[ -x "$BIN" ] || fail "bin/pln-compact-check is missing or not executable"

# Malformed or absent input is silence, never an error.
out="$(printf 'not json' | "$BIN")" || fail "garbage stdin made the hook exit non-zero"
[ -z "$out" ] || fail "garbage stdin produced output"
silent "$WORK/missing.jsonl" "a transcript that does not exist produced output"

# No compaction since the load: nothing to recover.
silent "$(transcript "$LOAD" "$PROMPT")" "an uncompacted session produced output"

# A compaction before pln was ever loaded is none of pln's business.
silent "$(transcript "$BOUNDARY" "$SUMMARY" "$LOAD" "$PROMPT")" \
  "a compaction that predates the load produced output"

# A compaction after the load fires once, naming the router to read, and is
# silent on every later prompt.
t="$(transcript "$LOAD" "$PROMPT" "$BOUNDARY" "$SUMMARY" "$ATTACH" "$BLOB" "$PROMPT")"
first="$(run "$t")"
[ -n "$first" ] \
  || fail "a compaction after the load was not announced; the summary, re-attached copy or request snapshot was taken for a load"
printf '%s' "$first" | grep -qF "$ROOT/SKILL.md with the Read tool, the whole file" \
  || fail "the announcement does not name the whole-file Read of $ROOT/SKILL.md"
printf '%s' "$first" | grep -qF 'ask it again in full' \
  || fail "the announcement does not cover the question the compaction hid"
silent "$t" "the same compaction was announced twice"

# A second compaction is a new one.
printf '%s\n%s\n' "$BOUNDARY" "$PROMPT" >> "$t"
fires "$t" "a second compaction after the first announcement was not announced"
silent "$t" "the second compaction was announced twice"

# Reading the router after the compaction is the recovery; nothing to say.
silent "$(transcript "$LOAD" "$BOUNDARY" "$SUMMARY" "$ATTACH" "$READ" "$PROMPT")" \
  "a session that re-read the router after compacting was told to re-read it"

# Separate sessions keep separate state.
a="$(transcript "$LOAD" "$BOUNDARY" "$PROMPT")"
b="$(transcript "$LOAD" "$BOUNDARY" "$PROMPT")"
fires "$a" "session a was not announced"
fires "$b" "session b was silenced by session a's state"

# State it cannot keep private means silence, not repetition: another user's
# planted directory, a symlink, or one open to group or other.
state="$TMPDIR/pln-compact-$(id -u)"
rm -rf "$state"
mkdir -m 755 "$state"
silent "$(transcript "$LOAD" "$BOUNDARY" "$PROMPT")" "a group/other-readable state dir was used"
rm -rf "$state"
mkdir -m 700 "$WORK/elsewhere"
ln -s "$WORK/elsewhere" "$state"
silent "$(transcript "$LOAD" "$BOUNDARY" "$PROMPT")" "a symlinked state dir was used"
rm -f "$state"
mkdir -m 500 "$state"
silent "$(transcript "$LOAD" "$BOUNDARY" "$PROMPT")" \
  "a state dir it could not write was used; the announcement would repeat on every prompt"
chmod 700 "$state"

# ─── bin/pln-context-size ────────────────────────────────────────────────────
SIZE="$ROOT/bin/pln-context-size"
[ -x "$SIZE" ] || fail "bin/pln-context-size is missing or not executable"
export CLAUDE_CONFIG_DIR="$WORK/claude"
mkdir -p "$CLAUDE_CONFIG_DIR/projects/-a" "$CLAUDE_CONFIG_DIR/projects/-b"
usage() { # usage <sidechain> <input> <created> <read>
  printf '{"isSidechain":%s,"type":"assistant","message":{"content":[{"type":"text","text":"x"}],"usage":{"input_tokens":%s,"cache_creation_input_tokens":%s,"cache_read_input_tokens":%s,"output_tokens":999999,"cache_creation":{"ephemeral_1h_input_tokens":%s},"iterations":[{"input_tokens":7}]}}}' "$1" "$2" "$3" "$4" "$3"
}
session() { # session <project> <id> <record>...
  local f="$CLAUDE_CONFIG_DIR/projects/$1/$2.jsonl" r
  shift 2
  : > "$f"
  for r in "$@"; do printf '%s\n' "$r" >> "$f"; done
}
size_is() { # size_is <session-id> <tokens> <yes|no> <message>
  local out rc=0
  out="$(CLAUDE_CODE_SESSION_ID="$1" "$SIZE")" || rc=$?
  [ "$rc" -eq 0 ] || fail "pln-context-size exited $rc: $4"
  [ "$out" = "CONTEXT_TOKENS=$2
SUGGEST_COMPACT=$3" ] || fail "$4 (got: $out)"
}

# The threshold, from the three input fields together and nothing else.
session -a s1 "$(usage false 1 1 1)" "$(usage false 2 9998 240000)"
size_is s1 250000 yes "a conversation at the threshold was not measured or not suggested"
session -a s2 "$(usage false 2 9997 240000)"
size_is s2 249999 no "a conversation under the threshold was suggested"
# Neither a subagent's size nor a zero record is the conversation's.
session -a s3 "$(usage false 0 1000 9000)" "$(usage true 0 0 900000)" "$(usage false 0 0 0)"
size_is s3 10000 no "a subagent or an empty usage record was taken for the conversation's size"
# What was there before a compaction is gone.
session -a s4 "$(usage false 0 0 400000)" "$BOUNDARY" "$SUMMARY"
size_is s4 unknown no "the size from before a compaction was reported after it"
session -a s5 "$(usage false 0 0 400000)" "$BOUNDARY" "$(usage false 0 0 130000)"
size_is s5 130000 no "a compacted conversation was measured from before the compaction"
# The newest of two transcripts for one session.
session -a s6 "$(usage false 0 0 300000)"
session -b s6 "$(usage false 0 0 5000)"
touch -t 202001010000 "$CLAUDE_CONFIG_DIR/projects/-a/s6.jsonl"
size_is s6 5000 no "an older transcript of the same session was measured"
# Nothing to read is an answer, never an error.
size_is missing unknown no "a session with no transcript was not unknown"
size_is '' unknown no "an unset session id was not unknown"
size_is '../-a/s1' unknown no "a session id was used as a path"
CLAUDE_CONFIG_DIR="$WORK/none" size_is s1 unknown no "a missing config dir was not unknown"

echo "OK"
