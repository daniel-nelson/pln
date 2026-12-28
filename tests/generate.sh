#!/usr/bin/env bash
# tests/generate.sh — regression check for bin/pln-generate.
#
# The generator is the one piece of real logic the host seam adds, and the
# property the whole design rests on is an *absence*: the copy of a skill a
# model reads must contain its own host's mechanics and nothing addressed to the
# other host. So every case here asserts both directions — what is present and
# what must not be.
#
# Two halves:
#
#   1. Fixtures. A throwaway repo with its own src/ tree exercises the three
#      directives, the src/shared/ fallback for an include, the generated-by
#      banner, nested targets, --list, --clean, and every error path, without
#      depending on the real skill text.
#   2. The real sources. Both hosts are generated into temp dirs and grepped for
#      the other host's mechanics, for leftover directives, and for the
#      placeholder text that means nothing was built.
#
# Needs no network, no Codex install, and never writes to the working tree.
#
# Run:  bash tests/generate.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BIN="$REPO_DIR/bin/pln-generate"

tracked_target_status_before=""
tracked_target_fingerprint_before=""
if [ -d "$REPO_DIR/.git" ]; then
  tracked_targets_before="$(git -C "$REPO_DIR" ls-files -- $("$BIN" --list))"
  if [ -n "$tracked_targets_before" ]; then
    tracked_target_status_before="$(git -C "$REPO_DIR" status --porcelain -- $tracked_targets_before)"
    while IFS= read -r target; do
      tracked_target_fingerprint_before="$tracked_target_fingerprint_before$target $(git -C "$REPO_DIR" hash-object "$target")
"
    done <<< "$tracked_targets_before"
  fi
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/pln-generate-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

has() { grep -qF -- "$2" "$1" || fail "$3"; }
hasnt() { grep -qF -- "$2" "$1" && fail "$3"; return 0; }
appears_before() { # appears_before <file> <first text> <second text> <description>
  local f="$1" first="$2" second="$3" what="$4" first_line second_line
  first_line="$(awk -v needle="$first" 'index($0, needle) { print NR; exit }' "$f")"
  second_line="$(awk -v needle="$second" 'index($0, needle) { print NR; exit }' "$f")"
  [ -n "$first_line" ] && [ -n "$second_line" ] && [ "$first_line" -lt "$second_line" ] \
    || fail "$what"
}
has_one_trailing_newline() { # has_one_trailing_newline <file> <description>
  local f="$1" what="$2" last penultimate
  [ -s "$f" ] || fail "$what is empty"
  last="$(tail -c 1 "$f" | od -An -t u1 | tr -d '[:space:]')"
  penultimate="$(tail -c 2 "$f" | head -c 1 | od -An -t u1 | tr -d '[:space:]')"
  [ "$last" = "10" ] || fail "$what does not end in a newline"
  [ "$penultimate" != "10" ] || fail "$what ends with an extra blank line"
}

# ─── a throwaway repo the generator can be pointed at ─────────────────────────
# bin/pln-generate resolves its sources relative to its own location, so a copy
# in a fixture tree reads that tree's src/ and nothing of the real one.
new_repo() { # new_repo <dir>
  local d="$1"
  mkdir -p "$d/bin" "$d/src/hosts/claude" "$d/src/hosts/codex"
  cp "$BIN" "$d/bin/pln-generate"
  printf 'TOOL=Workflow\nAMPER=stays & literal\n' > "$d/src/hosts/claude/vars"
  printf 'TOOL=codex exec\nAMPER=stays & literal\n' > "$d/src/hosts/codex/vars"
}

R="$WORK/fixture"
new_repo "$R"

printf 'Claude greeting fragment.\nIt calls {{TOOL}}.\n' > "$R/src/hosts/claude/greeting.md"
printf 'Codex greeting fragment.\nIt calls {{TOOL}}.\n' > "$R/src/hosts/codex/greeting.md"

# src/shared/ holds a fragment whose text is the same on both hosts, so a
# passage two skills share lives in one file. A same-named host fragment wins:
# `greeting` below exists in both places and only the host copy may appear.
mkdir -p "$R/src/shared"
printf 'Shared farewell fragment.\nIt also calls {{TOOL}}.\n' > "$R/src/shared/farewell.md"
printf 'Shared greeting fragment — must never win.\n' > "$R/src/shared/greeting.md"

cat > "$R/src/SKILL.core.md" <<'CORE'
---
name: fixture
---

# Fixture skill

<!-- pln:include greeting -->

<!-- pln:include farewell -->

<!-- pln:only claude -->
Claude-only body: spawn the item agent with the Workflow tool.
<!-- pln:endonly -->
<!-- pln:only codex -->
Codex-only body: spawn the item agent with bin/pln-codex-agent.
<!-- pln:endonly -->

Shared tail, and an ampersand that {{AMPER}}.
CORE

mkdir -p "$R/src/nested"
cat > "$R/src/nested/OTHER.core.md" <<'CORE'
---
name: fixture-nested
---
Nested target for {{TOOL}}.
Generated output root: {{OUTPUT_ROOT}}.
CORE

# ─── --list names every target, relative and sorted ───────────────────────────
list="$("$R/bin/pln-generate" --list)"
[ "$list" = "$(printf 'SKILL.md\nnested/OTHER.md')" ] \
  || fail "--list printed: $list"

# ─── a claude build: own mechanics in, the other host's out ───────────────────
out_c="$WORK/out-claude"
"$R/bin/pln-generate" --host claude --out-dir "$out_c" >/dev/null
f="$out_c/SKILL.md"
has "$f" 'Claude greeting fragment.' "claude build lost its fragment"
has "$f" 'It calls Workflow.' "{{TOOL}} was not substituted inside a fragment"
has "$f" 'Claude-only body' "claude build lost its pln:only block"
has "$f" 'Shared tail' "claude build lost the shared body"
has "$f" 'an ampersand that stays & literal' "a & in a vars value was mangled"
has "$f" 'Shared farewell fragment.' "the shared fragment did not resolve for claude"
has "$f" 'It also calls Workflow.' "{{TOOL}} was not substituted inside a shared fragment"
hasnt "$f" 'must never win' "a shared fragment beat the claude fragment of the same name"
hasnt "$f" 'Codex greeting fragment.' "the codex fragment leaked into the claude build"
hasnt "$f" 'Codex-only body' "the codex pln:only block leaked into the claude build"
hasnt "$f" 'pln-codex-agent' "codex mechanics leaked into the claude build"

# ─── a codex build: the mirror image ──────────────────────────────────────────
out_x="$WORK/out-codex"
"$R/bin/pln-generate" --host codex --out-dir "$out_x" >/dev/null
f="$out_x/SKILL.md"
has "$f" 'Codex greeting fragment.' "codex build lost its fragment"
has "$f" 'It calls codex exec.' "{{TOOL}} was not substituted for codex"
has "$f" 'Codex-only body' "codex build lost its pln:only block"
has "$f" 'Shared tail' "codex build lost the shared body"
has "$f" 'Shared farewell fragment.' "the shared fragment did not resolve for codex"
has "$f" 'It also calls codex exec.' "{{TOOL}} was not substituted inside a shared fragment"
hasnt "$f" 'must never win' "a shared fragment beat the codex fragment of the same name"
hasnt "$f" 'Claude greeting fragment.' "the claude fragment leaked into the codex build"
hasnt "$f" 'Claude-only body' "the claude pln:only block leaked into the codex build"
hasnt "$f" 'Workflow' "claude mechanics leaked into the codex build"

# ─── nested targets land at the same relative path ────────────────────────────
[ -f "$out_x/nested/OTHER.md" ] || fail "a nested target was not written under out-dir"
has "$out_x/nested/OTHER.md" 'Nested target for codex exec.' "nested target not rendered"
out_x_abs="$(cd "$out_x" && pwd -P)"
has "$out_x/nested/OTHER.md" "Generated output root: $out_x_abs." \
  "nested target did not receive the absolute generated output root"

# ─── the banner is stamped, and after the frontmatter ─────────────────────────
for f in "$out_c/SKILL.md" "$out_x/SKILL.md"; do
  [ "$(sed -n 1p "$f")" = "---" ] || fail "$f does not start with YAML frontmatter"
  [ "$(sed -n 3p "$f")" = "---" ] || fail "$f banner displaced the frontmatter"
  has "$f" 'Generated by bin/pln-generate' "$f carries no generated-by banner"
  has "$f" 'Edit src/ and run ./setup' "$f banner does not say where to edit"
done
grep -qF 'for the claude host' "$out_c/SKILL.md" || fail "banner names the wrong host"
grep -qF 'for the codex host' "$out_x/SKILL.md" || fail "banner names the wrong host"

# ─── no directive survives into the output ────────────────────────────────────
for f in "$out_c/SKILL.md" "$out_x/SKILL.md" "$out_x/nested/OTHER.md"; do
  for d in 'pln:include' 'pln:only' 'pln:endonly' '{{'; do
    hasnt "$f" "$d" "unconsumed '$d' left in $f"
  done
done

# ─── error paths: non-zero exit, and the target left untouched ────────────────
# Each case gets its own single-target repo so the failure is unambiguous.
bad_repo() { # bad_repo <name> <core-body...>  → prints the repo dir
  local d="$WORK/bad-$1"
  new_repo "$d"
  printf 'Codex greeting fragment.\n' > "$d/src/hosts/codex/greeting.md"
  printf 'Claude greeting fragment.\n' > "$d/src/hosts/claude/greeting.md"
  cat > "$d/src/SKILL.core.md"
  printf '%s' "$d"
}

expect_fail() { # expect_fail <repo> <description> <args...>
  local d="$1" what="$2"; shift 2
  local target="$d/SKILL.md" rc=0
  printf 'sentinel\n' > "$target"
  "$d/bin/pln-generate" "$@" >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || fail "$what exited 0 (expected non-zero)"
  [ "$(cat "$target")" = "sentinel" ] || fail "$what overwrote the target file"
}

d="$(bad_repo missing-fragment <<'CORE'
---
name: x
---
<!-- pln:include nowhere -->
CORE
)"
expect_fail "$d" "an include of a fragment that does not exist" --host codex --out-dir "$d"

# A name absent from both folders fails loudly, and the message names both, so
# the reader knows the shared fallback was tried too.
err="$("$d/bin/pln-generate" --host codex --out-dir "$d" 2>&1 >/dev/null || true)"
case "$err" in
  *"src/hosts/codex"*) ;;
  *) fail "the missing-fragment error does not name the host folder: $err" ;;
esac
case "$err" in
  *"src/shared"*) ;;
  *) fail "the missing-fragment error does not name the shared folder: $err" ;;
esac

d="$(bad_repo unclosed <<'CORE'
---
name: x
---
<!-- pln:only codex -->
body
CORE
)"
expect_fail "$d" "an unclosed pln:only block" --host codex --out-dir "$d"

d="$(bad_repo stray-end <<'CORE'
---
name: x
---
<!-- pln:endonly -->
CORE
)"
expect_fail "$d" "a pln:endonly with no pln:only" --host codex --out-dir "$d"

d="$(bad_repo nested-only <<'CORE'
---
name: x
---
<!-- pln:only codex -->
<!-- pln:only claude -->
<!-- pln:endonly -->
<!-- pln:endonly -->
CORE
)"
expect_fail "$d" "a nested pln:only block" --host codex --out-dir "$d"

d="$(bad_repo malformed <<'CORE'
---
name: x
---
<!-- pln:include two words -->
CORE
)"
expect_fail "$d" "a pln:include with a malformed argument" --host codex --out-dir "$d"

d="$(bad_repo no-frontmatter <<'CORE'
# A core file with no YAML frontmatter
CORE
)"
expect_fail "$d" "a core file with nowhere to stamp the banner" --host codex --out-dir "$d"

# An unknown host, and no host at all, are both refused before anything is read.
d="$(bad_repo no-host <<'CORE'
---
name: x
---
body
CORE
)"
expect_fail "$d" "an unknown host" --host solaris --out-dir "$d"
expect_fail "$d" "no host at all" --out-dir "$d"
rm -rf "$d/src/hosts/codex"
expect_fail "$d" "a host with no fragment directory" --host codex --out-dir "$d"

# ─── --clean puts the tracked placeholders back ───────────────────────────────
# This is what keeps an upgrade's `git stash` from seeing a permanently-modified
# tracked file, so it is worth a real git checkout rather than a mock.
G="$WORK/gitrepo"
new_repo "$G"
printf 'Claude greeting fragment.\n' > "$G/src/hosts/claude/greeting.md"
cat > "$G/src/SKILL.core.md" <<'CORE'
---
name: x
---
<!-- pln:include greeting -->
CORE
printf -- '---\nname: x\n---\nplaceholder, run ./setup\n' > "$G/SKILL.md"
git -C "$G" init -q
git -C "$G" add -A
git -C "$G" -c user.name=t -c user.email=t@example.com commit -qm init
"$G/bin/pln-generate" claude >/dev/null
grep -qF 'placeholder, run ./setup' "$G/SKILL.md" && fail "generate did not overwrite the placeholder"
[ -n "$(git -C "$G" status --porcelain SKILL.md)" ] || fail "generate left SKILL.md unmodified in git"
"$G/bin/pln-generate" --clean
grep -qF 'placeholder, run ./setup' "$G/SKILL.md" || fail "--clean did not restore the placeholder"
[ -z "$(git -C "$G" status --porcelain SKILL.md)" ] || fail "--clean left a dirty tree"
has_one_trailing_newline "$G/SKILL.md" "--clean fixture placeholder"

# Exercise the real recursive target list and tracked placeholders in an
# isolated checkout. This catches malformed shipped stubs that a one-target
# fixture cannot: --clean restores the committed bytes, so every real target
# must itself carry exactly one trailing newline.
GC="$WORK/real-clean"
mkdir -p "$GC/bin"
cp "$BIN" "$GC/bin/pln-generate"
cp -R "$REPO_DIR/src" "$GC/src"
while IFS= read -r target; do
  mkdir -p "$GC/$(dirname "$target")"
  cp "$REPO_DIR/$target" "$GC/$target"
done < <("$BIN" --list)
git -C "$GC" init -q
git -C "$GC" add -A
git -C "$GC" -c user.name=t -c user.email=t@example.com commit -qm init
"$GC/bin/pln-generate" codex >/dev/null
"$GC/bin/pln-generate" --clean
while IFS= read -r target; do
  has_one_trailing_newline "$GC/$target" "--clean real placeholder $target"
done < <("$GC/bin/pln-generate" --list)

# Outside a git checkout --clean has nothing to restore, and says so rather than
# failing the install that called it.
N="$WORK/nogit"
new_repo "$N"
cat > "$N/src/SKILL.core.md" <<'CORE'
---
name: x
---
body
CORE
"$N/bin/pln-generate" --clean 2>/dev/null || fail "--clean outside a git checkout exited non-zero"

# ─── the real sources, both hosts ─────────────────────────────────────────────
# The fixtures above prove the mechanism; these prove the shipped text actually
# splits. Generated into temp dirs — the working tree is never written to.
real_c="$WORK/real-claude"
real_x="$WORK/real-codex"
"$BIN" --host claude --out-dir "$real_c" >/dev/null
"$BIN" --host codex --out-dir "$real_x" >/dev/null

targets="$("$BIN" --list)"
[ -n "$targets" ] || fail "the real sources declare no targets"
printf '%s\n' "$targets" | grep -qxF 'pln-simplify/SKILL.md' \
  || fail 'the real target list omits pln-simplify/SKILL.md'
printf '%s\n' "$targets" | grep -qxF 'one-by-one/SKILL.md' \
  || fail 'the real target list omits one-by-one/SKILL.md'
printf '%s\n' "$targets" | grep -qxF 'auto-pln/SKILL.md' \
  || fail 'the real target list omits auto-pln/SKILL.md'

while IFS= read -r t; do
  for f in "$real_c/$t" "$real_x/$t"; do
    [ -f "$f" ] || fail "$t was not generated"
    has_one_trailing_newline "$f" "generated target $f"
    has "$f" 'Generated by bin/pln-generate' "$f carries no generated-by banner"
    hasnt "$f" 'not built yet' "$f still holds the placeholder text"
    for d in 'pln:include' 'pln:only' 'pln:endonly' '{{'; do
      hasnt "$f" "$d" "unconsumed '$d' left in $f"
    done
  done

  # Claude mechanics that must never reach a Codex build.
  for term in Workflow PushNotification ToolSearch resumeFromRunId agentType \
    CLAUDE_SKILL_DIR 'Skill tool'; do
    hasnt "$real_x/$t" "$term" "'$term' leaked into the codex build of $t"
  done

  # Codex mechanics that must never reach a Claude build. `codex exec` itself is
  # not on this list: pln-pr's opt-in cross-model review pass calls it on Claude
  # too, deliberately and read-only.
  for term in pln-codex-agent CODEX_HOME 'codex exec resume' workspace-write; do
    hasnt "$real_c/$t" "$term" "'$term' leaked into the claude build of $t"
  done
done <<< "$targets"

# Each build must actually carry its own host's spawn mechanism, or the absence
# checks above would pass on an empty file.
has "$real_c/SKILL.md" 'Workflow' "the claude build has no Workflow mechanics"
has "$real_x/SKILL.md" 'pln-codex-agent' "the codex build has no Codex agent mechanics"
for host_out in "$real_c" "$real_x"; do
  host_out="$(cd "$host_out" && pwd -P)"
  simplify="$host_out/pln-simplify/SKILL.md"
  has "$simplify" 'name: pln-simplify' 'pln-simplify frontmatter name/path disagree'
  has "$simplify" 'architecture decluttering' 'pln-simplify trigger metadata lost natural-language requests'
  has "$simplify" 'nothing worth changing' 'pln-simplify lost the valid clean-assessment outcome'
  has "$simplify" "$host_out/SKILL.md" 'pln-simplify duplicated the root lifecycle router'
  has "$simplify" 'phases/pln/implementation.md' 'pln-simplify duplicated the implementation lifecycle'
  has "$simplify" 'phases/pln/blocker.md' 'pln-simplify duplicated blocker handling'
  has "$simplify" 'phases/pln-simplify/map-synthesize.md' 'pln-simplify lost its mapping specialization'
  has "$simplify" 'phases/pln-simplify/verify-record.md' 'pln-simplify lost success recording'
  behavior_owner="$host_out/src/workers/behavior-preservation.md"
  has "$simplify" "$behavior_owner" 'pln-simplify lost the absolute installed behavior-preservation owner'
  has "$simplify" 'complete canonical `Safety disposition` is `admit`' \
    'pln-simplify lost its canonical pre-outline admission boundary'
  has "$simplify" 'every required conjunct is `pass`' \
    'pln-simplify admits an incompletely proven simplification'
  has "$simplify" 'Missing, unknown, incomplete, malformed, or non-`admit` proof retains the surface.' \
    'pln-simplify lost its fail-closed retention rule'
  has "$simplify" 'If no candidate clears that gate, `nothing worth changing` is a successful outcome.' \
    'pln-simplify lost its no-churn success outcome'
  hasnt "$simplify" '- Baseline suite/outcome:' \
    'pln-simplify duplicated the detailed behavior-preservation policy'
  appears_before "$simplify" '## Simplification admission gate' '## Phase router' \
    'pln-simplify does not load the admission gate before phase routing'
done
has "$real_c/phases/pln/implementation.md" 'commit owner: coordinator' \
  "the claude build lost coordinator-owned item checkpoints"
has "$real_x/phases/pln/implementation.md" 'commit owner: coordinator' \
  "the codex build lost coordinator-owned item commits"
# A worker's doubt has a reader: the checkpoint records what was done about it
# before the item commits, rather than reading STATUS: complete as a pass.
for f in "$real_c/phases/pln/implementation.md" "$real_x/phases/pln/implementation.md"; do
  has "$f" 'A doubt in a validated result is settled before its item checkpoints' \
    "$f commits an item whose worker reported a doubt without settling it"
  has "$f" 'A doubt about whether the item'"'"'s own acceptance criteria hold is resolved or asked, never filed' \
    "$f lets a doubt about the item's own criteria be filed away"
done

# Native orchestration contracts are deliberately tested by current surface,
# not by historical feature flags or tool names. Claude's sequential item loop
# needs an addressable background Agent so a blocker can continue through
# SendMessage; Workflow stays for true fan-out. Codex continuation starts a new
# turn on the same idle agent, through whichever tool set the session exposes
# (the table in the spawn fragment). Nested CLI helpers remain only
# as the old/disabled-host fallback and the cross-provider peer boundary.
has "$real_c/phases/pln/implementation.md" 'directly addressable Agents rather than Workflow' \
  "the claude build does not use addressable background Agents for item work"
has "$real_c/phases/pln/implementation.md" 'SendMessage' \
  "the claude build lost native blocker continuation"
has "$real_c/phases/pln-pr/review.md" 'pipeline(' \
  "the claude build lost current Workflow fan-out mechanics"
has "$real_x/phases/pln/implementation.md" 'continue that idle identity' \
  "the codex build lost current native blocker continuation"
for f in "$real_x/SKILL.md" "$real_x/pln-pr/SKILL.md"; do
  has "$f" '| Steer a running child |' \
    "$f lost current running-agent steering"
  has "$f" 'A quiet `wait_agent` timeout is not evidence that the child is still running' \
    "$f does not require mailbox reconciliation after quiet waits"
  has "$f" 'A child completion cannot start a new coordinator turn after you send the final response' \
    "$f does not explain why a running coordinator may not end its turn"
done
# The durable-goal paragraph governs an unattended run, which in /pln begins at
# implementation; it lives in that phase and in the /pln-pr router, never the
# /pln router, whose byte ceiling the two-surface tool table needed.
hasnt "$real_x/SKILL.md" 'create_goal' \
  "the codex /pln router still carries the durable-goal paragraph its implementation phase owns"
for f in "$real_x/pln-pr/SKILL.md" "$real_x/phases/pln/implementation.md"; do
  has "$f" 'explicitly asks for persistence across turns' \
    "$f does not recognize an explicit durable-goal request"
  has "$f" '`create_goal`' \
    "$f does not use the native durable goal when it is exposed"
  has "$f" 'the manifest and wait loop remain the fallback' \
    "$f lets a missing goal tool become a user-facing blocker"
done
hasnt "$real_c/phases/pln/implementation.md" 'create_goal' \
  "the claude implementation phase received Codex-only durable-goal mechanics"
for f in "$real_c/SKILL.md" "$real_c/pln-pr/SKILL.md"; do
  hasnt "$f" 'create_goal' "$f received Codex-only durable-goal mechanics"
  has "$f" 'Never launch idle Bash merely to keep the parent turn open' \
    "$f permits synthetic shell keepalives while native Claude work runs"
  has "$f" 'run the Agent or Workflow in the foreground or sequence the work' \
    "$f has no native fallback when background work cannot be awaited"
  has "$f" 'do not synthesize a shell keepalive' \
    "$f can still invent an idle wait loop"
done
for f in "$real_x/SKILL.md" "$real_x/pln-pr/SKILL.md"; do
  hasnt "$f" 'Never launch idle Bash merely to keep the parent turn open' \
    "$f received Claude-specific waiting mechanics"
done

# Every recursively loaded phase carries one shared terminal-state invariant.
# Native host activity is the progress surface; status prose never detaches
# accepted work into a future turn. Keeping this in the phase contracts avoids
# bloating the thin routers while covering /pln and /pln-pr on both hosts.
# The loop covers all 26 files the fragment reaches, /pln-simplify's two phases
# included: a clause added here has to be true in every skill it lands in, and
# leaving one skill out of the loop is how a clause ships unenforced there.
lifecycle_files=0
for f in "$real_c"/phases/pln/*.md "$real_x"/phases/pln/*.md \
  "$real_c"/phases/pln-pr/*.md "$real_x"/phases/pln-pr/*.md \
  "$real_c"/phases/pln-simplify/*.md "$real_x"/phases/pln-simplify/*.md; do
  has "$f" 'Host-native activity is the progress surface' \
    "$f does not prefer the host activity UI over chat heartbeats"
  has "$f" 'Before any final response, run the terminal-state audit' \
    "$f has no shared pre-final reconciliation boundary"
  has "$f" 'A status update is commentary, never a terminal response' \
    "$f can still end a turn by describing nonterminal work"
  has "$f" 'peer subprocess' \
    "$f does not account for an in-flight peer at the terminal boundary"
  # A decided-but-unperformed hand-off to another skill is nonterminal work.
  # Phrased with no skill and no plan field named, because this fragment lands
  # in all three skills and the clause has to be true in every one of them.
  has "$f" 'a hand-off to another skill that durable state records as decided but not yet performed' \
    "$f lets a turn end on a hand-off that durable state says was never made"
  [ "$(grep -cF '## Active-turn lifecycle' "$f")" = "1" ] \
    || fail "$f does not carry exactly one shared active-turn lifecycle"
  lifecycle_files=$((lifecycle_files + 1))
done
[ "$lifecycle_files" = "26" ] \
  || fail "the active-turn lifecycle loop read $lifecycle_files files, expected 26"

# A Codex CI watch must remain attached to the current native turn through a
# resumable exec session. A disowned process recreates the exact invisible-work
# failure that the parent-turn contract prevents.
codex_watch="$real_x/phases/pln-pr/ship-watch.md"
has "$codex_watch" 'resumable exec session' \
  'the Codex CI watch does not use a native tracked command session'
has "$codex_watch" 'keep the same parent turn active' \
  'the Codex CI watch can still end its parent turn while checks run'
hasnt "$codex_watch" '& disown' \
  'the Codex CI watch still detaches from the native lifecycle'
hasnt "$codex_watch" 'Whenever this step next gets a turn' \
  'the Codex CI watch still relies on a future user turn for recovery'
has "$real_c/phases/pln-pr/ship-watch.md" 'keep the same parent turn active' \
  'the Claude CI monitor can still be mistaken for detached work'

has "$real_x/phases/pln/implementation.md" 'pln-scheduler finish-check' \
  "the codex implementation phase has no manifest-backed finish gate"
has "$real_x/phases/pln/implementation.md" 'Read the mailbox after every quiet timeout' \
  "the codex implementation phase can miss a completion between waits"
has "$real_x/phases/pln/implementation.md" 'Never send a final response from `Phase: implementation`' \
  "the codex implementation phase can still end while work is active"
for f in "$real_c/SKILL.md" "$real_c/pln-pr/SKILL.md"; do
  hasnt "$f" 'resumeFromRunId' "$f still uses the removed Workflow resume input"
  hasnt "$f" 'JSON.parse' "$f still treats Workflow args as a string"
  hasnt "$f" 'agentType' "$f still uses the historical Workflow agent option"
done
# Codex gives each session one of two multi-agent tool sets, chosen per model by
# its server-side catalog rather than by CLI version or local config: one with
# send_input/resume_agent/close_agent and `fork_context`, one with list_agents/
# followup_task/send_message/interrupt_agent and `fork_turns`. 1.93.0 named only
# the second and 1.94.0 only the first; each was right for one model and wrong
# for the other, and a coordinator follows its exposed tool list over the text.
# So both sets are named, and only in the spawn fragment's job table: every other
# Codex passage names the job. Which set a real session gets is not testable here.
codex_set_names='send_input|resume_agent|close_agent|fork_context|fork_turns|list_agents|followup_task|send_message|interrupt_agent|agent_id|interrupt: true|status map'
for f in "$real_x/SKILL.md" "$real_x/pln-pr/SKILL.md"; do
  has "$f" 'A running child is never closed' "$f lets the coordinator close a running child"
  for term in 'fork_context: false' 'fork_turns: "none"' '`send_input`' '`followup_task`' \
    '`close_agent`' '`list_agents`' '`interrupt_agent`' \
    'nothing: a finished child holds no slot'; do
    has "$f" "$term" "$f's Codex job table lost $term"
  done
  stray="$(grep -nE "$codex_set_names" "$f" | grep -vE '^[0-9]+:\|' || true)"
  [ -z "$stray" ] || fail "$f names a single tool set outside the job table: $stray"
  hasnt "$f" 'multi_agent_v2' "$f still pins a superseded Codex feature generation"
  hasnt "$f" 'Pin to V1' "$f still pins Codex multi-agent V1"
done
while IFS= read -r f; do
  case "$f" in "$real_x/SKILL.md"|"$real_x/pln-pr/SKILL.md") continue ;; esac
  stray="$(grep -nE "$codex_set_names" "$f" || true)"
  [ -z "$stray" ] || fail "$f names a single Codex tool set; name the job instead: $stray"
done < <(find "$real_x" -name '*.md' | grep -v slack)
has "$real_x/phases/pln-pr/fix.md" 'continue the same idle agent with the answer' \
  "the codex fix phase lost native continuation of a blocked cluster"
has "$real_x/phases/pln/blocker.md" 'Continue the idle blocked agent' \
  "the codex blocker phase lost native continuation of a blocked item"
while IFS= read -r f; do
  stray="$(grep -nE "$codex_set_names" "$f" || true)"
  [ -z "$stray" ] || fail "$f carries Codex tool names into the claude build: $stray"
done < <(find "$real_c" -name '*.md' | grep -v slack)
for f in "$real_c/SKILL.md" "$real_c/pln-pr/SKILL.md"; do
  has "$f" 'A running Agent is never stopped' "$f lets the coordinator stop a running Agent"
done
has "$real_c/phases/pln-pr/fix.md" 'stages only explicit leased paths, and commits the cluster' \
  "the claude fix phase has no executable commit ownership"
has "$real_x/phases/pln-pr/review.md" 'Start independent slots concurrently' \
  "the codex build does not use native concurrency for independent review slots"
has "$real_x/phases/pln-pr/review.md" 'before entering the shared `wait_agent` mailbox loop' \
  "the codex review invocation still serializes native independent slots"
has "$real_x/phases/pln-pr/review.md" 'nested CLI processes share the login boundary' \
  "the codex build lost fallback-only serialization"

# A discipline ceiling on the always-resident coordinator prompt, not a target
# and not an external limit. The router is the one file a run holds for its
# whole length; phase files rotate in and out beside it. So this caps accretion
# where accretion is paid on every turn, and hitting it is meant to send content
# into a phase file or out of the build rather than to move the number.
#
# What it is NOT is the constraint that decides correctness. That one is the
# 5,000-token compaction window and the machinery-prefix budget asserted below,
# and it was invisible here for seventy-odd releases: this ceiling was set at
# roughly the file's incidental weight when it was introduced, which happens to
# be about 13,200 tokens, or 2.6x the window. A router passing this check could
# still lose 62% of itself to an ordinary automatic compaction, and did.
#
# The number moved once, from 60000 to 61000, to admit the recovery line and the
# end marker that fixed exactly that. It is recorded here rather than quietly
# re-fitted: the point of a discipline cap is that moving it costs an argument.
#
# The verdict is on the *base* size, not on the bytes this run happened to
# write. A generated router is `base + sites x L`, where `L` is the length of
# the absolute output root and `sites` is the number of `{{OUTPUT_ROOT}}`
# substitutions the build carries, so the same source is a larger file when it
# is built into a longer directory. Measuring raw bytes would hand the pass/fail
# decision to whatever `$TMPDIR` this run got: the Codex build binds first, and
# it spends one byte of ceiling per `{{OUTPUT_ROOT}}` site per character of
# install root, so a long enough temporary directory name fails the gauntlet
# with no source change at all. `sites` is counted from the generated file
# rather than hardcoded, so a new `{{OUTPUT_ROOT}}` moves the printed figure
# with nobody editing this test. The loop prints, per host, the base and the
# longest install root that still fits, which is the figure to quote.
#
# What is *not* capped: the phase files, several of which are larger than this
# router on their own. They are read on demand and are not re-injected after a
# compaction at all, so the truncation window does not reach them; what they
# cost is a fresh read each time a phase begins.
for host_build in "claude:$real_c" "codex:$real_x"; do
  host="${host_build%%:*}"
  f="${host_build#*:}/SKILL.md"
  out_root="$(cd "${host_build#*:}" && pwd -P)"
  bytes="$(LC_ALL=C wc -c < "$f")"
  bytes="${bytes//[[:space:]]/}"
  sites="$(grep -o -F -- "$out_root" "$f" | wc -l)"
  sites="${sites//[[:space:]]/}"
  [ "$sites" -ge 1 ] \
    || fail "the $host router names no absolute output root; the base size cannot be normalized"
  base=$(( bytes - sites * ${#out_root} ))
  [ "$base" -le 61000 ] \
    || fail "the $host router is $base bytes before install-root substitution ($sites sites); phase router ceiling is 61000"
  echo "router ceiling: $host base $base bytes over $sites {{OUTPUT_ROOT}} sites — fits an install root up to $(( (61000 - base) / sites )) characters (ceiling 61000)"
done

# ─── Compaction truncation: the recovery line and the machinery prefix ───────
# Claude Code re-injects the body of each invoked skill after the conversation
# compacts and keeps only "the first 5,000 tokens of each"
# (`code.claude.com/docs/en/skills`, and `/context-window`: "Truncation keeps
# the start of the file, so put the most important instructions near the top of
# `SKILL.md`"). Compaction is automatic, and a `/pln` run is long by
# construction, so this is ordinary behaviour rather than an edge case.
#
# Both routers are far past 5,000 tokens and cannot get under it: the Style
# section alone is ~5,200, and moving it into the phase documents would cost a
# six-phase run ~31,000 fresh tokens against ~13,300 paid once in the cached
# resident prefix. So the router stays whole and two other things hold instead.
#
#   1. The sentinel. The last line of the file is a section the top of the file
#      names, so a truncated copy is one the model can detect and re-read (a
#      Read is not subject to the cap). An explicit end marker is used rather
#      than whatever section happens to sort last, because naming a real section
#      breaks silently the moment content moves — and naming the *start* of the
#      last section is worse than useless, since a cut inside it still leaves
#      the heading visible and the file reads as intact.
#
#   2. The machinery prefix. Recovery depends on the model acting on an
#      instruction, so the un-recovered state must still be safe to resume from.
#      Everything a resumed run needs to find its place — the readiness sweep,
#      the hard constraints, and above all the phase router with its cursor,
#      phase map and transition table — is asserted to fit inside the window
#      with margin. Prose about how to word a message is deliberately below it:
#      losing that degrades the writing, where losing the phase router loses the
#      run.
#
# The budget is 18000 bytes against a window of roughly 22600 (5,000 tokens at
# this corpus's measured ~4.5 bytes per token). The margin absorbs tokenizer
# variance and keeps the check from turning into a tripwire that gets relaxed.
# Measured on the base, with install-root substitutions removed, for the same
# reason the whole-file ceiling above is: the phase map names absolute paths, so
# a longer install directory would otherwise fail the gauntlet with no source
# change at all.
for host_build in "claude:$real_c" "codex:$real_x"; do
  host="${host_build%%:*}"
  out="${host_build#*:}"
  out="$(cd "$out" && pwd -P)"
  for skill in "/pln:$out/SKILL.md" "/pln-pr:$out/pln-pr/SKILL.md"; do
    label="${skill%%:*}"
    f="${skill#*:}"

    has "$f" 'If this file does not end with `## End of router`' \
      "the $host $label router has no compaction-truncation recovery line"
    head -c 4000 "$f" | grep -qF 'If this file does not end with `## End of router`' \
      || fail "the $host $label recovery line is past the first 4000 bytes; truncation would take it too"
    # The sentinel detects truncation only by being last. A section added below
    # it would be cut away while the sentinel still read as present.
    [ "$(grep '^#\{1,6\} ' "$f" | tail -1)" = '## End of router' ] \
      || fail "the $host $label router ends with $(grep '^#\{1,6\} ' "$f" | tail -1), not '## End of router'; the truncation sentinel must be the last heading"

    # The phase router — the section a resumed run cannot reconstruct — must end
    # inside the truncation window even if the recovery line is never acted on.
    # Bytes from the start of the file to the end of the phase router section.
    # One pass: count every line until the heading that follows it.
    total="$(awk '/^## Phase router$/ { seen = 1 }
                  seen && /^## / && $0 != "## Phase router" { exit }
                  { n += length($0) + 1 }
                  END { print n }' "$f")"
    sites="$(head -c "$total" "$f" | grep -o -F -- "$out" | wc -l)"
    sites="${sites//[[:space:]]/}"
    base=$(( total - sites * ${#out} ))
    [ "$base" -le 18000 ] \
      || fail "the $host $label machinery prefix ends at $base bytes; it must close inside 18000 so the phase router survives a compaction"
    echo "machinery prefix: $host $label ends at $base bytes (budget 18000, truncation window ~22600)"
  done
done

# ─── Agent Skills specification conformance ──────────────────────────────────
# Every SKILL.md this repo ships is an Agent Skill in the sense of the open
# specification at https://agentskills.io/specification, and two of its
# frontmatter rules are hard limits rather than advice: `name` is 1-64
# characters of lowercase alphanumerics and single hyphens matching the parent
# directory, and `description` is at most 1024 characters. A skill that breaks
# either is rejected by a conforming validator (`skills-ref validate`), so it
# does not fail loudly here at generation time — it fails silently on somebody
# else's machine.
#
# `/pln-pr` shipped a 1108-character description for several releases. Nothing
# in the gauntlet looked at the frontmatter, because the router ceiling above
# measures the whole file and a description is a rounding error inside 60000
# bytes. This checks the frontmatter itself, on every generated router and on
# the tracked static one, so the next overlong description is caught by
# `tests/generate.sh` rather than by a user's validator.
#
# The description length is printed, not just asserted: it is the field that
# grows by accretion, and seeing the number is what stops the growth.
#
# The spec's other `name` rules — 64 characters, no leading, trailing or
# doubled hyphen, nothing outside a-z0-9 — are not checked. `name` is asserted
# equal to a literal directory name one line below, so a check on its shape
# could never fail without that assertion failing first.
spec_name_of() { # spec_name_of <skill.md>
  awk 'NR==1 && $0 != "---" { exit } NR>1 && $0 == "---" { exit }
       /^name:/ { sub(/^name:[[:space:]]*/, ""); print; exit }' "$1"
}
spec_description_of() { # spec_description_of <skill.md> — joins folded lines
  awk 'NR==1 && $0 != "---" { exit }
       NR>1 && $0 == "---" { exit }
       /^description:/ { sub(/^description:[[:space:]]*/, ""); d=$0; grabbing=1; next }
       grabbing && /^[a-zA-Z-]+:/ { grabbing=0 }
       grabbing { sub(/^[[:space:]]+/, ""); d = d " " $0 }
       END { print d }' "$1"
}
spec_check() { # spec_check <skill.md> <expected name> <label>
  local f="$1" want="$2" label="$3" name desc
  [ -f "$f" ] || fail "$label has no SKILL.md at $f"
  [ "$(head -n 1 "$f")" = "---" ] || fail "$label does not open with YAML frontmatter"

  name="$(spec_name_of "$f")"
  [ -n "$name" ] || fail "$label has no name field"
  [ "$name" = "$want" ] \
    || fail "$label declares name '$name' but installs as directory '$want'; the spec requires them to match"
  desc="$(spec_description_of "$f")"
  [ -n "$desc" ] || fail "$label has an empty description; the spec requires a non-empty one"
  [ "${#desc}" -le 1024 ] \
    || fail "$label description is ${#desc} characters; the spec limit is 1024"
  echo "spec: $label name=$name description=${#desc}/1024 characters"
}

for host_build in "claude:$real_c" "codex:$real_x"; do
  host="${host_build%%:*}"
  out="${host_build#*:}"
  spec_check "$out/SKILL.md" pln "the $host /pln router"
  spec_check "$out/pln-pr/SKILL.md" pln-pr "the $host /pln-pr router"
  spec_check "$out/pln-simplify/SKILL.md" pln-simplify "the $host /pln-simplify router"
  spec_check "$out/one-by-one/SKILL.md" one-by-one "the $host one-by-one skill"
  spec_check "$out/auto-pln/SKILL.md" auto-pln "the $host auto-pln skill"
done
# A vendored install (`npx skills add`) lands the tracked placeholder rather
# than a build, so its frontmatter is what a validator there reads.
spec_check "$REPO_DIR/one-by-one/SKILL.md" one-by-one "the tracked one-by-one placeholder"
spec_check "$REPO_DIR/auto-pln/SKILL.md" auto-pln "the tracked auto-pln placeholder"
# /pln-update is tracked rather than generated, and ships to users all the same.
spec_check "$REPO_DIR/pln-update/SKILL.md" pln-update "the tracked /pln-update skill"

# ─── The post-compaction hook ────────────────────────────────────────────────
# The recovery line above is text, and after a compaction it is rarely acted
# on. The claude /pln build also declares a frontmatter UserPromptSubmit hook,
# bin/pln-compact-check, whose output lands beside the user's next message. It
# is the only frontmatter hook event found to fire after a compaction; a
# skill's SessionStart(compact) and PostCompact hooks register and never run
# (Claude Code 2.1.303). Codex has no skill hooks, and the field is Claude
# Code's, not the spec's, so the codex build must not carry it.
fm_of() { awk 'NR==1 { next } $0 == "---" { exit } { print }' "$1"; }
hook_root="$(cd "$real_c" && pwd -P)"
fm_of "$real_c/SKILL.md" | grep -qxF '  UserPromptSubmit:' \
  || fail "the claude /pln frontmatter declares no UserPromptSubmit hook"
fm_of "$real_c/SKILL.md" | grep -qF "command: '\"$hook_root/bin/pln-compact-check\"'" \
  || fail "the claude /pln hook does not run the absolute, quoted bin/pln-compact-check"
fm_of "$real_x/SKILL.md" | grep -q '^hooks:' \
  && fail "the codex /pln frontmatter carries a hooks field"
for f in "$real_c/pln-pr/SKILL.md" "$real_x/pln-pr/SKILL.md"; do
  fm_of "$f" | grep -q '^hooks:' && fail "$f carries a hooks field; only /pln declares one"
done
# The hook recognizes a router load in the transcript by its title, so the two
# cannot drift apart.
hook_heading="$(sed -n "s/^HEADING='\(.*\)'$/\1/p" "$REPO_DIR/bin/pln-compact-check")"
[ -n "$hook_heading" ] || fail "bin/pln-compact-check declares no HEADING"
grep -qxF -- "$hook_heading" "$real_c/SKILL.md" \
  || fail "bin/pln-compact-check looks for '$hook_heading', which is not a line of the claude /pln router"

# The public skills are routers. Every detailed phase is generated one level
# below phases/, carries only its host's mechanics, and is addressed by the
# absolute output root baked into the router at generation time.
pln_phases='outline interview review-approval implementation blocker finish-ship'
pr_phases='scope-baseline review fix blocker ship-watch'
for host_out in "$real_c" "$real_x"; do
  host_out="$(cd "$host_out" && pwd -P)"
  router="$host_out/SKILL.md"
  pr_router="$host_out/pln-pr/SKILL.md"
  for phase in $pln_phases; do
    phase_file="$host_out/phases/pln/$phase.md"
    [ -s "$phase_file" ] || fail "missing /pln phase $phase"
    has "$router" "$phase_file" "the /pln router does not use the absolute $phase path"
  done
  for phase in $pr_phases; do
    phase_file="$host_out/phases/pln-pr/$phase.md"
    [ -s "$phase_file" ] || fail "missing /pln-pr phase $phase"
    has "$pr_router" "$phase_file" "the /pln-pr router does not use the absolute $phase path"
  done
done

# Always-active invariants stay in the routers; phase details do not leak back
# into them. First actions, cursor transitions, recovery, and conflict handling
# are explicit state-machine contracts rather than remembered sequencing.
for f in "$real_c/SKILL.md" "$real_x/SKILL.md"; do
  has "$f" 'Initial outline checkpoint is mandatory' "$f lost the outline invariant"
  has "$f" 'Master-plan adoption is mandatory' "$f lost the adoption invariant"
  has "$f" 'Auto is not advance authorization' "$f lets auto imply advance authorization"
  has "$f" 'grants neither outline-checkpoint confirmation nor master-plan adoption' \
    "$f does not define the narrow meaning of auto mode"
  has "$f" 'No inline feature work before adoption' "$f lost the no-inline invariant"
  has "$f" "before the phase's first action" "$f does not require first-action phase loading"
  has "$f" 'write durable state first, then advance `Phase`, then read the new phase file' \
    "$f lost write-then-advance semantics"
  has "$f" 'fail closed' "$f lost conflict-safe restart behavior"
  hasnt "$f" '### Step 3. Interview phase' "$f still embeds the interview phase"
  hasnt "$f" '### Step 5. Implementation phase' "$f still embeds the implementation phase"
done
for f in "$real_c/pln-pr/SKILL.md" "$real_x/pln-pr/SKILL.md"; do
  has "$f" "before the phase's first action" "$f does not require first-action phase loading"
  has "$f" 'write durable state first, then advance `Phase`, then read the new phase file' \
    "$f lost write-then-advance semantics"
  has "$f" 'fail closed' "$f lost conflict-safe restart behavior"
  has "$f" 'No push and no PR unless `REVIEW.md` reads `Phase: ship-watch`.' \
    "$f lost the ledger gate on push and PR creation"
  hasnt "$f" '### Step 3. Review army' "$f still embeds the review phase"
  hasnt "$f" '### Step 4. Fix pass' "$f still embeds the fix phase"
done

# Invariants and native mechanics each have one generated home.
has "$real_c/phases/pln/implementation.md" 'directly addressable Agents rather than Workflow' \
  "the Claude implementation phase lost item 2 native mechanics"
has "$real_x/phases/pln/implementation.md" 'continue that idle identity' \
  "the Codex implementation phase lost item 2 native mechanics"
for f in "$real_c/phases/pln/implementation.md" "$real_x/phases/pln/implementation.md"; do
  has "$f" 'run-manifest.tsv' "$f lost durable execution state"
  # Same-context reuse is still bounded — by where the work stops being the
  # same work, which is what every other boundary in that sentence already is.
  has "$f" 'A cohort ends where the work stops being the same work' \
    "$f lost bounded same-context reuse"
  hasnt "$f" 'provisional cohort cap is three' \
    "$f still bounds a cohort by an unexplained count"
  # Linear execution, in the tree the run was launched in.
  has "$f" 'Items run one at a time, in the working tree the coordinator was given' \
    "$f no longer runs items serially in the given tree"
  has "$f" 'no worktree for the coordinator to create' \
    "$f still lets the coordinator hand a worker a bare checkout"
  has "$f" 'no worker ever builds one' \
    "$f does not stop a worker provisioning its own environment"
  has "$f" 'Whoever moves the tree re-syncs it' \
    "$f leaves a lockfile change with no owner to reconcile it"
  has "$f" 'Unknown dependencies or leases serialize' "$f no longer fails closed on scheduling uncertainty"
  has "$f" 'coordinator alone updates `PLAN.md`' "$f lets item workers race the plan ledger"
done
has "$real_c/phases/pln/implementation.md" 'isolation: "worktree"' \
  'the Claude implementation phase lost native worktree isolation'
has "$real_x/phases/pln/implementation.md" 'git worktree add --detach' \
  'the Codex implementation phase lost orchestrator-created worktrees'
has "$real_c/phases/pln-pr/fix.md" 'coordinator validates the envelope, lease/dirty-state preservation, exact evidence identity' \
  "the Claude fix phase lost coordinator commit ownership"
has "$real_x/phases/pln-pr/review.md" 'Start independent slots concurrently' \
  "the Codex fix phase lost native concurrency semantics"
for f in "$real_c/phases/pln-pr/fix.md" "$real_x/phases/pln-pr/fix.md"; do
  has "$f" 'fix-manifest.tsv' "$f lost dependency-aware fix scheduling"
  # 1.60.0 allowed a cohort across clusters the schedule had to *order*, since
  # those collide on one surface rather than being independent work that fresh
  # context protects. Independent clusters still start fresh. This file said
  # "forbidden" for one release after the schedule contract stopped saying it.
  has "$f" 'Independent clusters start fresh' \
    "$f lets an independent PR fix cluster inherit another cluster's reasoning"
  has "$f" 'clusters the schedule had to order may share a worker' \
    "$f still forbids reuse across clusters that collide on one surface"
  has "$f" 'workers touch neither git nor `REVIEW.md`' "$f lets fix workers race shared ledgers"
done

# Repository discovery is shared planning discipline: both coordinators must
# delegate it, while the detailed worker contracts remain outside the generated
# coordinator prompt.
for host_out in "$real_c" "$real_x"; do
  f="$host_out/SKILL.md"
  outline_file="$host_out/phases/pln/outline.md"
  review_file_peer="$host_out/phases/pln/review-approval.md"
  interview_file="$host_out/phases/pln/interview.md"
  has "$f" '## Coordinator context firewall' "$f lost the shared context firewall"
  has "$outline_file" 'src/workers/preflight-research.md' "$outline_file does not mandate a pre-flight research worker"
  has "$outline_file" '8192-byte ceiling' "$outline_file lost the pre-flight envelope budget"
  has "$interview_file" 'src/workers/interview-research.md' "$interview_file does not mandate per-item research"
  # 1.130.0: visuals in the interview, and a rendered page of the whole plan
  # whose path sits directly above the gate's adopt prompt.
  has "$interview_file" 'visual-<N>-<slug>.html' "$interview_file lost its visuals beside a question"
  has "$review_file_peer" 'src/workers/plan-page.md' "$review_file_peer no longer renders the plan page at the gate"
  has "$review_file_peer" 'the line directly above the prompt is `Whole plan:' \
    "$review_file_peer moved the plan page link away from the adopt prompt"
  has "$review_file_peer" 'more than three active items or the interview wrote a `visual-*.html`' \
    "$review_file_peer renders the plan page at every gate"
  # The all-items-first shape, in the words that replaced the ambiguous
  # "Before the first proposal for every active item".
  has "$interview_file" 'Every active item is researched before the walk begins' \
    "$interview_file makes per-item research optional"
  # 1.99.0 removed the check against earlier plans. These are keyed on the
  # check's own words, so a generic phrase elsewhere cannot hold them up.
  for gone in 'Before asking, check the record' 'record-check mode' 'the record check included' 'plan_corpus'; do
    for g in "$f" "$interview_file" "$outline_file"; do
      hasnt "$g" "$gone" "$g still carries the removed check against earlier plans: $gone"
    done
  done
  # 1.99.0 fixed a stale pointer to a section deleted in fb58d26.
  hasnt "$f" 'Why a user decision is never moved' \
    "$f still points at a section that no longer exists"
  has "$f" 'It outranks the two tests above.' \
    "$f lost the rule that an override landing on a user decision outranks the fork tests"
  # 1.132.0: a question that reaches the user says which option the agent would
  # take. Banning that left the user unable to tell a real choice from one with a
  # clearly better answer. Both routers carry it, because Style is shared.
  for g in "$f" "$host_out/pln-pr/SKILL.md"; do
    has "$g" '### Say which option you would take' "$g lost the rule that a question states the agent's view"
    # 1.137.0: the recommendation has a stable position, including after a
    # follow-up changes the pick and when "as written" is another option.
    # 1.154.0: letters follow display order. A walk moved its recommendation
    # above the entry as written and showed `b)` above `a)`.
    has "$g" 'recommended first, then letter them `a)`, `b)`, `c)` down the page' "$g lets the recommended answer move away from a)"
    has "$g" 'a moved option never keeps its old letter' "$g keeps stale letters after options are reordered"
    hasnt "$g" 'with "as written" as `a)`' "$g forces as-written ahead of a recommended change"
    has "$g" 'b) wins only if <what would change it>' "$g lost the view line naming what would change it"
    has "$g" "I can't pick: this turns on <what>, which only you know" "$g lost the line for a question the agent cannot call"
    has "$g" 'The user is not the expert you are missing' "$g lost the rule to find out before asking"
    has "$g" 'Ask for the fact, not the choice' "$g asks for a choice where the user only holds a fact"
    has "$g" 'never argues after them' "$g lets the agent argue for an option after the list"
    hasnt "$g" 'Never mark an option as recommended' "$g brought back the ban on stating a view"
    hasnt "$g" 'A recommendation is a statement, not a question' "$g still names the retired section"
  done
  has "$host_out/phases/pln/interview.md" 'is researched before it is asked' \
    "$host_out interview asks about what research could settle"
  has "$host_out/phases/pln/review-approval.md" 'is not an alternative' \
    "$host_out walk may letter a record known to be wrong as an alternative"
  has "$host_out/phases/pln/review-approval.md" 'ask whether the decision still stands' \
    "$host_out walk no longer asks whether a corrected decision stands"
  # 1.139.0: 1.137.0 put the recommendation at a) in Style but left the walk
  # pinning a) to the entry as written, so a walk recommending the reviewer's
  # change offered it as b).
  hasnt "$host_out/phases/pln/review-approval.md" '`a)` is the entry as written' \
    "$host_out walk pins a) to the entry as written instead of the recommendation"
  hasnt "$host_out/phases/pln/review-approval.md" '`a)` it stands with the corrected fact' \
    "$host_out walk pins a) to a corrected decision standing instead of the recommendation"
  has "$host_out/phases/pln/review-approval.md" 'even when that is not the entry as written' \
    "$host_out walk lost the rule that its recommended option comes first"
  # The one rule the check introduced that outlived it.
  has "$interview_file" 'Nor is a decision already reflected in the codebase changed silently, whoever made it' \
    "$interview_file lost the rule that a decision already in the codebase is not reversed silently"
  has "$interview_file" 'and the `Documented behavior:` field did not list' \
    "$interview_file no longer scopes the not-changed-silently rule to what the documented-behavior list missed"
  # 1.99.0: an accepted risk becomes a tradeoff comment beside the code, built
  # from recorded facts rather than the owner's words, in the interview and at
  # a gate strike. The review-approval phase loads only its own file, so the
  # gate carries the whole rule, walk included.
  has "$interview_file" 'An option the research doubted carries the doubt' \
    "$interview_file offers an option without the doubt its research recorded"
  has "$interview_file" 'An accepted risk is written down beside the code' \
    "$interview_file lost the accepted-risk comment rule"
  has "$interview_file" 'is an acceptable tradeoff for' \
    "$interview_file lost the tradeoff shape of an accepted-risk comment"
  has "$interview_file" 'restated in plain words in that shape, never quoted' \
    "$interview_file lets an accepted-risk comment quote the owner"
  has "$interview_file" 'the sentence carries the recorded facts and nothing beyond them' \
    "$interview_file lets an accepted-risk comment invent a reason nobody gave"
  has "$interview_file" 'the surface is the first thing asked for' \
    "$interview_file records an owner-originated accept that names no surface"
  has "$interview_file" 'is recorded as unknown, with what research checked; that ends the asking' \
    "$interview_file presses for a missing likelihood or cost with no end"
  has "$interview_file" 'Its acceptance criteria also rewrite the line it reverses' \
    "$interview_file leaves a stale reason on a documented line the owner reversed"
  has "$review_file_peer" 'so walk the struck entry before recording anything' \
    "$review_file_peer records a gate strike of a prevention without walking it"
  has "$review_file_peer" 'the walk happens here, as a question, one per turn' \
    "$review_file_peer sends a gate strike back to an interview this phase cannot reach"
  has "$review_file_peer" 'An adopt reply that carries a strike does not adopt until that walk is done' \
    "$review_file_peer adopts past an unwalked gate strike"
  has "$review_file_peer" 'is an acceptable tradeoff for avoiding' \
    "$review_file_peer lost the tradeoff comment for a gate strike"
  has "$review_file_peer" 'a reason the user gave is restated in plain words, never quoted' \
    "$review_file_peer lets a gate-strike comment quote the owner"
  has "$review_file_peer" 'where they gave none, nothing beyond the facts is added' \
    "$review_file_peer lets a gate-strike comment invent a reason nobody gave"
  # 1.99.0: one pushback after an answer that accepts a harm the question named
  # without mentioning it, in the interview and at a gate strike. Each phase
  # file names the rules it overrides, so the shared style text stays untouched;
  # the voice override exists only where the voice rule does, in Claude's build.
  for g in "$interview_file" "$review_file_peer"; do
    has "$g" 'accepts a harm it does not mention' "$g lost the one-time pushback after an answer"
    has "$g" 'lost or duplicated data, money, an irreversible effect or one outside the system' \
      "$g lost the pushback's trigger: a consequence the question named"
    has "$g" 'Once only: the second reply is recorded as given' "$g lets the pushback repeat"
    has "$g" '"(Pushback by the agent: …)", ' "$g records the pushback without marking it as the agent's"
    has "$g" "quotes the user's words from both replies verbatim" \
      "$g records a repeated answer without both of the user's replies"
    has "$g" 'For this one pushback these rules give way: ' "$g no longer names the rules the pushback overrides"
    has "$g" 'not re-offering an option the user already answered' "$g pushback contradicts the no-re-offer rule"
    has "$g" 'the one-line echo, which carries the answer and nothing else' "$g pushback contradicts the one-line echo"
    has "$g" 'never arguing for an option after the list' "$g pushback contradicts never arguing after the list"
    has "$g" '"the user ratifies", which reads a bare selector' "$g pushback contradicts the user-ratifies tell"
    if [ "$host_out" = "$real_c" ]; then
      has "$g" "The voice pass's cut of anything already said in this conversation gives way too" \
        "$g pushback contradicts Claude's voice pass"
    else
      hasnt "$g" 'The voice pass' "$g names a Claude voice rule Codex's build does not have"
    fi
  done
  has "$interview_file" 'A bare selector mentions nothing' "$interview_file lets a bare-letter accept skip the pushback"
  has "$interview_file" 'push back when something seems off' \
    "$interview_file lost the Posture principle a compacted session needs for the pushback"
  has "$interview_file" 'this pushback is then the first follow-up that rule asks, not a separate one' \
    "$interview_file asks an accepted risk's pushback and its follow-up as two questions"
  has "$review_file_peer" 'as the walk'"'"'s first question' \
    "$review_file_peer pushes back on a strike separately from its walk"
  # 1.99.0: a bare selector is asked why when the item's section will write the
  # reason down, read off the section as it stands; "no reason given" only on a
  # decline. The pushback and an accepted risk's follow-up carry the why in the
  # same question, so one bare accept costs one extra turn.
  hasnt "$interview_file" 'leave it at that' "$interview_file still records a bare selector without asking why"
  has "$interview_file" 'requires a line stating why this decision was made' \
    "$interview_file lost the ask-why rule for a reason the section will write down"
  has "$interview_file" 'as it stands when the answer arrives' \
    "$interview_file forecasts the ask-why trigger instead of reading the section"
  has "$interview_file" 'Write "no reason given" when the user declines to give one' \
    "$interview_file records no reason given without the user declining"
  has "$interview_file" 'that one question also asks why, and the reason is asked again, once, only if its reply still gives none' \
    "$interview_file asks why as a separate question from the pushback"
  # 1.131.0: an accept that gives no reason is asked why, bare selector or not
  # (the owner: "it would be nice to ask for a rationale").
  has "$interview_file" 'An answer that accepts a risk is asked the same way when it gives no reason, bare selector or not' \
    "$interview_file asks why only after a bare-selector accept"
  has "$interview_file" "Never attach a rationale the user didn't give" \
    "$interview_file lost the ban on inventing a rationale"
  has "$outline_file" '.git/info/exclude' "$outline_file does not keep local plans out of .gitignore"
  has "$outline_file" 'Outside a git worktree' "$outline_file does not allocate an external non-git run directory"
  hasnt "$f" 'WORKER_ONLY_SENTINEL_' "$f embedded worker-only runtime instructions"
  has "$outline_file" 'outside one, the external temporary run directory allocated in Step 1' \
    "$outline_file contradicts pre-flight's non-git plan location"
  # The named-location leg sits above both defaults: a project that keeps plans
  # outside the repository on purpose otherwise reads as "not ./plans/" and lands
  # in the temporary directory, which is the one place the work is least safe.
  # A same-model substitution in the adversarial slot is a loss of coverage, so
  # it is reported in the turn rather than only in the plan file nobody re-reads.
  has "$review_file_peer" 'A substitution in the adversarial slot is said out loud, in the turn it happens' \
    "$review_file_peer lets a peer substitution stay silent"
  ship_file="$host_out/phases/pln-pr/ship-watch.md"
  scope_file="$host_out/phases/pln-pr/scope-baseline.md"
  # Local verification buys the static checks; the behavior suite is CI's, which
  # parallelizes it across jobs a single machine cannot match.
  has "$scope_file" 'Split what you find into static checks and the behavior suite' \
    "$scope_file lost the two-tier gauntlet split"
  has "$ship_file" 'The static checks must be proved on the final candidate by exact reuse or execution here. The behavior suite runs only under an exception' \
    "$ship_file lets the final gauntlet run the behavior suite unconditionally"
  has "$ship_file" 'The behavior suite does not re-run here' \
    "$ship_file re-runs the behavior suite after a CI fix"
  has "$ship_file" 'Running the whole suite locally has exactly two justifications' \
    "$ship_file lost the bar on running the whole suite locally"
  has "$ship_file" "The project's own instructions say to" \
    "$ship_file dropped the project's instructions as the whole-suite escape hatch"
  has "$ship_file" 'There is no CI that will run it' \
    "$ship_file lost the no-CI justification, where the local run is the only run"
  has "$scope_file" 'PR disposition: ready' \
    "$scope_file no longer treats a plain PR request as ready"
  has "$scope_file" 'PLN_GAUNTLET_V1' \
    "$scope_file lost project-declared gauntlet parallelism"
  has "$ship_file" 'Run the cheap declared gates now, before fingerprinting or dispatching the functional gauntlet' \
    "$ship_file spends the gauntlet before cheap base/version/package gates"
  has "$ship_file" 'Compare its `DIFF_BASE` and `REVIEW_DIFF_SHA256` with the ledger-bound reviewed subject' \
    "$ship_file refreshes base without reconciling the reviewed diff"
  has "$ship_file" 'A pure version bump never triggers the functional gauntlet' \
    "$ship_file runs the functional gauntlet for a version-only correction"
  has "$ship_file" '--status <plan-root>/evidence/final-gauntlet.coordinator.status --executor coordinator' \
    "$ship_file does not route known coordinator commands there first"
  has "$ship_file" '--executor worker --completed <plan-root>/evidence/final-gauntlet.coordinator.status' \
    "$ship_file worker pass lacks the exact coordinator-status prerequisite"
  has "$ship_file" 'A plain put-up/open/create request, including `review=none` or “skip review,” is `ready`' \
    "$ship_file exact review-none ready-PR trace still enters draft watch"
  # 1.131.0: a ready request still never becomes a draft by default; only an
  # explicit draft disposition or a held threat the owner has not decided does.
  has "$ship_file" 'adding `--draft` for `keep-draft` or `policy-draft`, or when `Draft hold` is non-empty' \
    "$ship_file can add --draft to a plain ready request"
  hasnt "$ship_file" 'adding `--draft` only for `keep-draft` or `policy-draft`' \
    "$ship_file still opens a ready PR over a held threat"
  has "$ship_file" '**Step 9 runs for every PR this run created or updated.**' \
    "$ship_file lets a PR close before its CI is watched"
  has "$ship_file" '`gh pr checks "$BRANCH" --watch --fail-fast --interval 60`' \
    "$ship_file lost the once-a-minute background CI watch"
  hasnt "$ship_file" 'ci_duration' \
    "$ship_file still schedules the watch from a recorded CI duration"
  # An empty check list means "no CI here" only for a PR that could merge. A
  # conflicting one may report the same empty list because the forge cannot build
  # the merge commit its checks run against, so the mergeability question has to
  # be asked first or the no-CI rule marks a conflicting PR ready and calls it
  # shipped. Order is the whole guard, so the test pins the order.
  has "$ship_file" 'Not mergeable — stop, and never mark it ready' \
    "$ship_file lost the mergeability guard before the no-CI shortcut"
  mergeable_at="$(grep -n 'Not mergeable — stop, and never mark it ready' "$ship_file" | head -1 | cut -d: -f1)"
  nocifirst_at="$(grep -n 'No CI configured — undraft immediately' "$ship_file" | head -1 | cut -d: -f1)"
  [ -n "$mergeable_at" ] && [ -n "$nocifirst_at" ] \
    || fail "$ship_file is missing one of the mergeability/no-CI rules"
  [ "$mergeable_at" -lt "$nocifirst_at" ] \
    || fail "$ship_file asks about CI before mergeability, so a conflicting PR reads as a repo with no CI"
  # Touching tests buys those tests, never the suite — feature specs least of all.
  has "$ship_file" 'argues for **targeted tests instead**' \
    "$ship_file lets a test-touching change escalate to the whole suite"
  has "$ship_file" 'Changing four specs is a reason to run four specs' \
    "$ship_file lost the targeted-run rule in concrete terms"
  hasnt "$ship_file" 'not exactly subsumed by the required CI checks before pushing' \
    "$ship_file kept the subsumption bar that never fired"
  # A local check that fails for a reason that is not the code does not hold
  # the PR when CI will run, and the owner's "just open it" ends local checks.
  has "$ship_file" 'If it fails, find out whether the failure is about the code before deciding the branch does not ship' \
    "$ship_file stops a PR on a local failure without asking whether it is about the code"
  has "$ship_file" 'The owner can open the PR without the local checks' \
    "$ship_file re-runs local checks after the owner said to open the PR"
  has "$ship_file" 'This step runs after Step 8 created or updated a PR on a known host' \
    "$ship_file opens a PR without watching its CI"
  has "$scope_file" 'Local verification' \
    "$scope_file does not list Local verification among the ledger's state"
  review_file="$host_out/phases/pln/review-approval.md"
  # A bounded re-review bounds its roster too: a round's readers come from what
  # the rewritten items carry.
  has "$review_file" 'The roster is bounded by the same change the items are' \
    "$review_file lets a one-item rewrite re-run the whole roster"
  has "$review_file" 'The broad reader always runs' \
    "$review_file lost the reader a bounded re-review always keeps"
  has "$review_file" 'never on the first pass' \
    "$review_file lets a bounded roster shrink the first review pass"
  # An all-empty round skips the merge only on the helper's roster-aware verdict,
  # and the coordinator then writes the round's record the merge would have.
  has "$review_file" 'merge-skip --roles' \
    "$review_file decides an empty round without the roster-aware helper"
  has "$review_file" 'Only `SKIP_MERGE=yes` skips the merge' \
    "$review_file lets a non-yes merge-skip verdict skip the merge"
  has "$review_file" "remove the in-scope items' earlier Review findings" \
    "$review_file leaves a skipped bounded round's superseded findings standing"
  has "$review_file" 'the skipped empty round above is the one record you write' \
    "$review_file lost the one exception to the merge worker owning PLAN.md edits"
  # Nothing classifies a plan's risk: lowering review is the person's call. The
  # broad reviewer waits on nothing; the roster dispatches everything but it.
  hasnt "$review_file" 'assurance-classification' \
    "$review_file still runs a risk classifier"
  has "$review_file" 'which waits on nothing' \
    "$review_file makes the broad plan reviewer wait for something"
  has "$review_file" 'its broad slot is the reader already running' \
    "$review_file lets the validated roster spawn a second broad plan reviewer"
  has "$review_file" 'never a second broad' \
    "$review_file's host fragment re-dispatches the broad reviewer with the roster"
  pr_scope_file="$host_out/phases/pln-pr/scope-baseline.md"
  pr_review_file="$host_out/phases/pln-pr/review.md"
  has "$pr_scope_file" 'snapshot --repo . --out "<plan-dir>/evidence/clean-tree.tsv" --summary 5' \
    "$pr_scope_file reads a dirty tree through a worker instead of the bounded snapshot summary"
  has "$pr_scope_file" 'If `test -s` says that file is empty, the tree is clean' \
    "$pr_scope_file spends more than a file test on a clean tree"
  has "$pr_scope_file" 'bin/pln-assurance diff-stats --root .' \
    "$pr_scope_file no longer computes the diff totals with the helper"
  hasnt "$pr_scope_file" 'Assign that artifact to an evidence worker' \
    "$pr_scope_file kept the status evidence worker"
  hasnt "$pr_scope_file" 'frontend flag' \
    "$pr_scope_file kept the frontend flag nothing reads"
  # Nothing classifies a change's risk, and nothing asks for a depth: 56 of 64
  # classifications in two weeks of real runs came back at the deepest setting.
  # An unset depth is full; lowering it is the person's call.
  for f in "$pr_scope_file" "$pr_review_file"; do
    hasnt "$f" 'assurance-classification' "$f still runs a risk classifier"
    hasnt "$f" 'Risk tier' "$f still records a risk tier"
  done
  has "$pr_scope_file" 'record `full` and do not ask' \
    "$pr_scope_file asks for a review depth nobody set"
  has "$pr_review_file" 'Under `broad`, no roster is validated' \
    "$pr_review_file builds a roster for a broad-only review"
  has "$pr_review_file" 'the broad slot is the reader already running, never a second one' \
    "$pr_review_file lets the roster spawn a second broad PR reviewer"
  has "$pr_review_file" 'never a second broad' \
    "$pr_review_file's dispatch fragment re-dispatches the running broad reviewer"
  has "$outline_file" "A location the project's own instructions name wins over both defaults" \
    "$outline_file lost the instruction-named plan location"
  has "$outline_file" 'In a git worktree, and with no such location named' \
    "$outline_file lets the worktree default outrank an instruction-named plan location"
  has "$outline_file" 'Outside a git worktree, and with no such location named' \
    "$outline_file lets the temporary directory outrank an instruction-named plan location"
done
hasnt "$real_c/SKILL.md" "Codex's native path" \
  "the claude build explains its blocker mechanics through the other host"
hasnt "$real_x/SKILL.md" "Claude path's behavior" \
  "the codex build explains its blocker mechanics through the other host"
hasnt "$real_x/SKILL.md" 'where Claude was launched' \
  "the codex build carries a Claude-specific plan-path rule"

# The Style section is one shared source read by both skills. Every build of
# both targets carries it whole, host voice fragment included — a rule added to
# it must never reach one skill and not the other.
for f in "$real_c/SKILL.md" "$real_x/SKILL.md" "$real_c/pln-pr/SKILL.md" "$real_x/pln-pr/SKILL.md"; do
  has "$f" '## Style' "$f carries no Style section"
  has "$f" '### Message shape' "$f lost the shared message shapes"
  has "$f" '### Conversational voice' "$f lost the host voice fragment inside Style"
  has "$f" '### Echoing recorded decisions' "$f lost the shared formatting rules"
  has "$f" 'never an action not yet taken' "$f lost the shared forward-tense rule"
  has "$f" '### Saying the user decided something' "$f lost the rule for attributing a decision to the user"
  has "$f" 'only with a quote in the same sentence' "$f lets an attribution go out with no quote"
  has "$f" 'Adopting a plan chose no entry in it.' "$f treats a plan adoption as choosing each entry"
  has "$f" 'the words on screen, the value, the action' "$f lets a decision be named by a category word"
done

# A build check accepts a selected option's line as what the user asked for, so
# a part the agent wrote into every option has to be barred from that door, and
# an adopted entry has to stay the agent's.
for host_out in "$real_c" "$real_x"; do
  g_i="$host_out/phases/pln/interview.md"
  g_r="$host_out/phases/pln/review-approval.md"
  has "$g_i" 'An answer decides only what another answer on offer would have left out.' \
    "$g_i counts a part every option shared as chosen"
  has "$g_i" 'less anything every option on its list shared' \
    "$g_i lets a shared option clause stand as the quote that asks for a build"
  has "$g_i" 'A reply about something else picks nothing.' \
    "$g_i records a selection from a reply that picked nothing"
  has "$g_r" 'marked `(I mentioned this earlier)`' "$g_r lost the marker that says who said it"
  hasnt "$g_r" 'marked as already-said' "$g_r brought back the marker that reads as the user's words"
  has "$g_r" 'is never later cited as the user' "$g_r lets adoption turn an agent decision into the user's"
done

for host_out in "$real_c" "$real_x"; do
  host_out="$(cd "$host_out" && pwd -P)"
  router="$host_out/pln-simplify/SKILL.md"
  for phase in map-synthesize verify-record; do
    phase_file="$host_out/phases/pln-simplify/$phase.md"
    [ -s "$phase_file" ] || fail "missing /pln-simplify phase $phase"
    has "$router" "$phase_file" "the /pln-simplify router does not use the absolute $phase path"
  done
  has "$host_out/phases/pln-simplify/map-synthesize.md" "$host_out/phases/pln/outline.md" \
    'pln-simplify duplicated plan placement or the outline checkpoint'
  verify_record="$host_out/phases/pln-simplify/verify-record.md"
  has "$verify_record" 'verify HEAD still equals the tested commit' \
    'pln-simplify verification lost its unchanged-HEAD boundary'
  has "$verify_record" 'Do not revert, amend, or rewrite the simplification commits' \
    'pln-simplify verification can discard the work it failed to verify'
  # 1.146.0 removed the simplification cadence and its marker. Nothing ships
  # the helper, so a build that names it is an instruction to run a missing file.
  for built in "$host_out"/SKILL.md "$host_out"/*/SKILL.md "$host_out"/phases/*/*.md; do
    hasnt "$built" 'bin/pln-simplify' "$built names the removed simplification-cadence helper"
    hasnt "$built" 'PLN-SIMPLIFY-V1' "$built names the removed simplification marker"
  done
done

# The to-do-location flow is one source per host, included by both skills — a
# follow-up recorded by one and only offered by the other would be the same bug
# the write-by-default rule exists to fix. The global instructions file it reads
# is the one host-specific part, so each build must name its own path.
for f in "$real_c/phases/pln/finish-ship.md" "$real_x/phases/pln/finish-ship.md" "$real_c/phases/pln-pr/ship-watch.md" "$real_x/phases/pln-pr/ship-watch.md"; do
  has "$f" 'The to-do-location flow' "$f lost the to-do-location flow"
  has "$f" 'without asking' "$f does not record follow-ups without asking"
done
# The end-of-run sweep is the other half of that flow, shared the same way: a
# close that never looks at the run's own record reports whatever it happens to
# remember, and the to-do-location flow then has nothing to write.
for f in "$real_c/phases/pln/finish-ship.md" "$real_x/phases/pln/finish-ship.md" "$real_c/phases/pln-pr/ship-watch.md" "$real_x/phases/pln-pr/ship-watch.md"; do
  has "$f" "Sweep the run's own record" "$f lost the end-of-run sweep"
  has "$f" 'nothing outstanding says so' "$f does not report an empty sweep"
done

has "$real_c/phases/pln/finish-ship.md" '~/.claude/CLAUDE.md' "the claude build reads no global instructions file"
has "$real_x/phases/pln/finish-ship.md" '$CODEX_HOME/AGENTS.md' "the codex build reads no global instructions file"

# The flow's own ship clause. It used to read "in `/pln`, the Step 8 ship ask is
# a separate turn" — true of the branch that asks, false of the two PR-bearing
# branches, which contain no ask at all, and read as a turn boundary in front of
# every hand-off. The replacement names what the ask is separate from and states
# the PR-bearing case outright.
for f in "$real_c/phases/pln/finish-ship.md" "$real_x/phases/pln/finish-ship.md" \
  "$real_c/phases/pln-pr/ship-watch.md" "$real_x/phases/pln-pr/ship-watch.md"; do
  # The command token is the host's own: `/pln` on Claude Code, `$pln` on Codex.
  case "$f" in *real-codex*) pcmd='$pln' ;; *) pcmd='/pln' ;; esac
  has "$f" "In \`$pcmd\` the only ship ask is the one the \`implement only\`, absent and legacy branches make." \
    "$f does not say which branch the ship ask belongs to"
  has "$f" 'there is no ask at all: the hand-off is an action, not a question' \
    "$f still implies the PR-bearing branches ask before handing off"
  hasnt "$f" 'the Step 8 ship ask is a separate turn' \
    "$f still puts a turn boundary in front of every hand-off"
done
# And no bare step number in the fragment itself: it lands inside /pln-pr too,
# where Step 8 is a different step entirely, so "Step 8" there names the wrong
# one in two of the four generated targets. Asserted on the sources, because the
# generated files legitimately carry their own Step 8 headings.
for f in "$REPO_DIR/src/hosts/claude/todo-location.md" "$REPO_DIR/src/hosts/codex/todo-location.md"; do
  hasnt "$f" 'Step 8' "$f names a bare Step 8 that resolves to the wrong step inside /pln-pr"
done
# The two host copies differ in exactly one line — line 1, the host's own
# instruction-file paths. An edit that lands in one and not the other makes the
# two skills disagree about the same flow.
diff <(tail -n +2 "$REPO_DIR/src/hosts/claude/todo-location.md") \
     <(tail -n +2 "$REPO_DIR/src/hosts/codex/todo-location.md") >/dev/null \
  || fail "the two todo-location fragments have drifted apart below line 1"

# The same presupposition sat a second time in the host-neutral core, where one
# edit covers both hosts.
for f in "$real_c/phases/pln/finish-ship.md" "$real_x/phases/pln/finish-ship.md"; do
  has "$f" 'Under either PR-bearing value there is no ask to be separate from' \
    "$f still asserts a Step 8 ask on the paths that have none"
  hasnt "$f" 'never folded into Step 8' "$f still folds the to-do flow into an ask that may not exist"
done

# The ship hand-off fires from durable state rather than from a position in the
# step sequence: a to-do question, a compaction, a restart or an interruption
# all leave a positional trigger behind with the PR still unopened. Both bounds
# are asserted — without the start bound a resumed run ships past its own
# verification, and without the end bound every turn of the review cycle the
# hand-off launched is told to hand off again.
for f in "$real_c/phases/pln/finish-ship.md" "$real_x/phases/pln/finish-ship.md"; do
  has "$f" 'False until Steps 6 and 7 are recorded done' \
    "$f has no start bound on the ship hand-off"
  has "$f" 'True from there until PR identity is durable' \
    "$f has no end bound on the ship hand-off"
  has "$f" 'the hand-off is the first action of the turn' \
    "$f lets a message go out in place of the hand-off"
  hasnt "$f" 'Hand off immediately at the end of Step 7' \
    "$f still triggers the hand-off from a position in the step sequence"
done

# ─── the to-do-list close, and the declaration it reads ───────────────────────
# Step 7's to-do-list close has the same defect the hand-off above was repaired for,
# and one the hand-off does not: it leaves no durable mark, so a close that
# never ran reads exactly like one that did. Its trigger is therefore a
# condition over durable state with both bounds and a turn rule of its own —
# and the close runs *before* the wrap-up message, the opposite of the hand-off.
#
# Each of the last four assertions pins a paragraph a later edit could delete
# with every other assertion here still passing: the archive-falsification read,
# the bound's subject noun, the refusal state, and the third state where a
# declared id carries no claim result at all.
for f in "$real_c/phases/pln/finish-ship.md" "$real_x/phases/pln/finish-ship.md"; do
  has "$f" 'False until the sweep has filed' \
    "$f has no start bound on the to-do-list close"
  has "$f" 'True from there until every id this run claimed carries an outcome' \
    "$f has no end bound on the to-do-list close"
  has "$f" "the close is the turn's first action and precedes the wrap-up message" \
    "$f lets the wrap-up message go out ahead of the to-do-list close"
  hasnt "$f" 'Close the to-do list at the end of Step 7' \
    "$f still triggers the to-do-list close from a position in the step sequence"
  # The close has to survive a restart, and the hand-off must not fire on a turn
  # where it never ran: one list entry and one clause, in two other passages.
  has "$f" 'Persist verification results, follow-ups, the to-do-list close, Ship choice, PR base' \
    "$f does not persist the to-do-list close before reporting completion"
  has "$f" 'the to-do-list close below has run' \
    "$f lets the ship hand-off fire on a turn where the close never ran"
  # A plan that lies about its own id is the one direction the to-do list can
  # falsify: a genuinely archived record is gone from items/, so its presence there
  # under this run's holder contradicts the plan's prose.
  has "$f" 'Also true while any id the plan records as archived still has a live record' \
    "$f does not falsify a plan's archive claim against the live to-do list"
  # The bound is stated over the claimed set, never the declared set — the two
  # are the same extension only until a refusal, and a refused id must not hold
  # the run short of Phase: complete.
  has "$f" "The claimed set is the ids the dashboard's \`## To-do items\` section records as claimed." \
    "$f does not name the claimed set as the to-do-list close's subject"
  hasnt "$f" 'until every declared id carries' \
    "$f states the to-do-list close's bound over the declared set"
  # Three states, not two: recorded success, recorded refusal, and no record at
  # all. The third is reachable — the helper writes the holder under its lock
  # and returns before the plan-side write — and nothing recovers it.
  has "$f" 'An id whose record there is a refusal' \
    "$f does not exempt a refused id from the to-do-list close's bound"
  has "$f" 'An id carrying no recorded claim result at all has not been shown to be outside it either' \
    "$f lets a declared id with no recorded claim result reach Phase: complete"
  has "$f" 'Neither state is read off the absence of the other.' \
    "$f infers a refusal from a missing claim result, or the reverse"
done

# The declaration the close reads is written in three phases, and only one of
# them is reached by the dashboard-skeleton section list further down. The other
# two land here: the write ordered at adoption, and the claim-time result write
# that is the close's only durable input. Delete either and every assertion
# above still passes while the close gates on a field nothing fills in.
for f in "$real_c/phases/pln/outline.md" "$real_x/phases/pln/outline.md"; do
  has "$f" '- **To-do items** — the ids from the project to-do list this run takes' \
    "$f does not define the To-do items field under Tracker contents"
  has "$f" "amended at claim time with each id's claim result, and amended again at the close" \
    "$f defines To-do items as set once, like Ship, rather than amended three times"
done
for f in "$real_c/phases/pln/review-approval.md" "$real_x/phases/pln/review-approval.md"; do
  has "$f" '`- none taken` when it takes none' \
    "$f does not give a run taking no to-do items an explicit none value to write"
  # The create-when-missing clause, not a bare Record line: it is the section's
  # only origin for a plan upgrading into the field, and what narrows the
  # close's absent-section escape to plans adopted before the field existed.
  has "$f" 'Create the section above `## Ship` when the plan does not carry one.' \
    "$f does not create the To-do items section when the plan carries none"
  has "$f" 'Adoption is not recorded while the section still reads `- (not yet declared)`' \
    "$f records adoption with the To-do items field left unanswered"
done
for f in "$real_c/phases/pln/implementation.md" "$real_x/phases/pln/implementation.md"; do
  has "$f" "The dashboard's \`## To-do items\` section names what this run takes" \
    "$f does not read the declared set from the dashboard field"
  # todo-format is not included into this file, so this clause is the claim
  # rule's only statement anywhere in the implementation phase for a plan
  # adopted before the field existed.
  has "$f" 'A plan adopted before that section existed carries no field to read; declare the items in this turn and claim them the same way.' \
    "$f leaves the per-item claim rule unstated for a plan carrying no field"
  has "$f" "Write each attempt's result back beside its declared id as the attempt is made, not later" \
    "$f does not anchor the claim-result write to the attempt"
  has "$f" 'the holder from `HELD_BY`, or, when the refusal names no holder, the resource the check reported' \
    "$f records a refusal in only one of the helper's two refusal forms"
done

# ─── the held set is ordered, and the heaviest unit is not deferred ──────────
# "Send the first unit" never said which is first, so a run sent a one-line
# leftover question and wrote "that comes to you next" about a verification
# result contradicting half a decision the user had made — the one thing the
# filter's override says reaches them regardless.
for f in "$real_c/phases/pln/implementation.md" "$real_x/phases/pln/implementation.md" \
         "$real_c/phases/pln/interview.md" "$real_x/phases/pln-pr/fix.md"; do
  has "$f" 'Which unit goes first is not arbitrary' "$f leaves the held set unordered"
  has "$f" 'lands on a decision the user already made goes first' \
    "$f does not put a unit landing on a user decision first"
  has "$f" 'is the tell' "$f does not name deferral of the heavier unit"
  has "$f" 'The question repeats what it is about, in the question' \
    "$f lets a question point at scrollback instead of restating its subject"
  has "$f" 'scrolled past the last ten minutes without stopping' \
    "$f does not test the question against a user who was not watching"
done

# ─── both hosts have a deterministic turn boundary, not just Codex ───────────
# The finish-check gate shipped in the Codex fragment only. The Claude build had
# the shared prose rule and no mechanical gate, and a real run ended 151 turns
# back at the user — several announcing that the next item was already running.
for f in "$real_c/phases/pln/implementation.md" "$real_x/phases/pln/implementation.md"; do
  has "$f" 'Manifest-backed turn boundary' "$f has no deterministic implementation turn boundary"
  has "$f" 'Never send a final response from' "$f permits a final response mid-implementation"
  has "$f" 'pln-scheduler finish-check' "$f ends the phase without the deterministic gate"
done
# The named failure shape is Claude's; the run that produced it was Claude's.
has "$real_c/phases/pln/implementation.md" 'is the shape to recognise and not send' \
  "the claude build does not name the progress-report stop it actually makes"

# ─── a request typed mid-run is dispatched, not typed into the tree ──────────
# The hard constraint covered adopted items, and the whole dispatch apparatus is
# built around them — so a follow-up the user types matched no path and the
# coordinator just edited. Measured: 18 source-file edits by a coordinator that
# also delegated 8 subagents, context at 198k of a 258k window, and a two-word
# follow-up costing 20 minutes inside one inference.
for f in "$real_c/SKILL.md" "$real_x/SKILL.md"; do
  has "$f" 'A change the user asks for after adoption is an item' \
    "$f lets a mid-run request bypass the never-inline constraint"
done
for f in "$real_c/phases/pln/implementation.md" "$real_x/phases/pln/implementation.md"; do
  has "$f" 'becomes a node; it is not the coordinator' \
    "$f leaves a mid-run change request with no dispatch path"
  has "$f" 'No change bypasses its durable record, one writer, or coordinator-owned git' \
    "$f lets the smallest request be the one done inline"
  has "$f" 'append it to the manifest with its own write lease' \
    "$f does not say a typed-in change escapes the durable record"
done
for f in "$real_c/phases/pln-pr/fix.md" "$real_x/phases/pln-pr/fix.md"; do
  has "$f" 'becomes a durable cluster with its own lease and checkpoint' \
    "$f leaves a mid-run change request with no cluster path"
done

# ─── the post-fix verifier judges rather than re-executes ────────────────────
# A trivial follow-up still gets a fresh reader — the coordinator validated
# the fix and may not certify its own triviality. But a fresh reader that
# rebuilds its context to re-run tests the fix worker ran minutes earlier spends
# its whole cost before reaching the judgment. Observed: 3.6 min on a two-file
# change, ending in the same 27/27 already on record.
for f in "$real_c/phases/pln-pr/fix.md" "$real_x/phases/pln-pr/fix.md"; do
  has "$f" 'That verifier judges; it does not rebuild what the fix already proved' \
    "$f re-runs evidence the fix worker already produced"
  has "$f" 'reruns a suite only where the evidence is absent, incomparable, or produced under a different fingerprint' \
    "$f drops the cases where re-running is still required"
  has "$f" 'may not also certify that no deeper review was needed' \
    "$f lost why the post-fix reader is fresh"
  # Fix briefs stay inline; clean post-fix assurance uses the shared merger
  # contract and the same validated prepared inventory as initial admission.
  has "$f" 'Post-fix assurance uses' \
    "$f lost the post-fix assurance contract route"
  has "$f" 'post-fix verifier mode' \
    "$f does not distinguish clean verification from new-finding admission"
  has "$f" 'pln-build-review-brief" --mode pr-merge' \
    "$f post-fix merge gets no prepared brief"
  # Execution is linear since 1.60.0: no isolated worktree is assigned.
  hasnt "$f" 'assigned isolated worktree' \
    "$f still sends a fix worker to an isolated worktree execution no longer creates"
done

# ─── one node is not a scheduling problem ────────────────────────────────────
# The schedule worker exists to make judgments the coordinator must not invent:
# order, leases, cohort boundaries. With a single node none of those exist, and
# a real run spent 3.6 minutes of frontier effort answering a question with one
# possible answer while the user waited for a one-file fix.
for f in "$real_c/phases/pln-pr/fix.md" "$real_x/phases/pln-pr/fix.md"; do
  has "$f" 'No worker schedules a repair round' \
    "$f spawns a scheduling worker for a repair round"
  # The merge that declared the clusters writes their node file; no round
  # spawns a scheduling worker (5-7 min each, ~25 min over one run).
  hasnt "$f" 'With two or more clusters' "$f still spawns a scheduling worker per repair round"
  hasnt "$f" 'Parallelize only one manifest wave' \
    "$f still describes parallel fix waves that execution no longer has"
done
for f in "$real_c/phases/pln/implementation.md" "$real_x/phases/pln/implementation.md"; do
  # A plan of three or fewer items runs in plan order: the coordinator writes the
  # node file, and only an undeclared write set or a forward dependency sends
  # it to the worker (3 min of a two-item run, 2026-09-30).
  has "$f" 'With three or fewer pending items, write `<plan-dir>/schedule-nodes.tsv` yourself' \
    "$f spawns a scheduling worker for a small plan"
  has "$f" 'names a later dependency, or leaves a needed boundary unsettled sends the plan to the worker' \
    "$f orders a small plan against a dependency its text declares"
done

# Shipping's final graph belongs after independent review and repairs. An
# implement-only endpoint retains final tests and independent source assurance.
for host_dir in "$real_c" "$real_x"; do
  has "$host_dir/phases/pln/implementation.md" 'Do not assign the final graph merely because an item is last' \
    "$host_dir still runs shipping verification at the last item"
  has "$host_dir/phases/pln/implementation.md" 'A checkpoint is mechanical recovery, not independent source judgment' \
    "$host_dir retains duplicate substantive checkpoint review"
  has "$host_dir/phases/pln/finish-ship.md" 'Verification: deferred to pln-pr' \
    "$host_dir does not defer adopted PR verification"
  has "$host_dir/phases/pln/finish-ship.md" 'bin/pln-gauntlet reuse --status' \
    "$host_dir lost exact candidate verification reuse"
  has "$host_dir/phases/pln/finish-ship.md" 'An endpoint that returns without a PR retains independent plan-satisfaction assurance' \
    "$host_dir assumes an absent PR will supply assurance"
  has "$host_dir/phases/pln-pr/fix.md" 'New findings or ambiguity require a separate adjudicator' \
    "$host_dir lets a reader admit its own new repair claim"
  has "$host_dir/SKILL.md" 'record ordinary `UPGRADE_AVAILABLE` as deferred' \
    "$host_dir changes the adopted instruction version mid-run"
  has "$host_dir/SKILL.md" 'If installed `VERSION` differs from the pin' \
    "$host_dir silently mixes instruction releases"
  has "$host_dir/phases/pln/outline.md" 'A shared name or dependency link does not add work' \
    "$host_dir automatically adopts related tickets"
  has "$host_dir/phases/pln/review-approval.md" 'never an item merely because it is related and ready' \
    "$host_dir silently broadens scope at adoption"
done
has "$REPO_DIR/src/workers/item-implementation.md" 'unrelated items and settled research are not intake' \
  'the implementation worker re-reads unrelated plan items'
has "$REPO_DIR/src/workers/item-implementation.md" 'Any edit after recorded passing evidence requires applicable checks on the new source' \
  'item continuation reuses stale proof'

# Bookkeeping stays with the coordinator: the closing sweep, a version bump and
# a version-only conflict each cost a worker 3.5-5.5 minutes on one run.
for host_dir in "$real_c" "$real_x"; do
  for f in "$host_dir/phases/pln/finish-ship.md" "$host_dir/phases/pln-pr/ship-watch.md"; do
    has "$f" 'no worker does the sweep' "$f lets a worker do the closing sweep"
  done
  has "$host_dir/phases/pln-pr/ship-watch.md" 'Make the bump yourself; no worker makes it' \
    "$host_dir ship-watch sends a version bump to a worker"
  has "$host_dir/phases/pln-pr/ship-watch.md" 'rebase and resolve them yourself' \
    "$host_dir ship-watch sends a version-only conflict to a worker"
done

# ─── /pln describes no parallel item execution ───────────────────────────────
# Execution is linear since 1.60.0, and 1.96.0 cleared the /pln-pr side. The
# /pln router, its phases and the item contract kept isolated worktrees, sibling
# waves and a blocker that retained its own tree while independent items ran on.
for f in "$real_c/SKILL.md" "$real_x/SKILL.md" "$real_c"/phases/pln/*.md \
         "$real_x"/phases/pln/*.md "$REPO_DIR/src/workers/item-implementation.md"; do
  for stale in 'isolated disjoint' 'isolated sibling' 'isolated worktree' \
    'retained worktree' 'assigned worktree' 'exclusive worktree' \
    'proven-independent' 'whose lease does not touch'; do
    hasnt "$f" "$stale" "$f still describes parallel item execution: $stale"
  done
done

# ─── a setup gap survives to somewhere the user will actually read it ────────
# Said only in the turn it happens, the substitution notice is lost behind hours
# of unattended output — the same disappearance as writing it to the review
# record and nowhere else, moved from a file nobody reopens into a transcript
# nobody scrolls back through.
for f in "$real_c/phases/pln/review-approval.md" "$real_x/phases/pln/review-approval.md" \
         "$real_c/phases/pln-pr/review.md" "$real_x/phases/pln-pr/review.md"; do
  has "$f" 'say it again at the next place the run actually stops' \
    "$f leaves the substitution notice in scrollback"
  has "$f" 'whichever comes first' "$f does not name where the carried notice lands"
  has "$f" 'Say it once at that stop and drop it' \
    "$f turns a carried notice into a repeated one"
done

# ─── the not-authenticated remedy is concrete on the host that needs it ──────
# `REASON=<peer>-not-authenticated` means installed, logged in, and walled off
# from its credential store. On macOS that is Codex's sandbox denying the login
# keychain, and the fix is one config key — so the Codex build names it and the
# Claude build, which has no such boundary, carries the portable sentence only.
for f in "$real_x/phases/pln/review-approval.md" "$real_x/phases/pln-pr/review.md"; do
  has "$f" 'network_access = true' "$f does not name the setting that restores a walled-off peer"
  has "$f" 'so it is the user' "$f recommends a sandbox change instead of offering it"
  has "$f" 'Never edit their configuration' "$f lets the run change the sandbox settings itself"
done
for f in "$real_c/phases/pln/review-approval.md" "$real_c/phases/pln-pr/review.md"; do
  hasnt "$f" 'network_access' "the claude build carries a Codex-only sandbox remedy"
  has "$f" 'installed and answered its own probe with a refusal' \
    "$f lost the portable not-authenticated explanation"
done

# ─── the broad reviewer starts first, on each host's own terms ──────────────
# Claude joins a named background Agent beside the roster's Workflow.
for f in "$real_x/phases/pln/review-approval.md" "$real_x/phases/pln-pr/review.md"; do
  hasnt "$f" 'named background `Agent`' "the codex build carries Claude's broad-reviewer handle"
  hasnt "$f" 'assurance-classification' "$f still runs a risk classifier"
done
has "$real_x/phases/pln/review-approval.md" 'The broad reviewer first' \
  'the codex plan review does not start the broad reviewer first'
has "$real_x/phases/pln-pr/review.md" 'Step 3 started the broad reviewer first' \
  'the codex PR review does not start the broad reviewer first'
for f in "$real_c/phases/pln/review-approval.md" "$real_c/phases/pln-pr/review.md"; do
  has "$f" 'named background `Agent`' "$f does not hold the early broad reviewer as its own Agent"
done
has "$real_c/phases/pln-pr/review.md" "wait for its notification as well as the Workflow's" \
  'the claude PR review builds the merge before the early broad reviewer returns'

# ─── the Codex fragment now asserts the overlap, because a run proved it ─────
# It was deliberately silent from 1.25.0 until a real run existed.
has "$real_x/phases/pln/review-approval.md" 'Verified on a real Codex run' \
  'the codex plan review no longer records whether the peer overlap works'
hasnt "$real_c/phases/pln/review-approval.md" 'Verified on a real Codex run' \
  "the claude build carries Codex's run evidence"

# ─── the adversarial substitute starts when the host has a slot for it ───────
# The shared rule once said "a substitute's spawn among the other spawns" on
# both hosts. On Codex's default four slots (coordinator included) three readers
# fill the session, so that was unfollowable, and every observed Codex round
# spawned the substitute only when the first reader finished — while the peer's
# usage-limit notice reached the user as a bare STATUS=error. So the shared text
# is host-neutral and each host's roster instructions carry its own timing: on
# Claude, among the other spawns; on Codex, at once, else the first freed slot,
# and a peer already out of quota is skipped for the rest of that review.
for f in "$real_c/phases/pln/review-approval.md" "$real_x/phases/pln/review-approval.md" \
         "$real_c/phases/pln-pr/review.md" "$real_x/phases/pln-pr/review.md"; do
  has "$f" 'Start it as soon as the host has a slot for it' \
    "$f lost the host-neutral substitute timing rule"
  hasnt "$f" "a substitute's spawn among the other spawns" \
    "$f still carries the unconditional shared timing Codex's slot cap forbids"
  has "$f" '`<peer>-usage-limit` means the peer ran and its provider refused it for quota' \
    "$f does not relay why a peer that ran failed"
done
# A plan review has no same-model substitute: its adversarial slot is the
# peer's alone, so only the PR review carries each host's substitute timing.
for f in "$real_c/phases/pln/review-approval.md" "$real_x/phases/pln/review-approval.md"; do
  has "$f" 'A plan review has no substitute' "$f lost the plan roster's no-substitute rule"
  has "$f" 'roster --surface plan' "$f builds a plan roster with PR review's specialists"
  hasnt "$f" "substitute's spawn goes among the other spawns" "$f still spawns a plan-review substitute"
  hasnt "$f" 'first slot a finished reader frees' "$f still spawns a plan-review substitute"
done
for f in "$real_c/phases/pln-pr/review.md"; do
  has "$f" "substitute's spawn goes among the other spawns" \
    "$f lost Claude's substitute timing"
  hasnt "$f" 'first slot a finished reader frees' "$f carries Codex's slot-cap timing"
  hasnt "$f" 'max_concurrent_threads_per_session' "$f names a Codex setting"
done
for f in "$real_x/phases/pln-pr/review.md"; do
  hasnt "$f" 'among the other spawns' "$f tells Codex to spawn a fourth reader its slots cannot hold"
  has "$f" "the moment the peer's no-send or failure is known" \
    "$f waits for a reader before spawning the substitute"
  has "$f" 'Only if that spawn is refused for capacity' "$f lost the capacity fallback"
  has "$f" 'first slot a finished reader frees' "$f does not say where a refused substitute goes"
  has "$f" 'close a finished reader to free it; never a running one' \
    "$f frees a slot by closing a running reader"
  # Named only because a manual check showed it changes the stated slot count
  # (2026-09-22, gpt-5.6-sol: 4 by default, 6 with the key at 6), and only as
  # the user's own setting.
  has "$f" 'features.multi_agent_v2.max_concurrent_threads_per_session' \
    "$f does not name the user's setting that raises the slot count"
  has "$f" 'pln never writes it' "$f lets the run change the user's Codex config"
  has "$f" 'A peer already out of quota is not called again in the same review' \
    "$f calls a peer it already knows is out of quota"
  has "$f" 'since the limit resets' "$f skips the peer beyond the review that saw the limit"
done

# ─── a plan directory outside the repository gets a writable artifact root ───
# A native subagent inherits the coordinator's write boundary, and neither host
# extends it for a child. So a project whose instructions put plans in
# ~/Documents left native reviewers able to read the plan and unable to write
# beside it, and the run improvised a location per worker.
for f in "$real_c/phases/pln/outline.md" "$real_x/phases/pln/outline.md"; do
  has "$f" 'not writable by a worker, so allocate an artifact directory that is' \
    "$f sends workers at a plan directory they cannot write"
  has "$f" 'pln-artifacts-' "$f names no writable artifact root"
  has "$f" 'the plan directory remains the record' \
    "$f lets the artifact directory hold something durable"
done
for f in "$real_c/phases/pln/implementation.md" "$real_x/phases/pln/implementation.md"; do
  has "$f" 'the directory the worker could actually write' \
    "$f validates envelopes against a root the worker may not have reached"
done
# /pln-pr had no such rule: its fix workers wrote into ~/Documents, every write
# went to Codex's approval reviewer, and one decline stopped the run to ask the
# owner to re-authorize a PR they had already chosen.
for f in "$real_c/phases/pln-pr/scope-baseline.md" "$real_x/phases/pln-pr/scope-baseline.md"; do
  has "$f" 'Owner constraints, Worker artifacts,' "$f does not record a worker artifact root in State"
  has "$f" 'pln-artifacts-' "$f names no writable artifact root for /pln-pr workers"
  has "$f" 'the directory the worker could actually write' \
    "$f validates /pln-pr envelopes against a root the worker may not have reached"
done
for f in "$real_c/phases/pln-pr/ship-watch.md" "$real_x/phases/pln-pr/ship-watch.md"; do
  has "$f" "both mean the ledger's \`Worker artifacts\`" "$f points the gauntlet worker at the plan root"
done
has "$real_x/SKILL.md" 'Never ask the user to re-authorize work the plan or ledger already records' \
  "codex /pln treats an approval-review decline as a user question"

# ─── an optional review field is omitted, never abbreviated ──────────────────
for f in "$real_c/phases/pln-pr/review.md" "$real_x/phases/pln-pr/review.md"; do
  has "$f" 'Omit either object entirely rather than emitting a partial one' \
    "$f lets a partial optional object take its whole artifact down"
done

# ─── the ask lane is about who can answer, not only what is at stake ─────────
# A real /pln run put its own verification bookkeeping to the user as an a)/b)/c)
# question — whether a carried-forward shell check should be annotated, edited or
# dropped — and got back "I don't understand any of this." The fork test asked
# whether the consequence was material, which it looked, and never whether the
# user was better placed to answer than the agent, which they were not.
for f in "$real_c/SKILL.md" "$real_x/SKILL.md"; do
  has "$f" "rules out this run's own apparatus" \
    "$f still lets a question about the run's own bookkeeping reach the user"
  has "$f" 'they cannot answer it better than you can' \
    "$f does not test who is better placed to answer"
  has "$f" "I don't understand any of this" \
    "$f lost the strongest tell that the ask lane is miscalibrated"
done

# ─── a wait with no news produces no message ─────────────────────────────────
# The lifecycle fragment already forbade manufactured heartbeats, and a real run
# sent 77 of them at a median 1.1 minutes apart anyway — each a full turn over
# the whole session context to report that nothing had happened. A prohibition
# with no test for the case that triggers it is a prohibition that loses.
for f in "$real_c/phases/pln/implementation.md" "$real_x/phases/pln/implementation.md" \
         "$real_c/phases/pln/interview.md" "$real_x/phases/pln-pr/review.md"; do
  has "$f" 'A wait that returns nothing new earns no message' \
    "$f lets a quiet wait produce a status message"
  has "$f" 'wait again' "$f does not say what to do instead of narrating"
done

# ─── how wide the interview's research fan-out goes ───────────────────────────
# Item research is read-only and per-item independent, so it is dispatched in
# waves rather than one worker at a time. The width is a host fact — Claude Code
# admits 20 concurrent subagents, Codex caps spawned threads per session with a
# default that is documented two ways — so each build carries its own number and
# never the other's, and the shared reason lives in the core.
has "$real_c/phases/pln/interview.md" 'Wave width: up to 15 item workers at once' \
  "the claude build lost its own research fan-out width"
hasnt "$real_c/phases/pln/interview.md" 'up to 3 item workers' \
  "the claude build carries Codex's narrower research fan-out width"
has "$real_c/phases/pln/interview.md" 'CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS' \
  "the claude build does not honour a user-configured subagent cap"
has "$real_x/phases/pln/interview.md" 'Wave width: up to 3 item workers at once' \
  "the codex build lost its own research fan-out width"
hasnt "$real_x/phases/pln/interview.md" 'up to 15 item workers' \
  "the codex build carries Claude Code's wider research fan-out width"
has "$real_x/phases/pln/interview.md" 'max_concurrent_threads_per_session' \
  "the codex build does not honour a user-configured thread cap"
for f in "$real_c/phases/pln/interview.md" "$real_x/phases/pln/interview.md"; do
  has "$f" 'Dispatch the item workers together in waves, await the wave' \
    "$f does not dispatch item research concurrently"
  has "$f" 'is dispatched after the wave that raised it' \
    "$f does not keep a premise-changing follow-up worker after its wave"
  # A follow-up worker costs the user minutes before the item's question, so
  # it has a closed list of triggers; one re-checking a source the envelope
  # already cited met none of them and still ran.
  has "$f" 'No follow-up worker is dispatched except on one of four triggers' \
    "$f lets a follow-up worker run without one of its four triggers"
  has "$f" 'adds a mandated rule the item'"'"'s research brief did not carry' \
    "$f lost the late pre-flight mandate from the follow-up triggers"
done

# ─── the question is the last thing on screen ────────────────────────────────
# Where a tool call returns only a receipt, its output prints when the result is
# delivered. A run whose Poll returned an older script's result sent its question
# and then had a diff printed over it, and answered the wake-up with a one-line
# stub of the question. The phases carry both halves; the claude router carries
# the first, because the readiness questions come before any phase file is read.
for host_out in "$real_c" "$real_x"; do
  for f in "$host_out"/phases/pln/{outline,interview,review-approval,blocker,finish-ship}.md \
           "$host_out"/phases/pln-pr/{blocker,ship-watch}.md; do
    has "$f" 'everything sent before it has come back first' \
      "$f lets a question go out before the calls ahead of it have returned"
    has "$f" 'until a result has arrived for every call this turn sent' \
      "$f does not say how to tell a receipt from a result"
    has "$f" 'never holds a question up for work it does not need' \
      "$f makes a question wait for work only a later one uses"
    has "$f" 'says nothing, or sends the whole question again' \
      "$f lets a woken run shorten its open question"
  done
done
has "$real_c/SKILL.md" "Write the text only once every call's own result is back" \
  "the claude router lets a late notification result print over a question"

# ─── earlier deployment steps come up only at the start of a new plan ────────
# The question sat in the readiness sweep, which every compaction reruns: a run
# the user had just told to continue its review stopped to ask about another
# pull request's deploy. The outline phase is the only file a new plan starts
# in, so the call lives there and in no router and no other phase.
for host_out in "$real_c" "$real_x"; do
  callers="$(cd "$host_out" && grep -rlF 'bin/pln-todo deploy-steps' SKILL.md */SKILL.md phases | sort | tr '\n' ' ')"
  [ "$callers" = 'phases/pln/outline.md ' ] \
    || fail "$host_out runs the deployment-step check from '$callers', not from the outline phase alone"
  has "$host_out/phases/pln/outline.md" 'While this run has no `PLAN.md` and this conversation has not already asked' \
    "$host_out/phases/pln/outline.md asks about earlier deployment steps in a plan already under way"
  has "$host_out/phases/pln/outline.md" "Not an earlier pull request's deployment steps" \
    "$host_out/phases/pln/outline.md lets an unattended run stop on the deployment-step question"
done

# ─── the approval gate suggests compacting a long conversation ───────────────
# Only the claude build has a transcript to measure. The letters are written
# down first because the reply arrives after the compaction, and a letter read
# against a lossy summary could adopt a different option.
hook_gate="$(cd "$real_c" && pwd -P)"
has "$real_c/phases/pln/review-approval.md" "$hook_gate/bin/pln-context-size" \
  "the claude approval gate does not measure the conversation"
has "$real_c/phases/pln/review-approval.md" 'type `/compact` first, then send your letter' \
  "the claude approval gate never suggests compacting"
has "$real_c/phases/pln/review-approval.md" 'is read against that record, never against the summary' \
  "the claude approval gate reads a letter sent after a compaction from the summary"
has "$real_c/phases/pln/review-approval.md" 'once they have chosen, start building whatever the size' \
  "the claude approval gate lets a run stop after adoption to suggest compacting"
while IFS= read -r f; do
  case "$f" in
    "$real_c/phases/pln/review-approval.md") ;;
    *) fail "$f names pln-context-size; only the claude approval gate uses it" ;;
  esac
done < <(grep -rlF 'pln-context-size' "$real_c" "$real_x" --include='*.md')

# ─── a plan wider than one wave still asks its first question early ───────────
# The held-output rule releases when the work quiesces, and waves made "the
# work" bigger than the items the walk has reached: a plan needing four waves
# would hold every question until the last one landed, restoring the whole
# delay the waves were added to remove.
for f in "$real_c/phases/pln/interview.md" "$real_x/phases/pln/interview.md"; do
  has "$f" 'the walk begins when the first wave lands' \
    "$f waits for every wave before the walk begins"
  has "$f" 'does not hold back a question about an item already researched' \
    "$f lets a wave for unreached items hold back an answered item's question"
  has "$f" 'What is never split is a single item' \
    "$f does not keep one item's own research ahead of its own question"
  has "$f" 'Every active item is researched before the walk begins' \
    "$f no longer says plainly that research is all-items-first"
done

# ─── item research starts at the outline checkpoint ──────────────────────────
# A measured run spent 21 minutes at the checkpoint and then 16 more before the
# first item question, of which the research wave was 3. So the checkpoint turn
# dispatches the first wave before its prompt and ends with it running. The
# dispatch rules live in one fragment both phases include, each dispatch writes
# to its own path under a recorded checksum, and the one lifecycle exception
# that lets the turn end names only pre-flight and that wave.
for host_out in "$real_c" "$real_x"; do
  outline_file="$host_out/phases/pln/outline.md"
  interview_file="$host_out/phases/pln/interview.md"
  for f in "$outline_file" "$interview_file"; do
    [ "$(grep -cF 'Every dispatch is recorded before it runs' "$f")" = "1" ] \
      || fail "$f does not carry the shared research-wave fragment exactly once"
    has "$f" 'Dispatch the item workers together in waves, await the wave' \
      "$f lost the moved wave-dispatch rule"
    has "$f" '`--status dispatched`' "$f does not record a dispatch before it runs"
    has "$f" '`results/item-<N>.<seq>.txt`' "$f lets two dispatches share one results path"
    has "$f" "Every earlier row's result is superseded and never read" \
      "$f may read a superseded dispatch's result"
    has "$f" '**A dropped item** — its result is never read' "$f may use a struck item's result"
    has "$f" 'no longer matches** the item as it stands' "$f reuses research for an edited item"
    has "$f" 'it is orphaned. Dispatch afresh at the next sequence' \
      "$f has no rule for a dispatch whose worker a restart lost"
  done
  has "$outline_file" '### Item research at the checkpoint' "$outline_file does not dispatch research at the checkpoint"
  has "$outline_file" 'dispatches the first wave before the verbatim prompt' \
    "$outline_file does not dispatch the first wave before the checkpoint prompt"
  has "$outline_file" 'less every worker still in flight, a running pre-flight included' \
    "$outline_file sizes the checkpoint wave without counting pre-flight"
  has "$outline_file" 'Delegated mode dispatches nothing here' "$outline_file changed delegated-mode dispatch"
  has "$outline_file" "The active-turn lifecycle's one named exception lives here" \
    "$outline_file cannot end the checkpoint turn with research running"
  has "$outline_file" 'the pre-flight research worker, and the checkpoint' \
    "$outline_file does not name exactly what the exception covers"
  has "$outline_file" 'gets no output at all — no tool call and no text' \
    "$outline_file lets a wake-up under the open checkpoint print"
  # The checkpoint's own turn boundary is unchanged: dispatch is not a question.
  has "$outline_file" 'Dispatching is not a question, it shows the user nothing, and it does not move the stop' \
    "$outline_file lets checkpoint dispatch change the stop"
  for rel in phases/pln/outline.md phases/pln/interview.md phases/pln/implementation.md phases/pln-pr/review.md; do
    has "$host_out/$rel" 'The outline phase names the one exception to this paragraph, and nothing else is one' \
      "$host_out/$rel does not bound the lifecycle's exception to the outline phase"
  done
done
has "$real_c/phases/pln/outline.md" 'Wave width: up to 15 item workers at once' "the claude outline has no wave width"
has "$real_c/phases/pln/outline.md" 'the wave is one `Workflow` fan-out' "the claude checkpoint wave can wake the coordinator once per item"
hasnt "$real_c/phases/pln/outline.md" 'children outlive the turn' "codex checkpoint mechanics leaked into the claude build"
has "$real_x/phases/pln/outline.md" 'Wave width: up to 3 item workers at once' "the codex outline has no wave width"
has "$real_x/phases/pln/outline.md" 'At the outline checkpoint the children outlive the turn' "the codex build does not say checkpoint children survive the turn"
hasnt "$real_x/phases/pln/outline.md" 'Workflow' "claude checkpoint mechanics leaked into the codex build"
has "$real_x/SKILL.md" "Only the outline phase's lifecycle exception, preflight and the checkpoint wave, may be left running" \
  "the codex router's reconcile rule contradicts the outline exception"
# The checksum command is run, not only read: it must select one item's row and
# section, ignore a numbered list inside another item, and move on an edit.
sum_cmd="$(awk '/^```bash$/{b=1;next} /^```$/{b=0} b && /cksum$/' "$real_c/phases/pln/outline.md")"
[ -n "$sum_cmd" ] || fail "the outline carries no runnable item checksum command"
sum_dir="$(mktemp -d "${TMPDIR:-/tmp}/pln-itemsum.XXXXXX")"
printf '## Status\n\n1. Export — ⬜ pending\n2. Delete — ⬜ pending\n\n## Open questions\n\n1. stray\n\n---\n\n## Item details\n\n### 1. Export\n\nbody one\n\n### 2. Delete\n\n1. step\n' > "$sum_dir/PLAN.md"
item_sum() { (cd "$sum_dir" && eval "${sum_cmd//<N>/$1}"); }
sel="$(cd "$sum_dir" && eval "$(printf '%s' "${sum_cmd//<N>/1}" | sed 's/ | cksum$//')")"
[ "$sel" = "$(printf '1. Export — ⬜ pending\n### 1. Export\n\nbody one\n')" ] \
  || fail "the item checksum command selects the wrong lines: $sel"
one="$(item_sum 1)"; two="$(item_sum 2)"
sed -i.bak 's/^1\. step$/1. step changed/' "$sum_dir/PLAN.md"
[ "$(item_sum 1)" = "$one" ] || fail "editing item 2 changed item 1's checksum"
[ "$(item_sum 2)" != "$two" ] || fail "editing item 2 did not change its checksum"
rm -rf "$sum_dir"

# ─── pre-flight runs beside item research, not ahead of it ───────────────────
# The measured run spent 4m18s in pre-flight and its merge before any item
# could start. Pre-flight now goes out once the authorship answer is in, before
# the to-do-location question; an invocation that enumerates its items sends
# the item wave with it. It keeps a per-dispatch record like an item, and one
# still running at the checkpoint answer is the interview's to merge.
for host_out in "$real_c" "$real_x"; do
  outline_file="$host_out/phases/pln/outline.md"
  interview_file="$host_out/phases/pln/interview.md"
  has "$outline_file" 'Dispatch mandatory pre-flight research as soon as nothing forbids reading' \
    "$outline_file still holds pre-flight until after the setup questions"
  pf_line="$(grep -nF 'Dispatch mandatory pre-flight research as soon as' "$outline_file" | cut -d: -f1)"
  todo_line="$(grep -nF 'Settle where the project to-do list lives' "$outline_file" | cut -d: -f1)"
  [ "$pf_line" -lt "$todo_line" ] || fail "$outline_file dispatches pre-flight after the to-do-location question"
  has "$outline_file" 'Preflight is judgment work' "$outline_file moved pre-flight off judgment"
  has "$outline_file" '`--scope preflight`, `--status dispatched`' "$outline_file does not record a pre-flight dispatch"
  has "$outline_file" '`results/preflight.<seq>.txt`' "$outline_file lets two pre-flight dispatches share a results path"
  has "$outline_file" 'When the invocation itself enumerates the items, the item wave goes out with pre-flight' \
    "$outline_file does not overlap an enumerated item wave with pre-flight"
  has "$outline_file" 'That wave is the checkpoint wave' "$outline_file lets the early wave and the checkpoint dispatch one item twice"
  has "$outline_file" 'waits for pre-flight before the skeleton is written' \
    "$outline_file lets pre-flight reshape an outline the user already confirmed"
  has "$outline_file" 'The merge amends only those worker-derived fields' "$outline_file lets the merge rewrite the request line"
  has "$outline_file" "- Request: <the invocation's own words, verbatim" "$outline_file skeleton carries no request line"
  has "$outline_file" 'is merged by the interview, not here' "$outline_file leaves a late pre-flight with no owner"
  has "$interview_file" 'A pre-flight not yet merged when the user answered the checkpoint is merged here' \
    "$interview_file does not merge a late pre-flight"
  has "$interview_file" '`Phase: review-approval` is never set over an unmerged pre-flight' \
    "$interview_file can leave the interview with pre-flight unmerged"
  has "$interview_file" 'dispatches a follow-up worker for that item alone' \
    "$interview_file has no follow-up for a mandate pre-flight found late"
  has "$interview_file" 'asked once after the last item and before `Phase: review-approval`' \
    "$interview_file asks a late verification question mid-walk"
done
for f in "$real_x/phases/pln/outline.md" "$real_x/phases/pln/interview.md"; do
  has "$f" 'A pre-flight worker still running holds one of those slots' "$f does not count pre-flight against Codex's slots"
done
for f in "$real_c/phases/pln/outline.md" "$real_c/phases/pln/interview.md"; do
  has "$f" 'A pre-flight Agent still running counts against the width' "$f does not count pre-flight against the wave"
done
for host_out in "$real_c" "$real_x"; do
  has "$host_out/phases/pln-simplify/map-synthesize.md" "The outline's early item wave never applies here" \
    "pln-simplify could send an item wave before its synthesis"
done

# The coordinator's pre-flight step may read the root instruction file that
# governs its own conduct. Forbidding that outright produced a rule the model
# correctly broke, in any repository whose AGENTS.md says to read CLAUDE.md.
for f in "$real_c/phases/pln/outline.md" "$real_x/phases/pln/outline.md"; do
  has "$f" 'The exception is the root instruction file that governs the coordinator' \
    "$f forbids the coordinator the instruction file that binds it"
  has "$f" 'reading *further* on the strength of what it found there' \
    "$f does not draw the line at exploring beyond the root instruction file"
done

# ─── how each host is told to invoke pln ──────────────────────────────────────
# Claude Code invokes a skill as a slash command; Codex has none, and invokes a
# skill by name with a `$` prefix, so `/pln` is an error there. A build that
# tells its own host the wrong token is wrong in the way that costs most: the
# Step 8 hand-off names the command the user is supposed to type next, and an
# explicit invocation the skill cannot recognize gets re-derived as an inferred
# one. So the four command names travel as `{{PLN_*_CMD}}` vars, and neither
# host's build may carry the other's spelling of any of them.
for f in "$real_c/SKILL.md" "$real_c/pln-pr/SKILL.md" "$real_c/pln-simplify/SKILL.md" \
         "$real_c/phases/pln/finish-ship.md" "$real_c/phases/pln-pr/ship-watch.md"; do
  has "$f" '`/pln' "$f does not carry Claude Code's slash-command spelling"
  hasnt "$f" '`$pln' "the claude build carries Codex's \$-prefixed spelling: $f"
done
for f in "$real_x/SKILL.md" "$real_x/pln-pr/SKILL.md" "$real_x/pln-simplify/SKILL.md" \
         "$real_x/phases/pln/finish-ship.md" "$real_x/phases/pln-pr/ship-watch.md"; do
  has "$f" '`$pln' "$f does not carry Codex's \$-prefixed spelling"
  hasnt "$f" '`/pln`' "the codex build tells Codex to type \`/pln\`, which errors there: $f"
  hasnt "$f" '`/pln-pr`' "the codex build tells Codex to type \`/pln-pr\`: $f"
  hasnt "$f" '`/pln-simplify`' "the codex build tells Codex to type \`/pln-simplify\`: $f"
  hasnt "$f" '`/pln <task>`' "the codex build tells Codex to type \`/pln <task>\`: $f"
done
# The router's own description is what a host reads when deciding to load the
# skill at all, so the trigger sentence carries the host's token too.
has "$real_c/SKILL.md" 'Trigger explicitly via `/pln <task>`' \
  "the claude router description does not name its own explicit invocation"
has "$real_x/SKILL.md" 'Trigger explicitly via `$pln <task>`' \
  "the codex router description does not name its own explicit invocation"

# ─── one-by-one ───────────────────────────────────────────────────────────────
# one-by-one ships beside pln and is built per host like the routers, so the
# host-seam properties above hold for it too. The leak lists above are pln's;
# these add the tools one-by-one itself names.
obo_c="$real_c/one-by-one/SKILL.md"
obo_x="$real_x/one-by-one/SKILL.md"

# It starts only when the user types it. On Claude Code the description says so:
# the disable-model-invocation flag would also hide the skill from the model, so
# naming it mid-sentence ("give them to me /one-by-one") would not load it. Codex
# enforces it with agents/openai.yaml, a tracked static file beside the build.
for f in "$obo_c" "$obo_x" "$REPO_DIR/one-by-one/SKILL.md"; do
  fm_of "$f" | grep -q '^disable-model-invocation:' \
    && fail "$f sets disable-model-invocation, so naming one-by-one mid-sentence would not load it"
done
for f in "$obo_c" "$obo_x"; do
  fm_of "$f" | grep -qF 'Engage ONLY when the user explicitly types' \
    || fail "$f's description does not limit one-by-one to a user who types it"
  fm_of "$f" | grep -qF 'including mid-sentence' \
    || fail "$f's description does not say one-by-one can be named mid-sentence"
done
obo_yaml="$REPO_DIR/one-by-one/agents/openai.yaml"
git -C "$REPO_DIR" ls-files --error-unmatch -- one-by-one/agents/openai.yaml >/dev/null 2>&1 \
  || fail "one-by-one/agents/openai.yaml is not tracked; Codex would invoke one-by-one implicitly"
awk '/^policy:/ { p = 1; next } /^[^[:space:]#]/ { p = 0 }
     p && /^[[:space:]]+allow_implicit_invocation:[[:space:]]*false[[:space:]]*$/ { ok = 1 }
     END { exit !ok }' "$obo_yaml" \
  || fail "$obo_yaml does not set policy.allow_implicit_invocation: false"

# Each build names its own host's dispatch and question tools and none of the
# other's. Claude's `Agent` is matched in backticks: "agent" is ordinary prose.
for term in '`Agent`' SendMessage TaskStop AskUserQuestion 'Claude in Chrome' 'Claude Code'; do
  hasnt "$obo_x" "$term" "'$term' leaked into the codex one-by-one build"
done
for term in spawn_agent wait_agent request_user_input Codex; do
  hasnt "$obo_c" "$term" "'$term' leaked into the claude one-by-one build"
done
has "$obo_c" '`Agent`' "the claude one-by-one build does not say how to start a background agent"
has "$obo_c" 'SendMessage' "the claude one-by-one build does not say how to steer or resume an agent"
has "$obo_c" 'Never use the `AskUserQuestion` tool' "the claude one-by-one build lost its question-tool ban"
has "$obo_x" 'spawn_agent' "the codex one-by-one build does not say how to start a child"
has "$obo_x" 'Free a finished child' "the codex one-by-one build does not say how to free a finished child's slot"
has "$obo_x" 'Never use the `request_user_input`' "the codex one-by-one build lost its question-tool ban"

# Each build invokes itself, and pln, with its own host's spelling.
has "$obo_c" '`/one-by-one off`' "the claude one-by-one build does not use Claude Code's slash spelling"
has "$obo_x" '`$one-by-one off`' "the codex one-by-one build does not use Codex's \$ spelling"
for term in '`$one-by-one' '`$pln'; do
  hasnt "$obo_c" "$term" "the claude one-by-one build carries Codex's spelling $term"
done
for term in '`/one-by-one' '`/pln'; do
  hasnt "$obo_x" "$term" "the codex one-by-one build carries Claude Code's spelling $term"
done

# pln's closing list of the user's own steps offers one-by-one, in the command
# the user's host accepts.
for f in "$real_c/phases/pln/finish-ship.md" "$real_c/phases/pln-pr/ship-watch.md"; do
  has "$f" 'To take these one at a time, type `/one-by-one`.' "$f does not offer /one-by-one under the user's steps"
done
for f in "$real_x/phases/pln/finish-ship.md" "$real_x/phases/pln-pr/ship-watch.md"; do
  has "$f" 'To take these one at a time, type `$one-by-one`.' "$f does not offer \$one-by-one under the user's steps"
done

# An item still waiting on the user is sent again whole, last in the turn. The
# rule was once "Don't redeliver the item", and a run answered each background
# result with "Step 5 is still waiting on you" about a step not on screen.
for f in "$obo_c" "$obo_x"; do
  has "$f" 'with no tool call after it' "$f does not keep the item last in the turn"
  has "$f" "get each one's result, then send the item" "$f sends the item before its edits have come back"
  has "$f" 'the whole item again, from step marker to closing line' "$f does not send a waiting item again whole"
  hasnt "$f" "Don't redeliver the item" "$f forbids sending a waiting item again"
done

# Lists live under pln's state dir, never the maintainer's old ~/.one-by-one.
for f in "$obo_c" "$obo_x"; do
  hasnt "$f" '.one-by-one/' "$f still names a ~/.one-by-one list path"
  has "$f" '${PLN_STATE_DIR:-$HOME/.pln}/one-by-one/' "$f does not keep its lists under pln's state dir"
done

# Size. Claude Code re-injects an invoked skill after a compaction truncated to
# its first 5,000 tokens (see the compaction section above). one-by-one carries
# no recovery line and no `## End of router` marker — it took its own question
# rules instead of pln's Style include partly to stay short enough not to need
# them — so the whole file must fit, or a long session loses its tail, which is
# "Turning it off". 22500 bytes is that window at this corpus's measured ~4.5
# bytes per token, with no margin: the claude build is ~22,400 bytes. 4.5 is the
# corpus average, not this file's measured ratio, so treat a build near the
# ceiling as at risk and trim it rather than move the number.
#
# The window is Claude Code's. No per-skill re-injection cap is documented for
# Codex, and this repository records none, so the codex build — longer by its
# slot and commit rules, and ~23,400 bytes, past the Claude figure — is held to
# a discipline ceiling of 24000 bytes instead: growth there costs an argument.
# If Codex is ever found to truncate a skill after compacting, its ceiling
# becomes 22500 too.
for obo in "claude:$obo_c:22500" "codex:$obo_x:24000"; do
  host="${obo%%:*}"; rest="${obo#*:}"
  f="${rest%:*}"; ceiling="${rest##*:}"
  bytes="$(LC_ALL=C wc -c < "$f")"
  bytes="${bytes//[[:space:]]/}"
  [ "$bytes" -le "$ceiling" ] \
    || fail "the $host one-by-one build is $bytes bytes; its ceiling is $ceiling (about $(( ceiling * 2 / 9 )) tokens at ~4.5 bytes per token)"
  echo "one-by-one size: $host $bytes bytes (ceiling $ceiling, about $(( ceiling * 2 / 9 )) tokens)"
done

# ─── auto-pln ─────────────────────────────────────────────────────────────────
# auto-pln is /pln's delegated mode from the first message. It owns the rules
# for a run nobody is there to answer, and the phase documents point at it from
# each place they would otherwise stop, because a phase is re-read after a
# compaction and the skill body may not be. What is pinned here is that seam.
for host_build in "claude:$real_c" "codex:$real_x"; do
  host="${host_build%%:*}"
  out="$(cd "${host_build#*:}" && pwd -P)"
  auto="$out/auto-pln/SKILL.md"
  # A run started by a model's own judgment would adopt a plan nobody asked for.
  has "$auto" "Run this only when the user's own message names it" "the $host auto-pln build lost its first rule"
  spec_description_of "$auto" | grep -qF 'ONLY when the user names' \
    || fail "the $host auto-pln description does not limit it to a user who names it"
  has "$auto" '| Pull request | draft |' "the $host auto-pln build lost the draft default"
  has "$auto" '| Review of the branch | full |' "the $host auto-pln build lost the full-review default"
  has "$auto" 'What this does not authorize' "the $host auto-pln build lost its authority limits"
  has "$auto" "- Mode: auto-pln — draft PR, review full — rules in $auto" \
    "the $host auto-pln build does not write the durable mode line, or names the wrong file in it"
  # Every phase that would stop for the user names the file that says what to do.
  has "$auto" 'The plan review always runs, "no review" included' \
    "the $host auto-pln build lets the branch's review depth skip the plan review"
  for phase in pln/outline pln/interview pln/blocker pln/finish-ship \
               pln-pr/scope-baseline pln-pr/blocker pln-pr/ship-watch; do
    has "$out/phases/$phase.md" "$auto" "the $host $phase phase stops an auto-pln run: it never names its rules"
  done
  has "$out/phases/pln/finish-ship.md" 'also hands off `mode=auto-pln`' "the $host hand-off drops the mode"
  has "$out/phases/pln-pr/scope-baseline.md" '**`mode=auto-pln`.**' "the $host /pln-pr does not take the mode"
  # Delegated mode without the skill keeps the draft and depth the user named.
  has "$out/phases/pln/interview.md" "when the user's words asked for a draft" \
    "the $host delegated mode records a ready PR whatever was asked"
  # It carries no recovery line, so it has to fit the post-compaction window
  # whole, with room: it shares that budget with the router loaded beside it.
  bytes="$(LC_ALL=C wc -c < "$auto")"
  bytes=$(( ${bytes//[[:space:]]/} - $(grep -o -F -- "$out" "$auto" | wc -l) * ${#out} ))
  [ "$bytes" -le 9000 ] || fail "the $host auto-pln build is $bytes bytes; its ceiling is 9000 (about 2000 tokens)"
  echo "auto-pln size: $host $bytes bytes (ceiling 9000, about 2000 tokens)"
done
# A run too big for one pull request splits into batches, each its own auto-pln
# run under a coordinator. Its rules load only then, from their own file, so the
# skill body stays inside its ceiling. Pinned: the way in, the marker that stops
# a batch from splitting again, the coordinator's durable mode line, the meaning
# of "ready", and the rule that nobody hands back with anything left running —
# observed: finished nested agents and background shells left listed after a
# split run ended.
for host_build in "claude:$real_c" "codex:$real_x"; do
  host="${host_build%%:*}"
  out="$(cd "${host_build#*:}" && pwd -P)"
  auto="$out/auto-pln/SKILL.md"
  split="$out/auto-pln/split.md"
  has "$auto" "read \`$split\` and follow it" "the $host auto-pln build never sends a big run to its split rules"
  has "$auto" 'A task that begins `auto-pln batch` is one batch, and is never split.' \
    "the $host auto-pln build lets a batch split again"
  has "$auto" 'Send it only once nothing you started is still running' \
    "the $host auto-pln build ends its run with work of its own still running"
  has "$split" 'Its first line, verbatim: `auto-pln batch <batch> of <path to BATCHES.md>: do not split.`' \
    "the $host split build does not mark a batch's brief, so the batch could split again"
  has "$split" "Mode: auto-pln coordinator — rules in $split" \
    "the $host split build writes no durable coordinator line, or names the wrong file in it"
  has "$split" 'never load pln yourself' "the $host split build lets the coordinator become a pln run"
  has "$split" 'This section goes into every brief, word for word.' "the $host split build does not carry the batch rules into each brief"
  has "$split" 'Before you hand back or end your turn, leave nothing running.' \
    "the $host split build lets a batch hand back with work still running"
  has "$split" 'Copy this rule into every brief you write.' "the $host split build stops the cleanup rule one level down"
  has "$split" '**Leave nothing running.**' "the $host split build finishes with work still running"
  has "$split" 'A fresh reviewer that did not build it reads the final diff' \
    "the $host split build lets a pull request reach the user unreviewed by anyone but its builder"
  has "$split" '**Ready means all four:**' "the $host split build lost its definition of ready"
  bytes="$(LC_ALL=C wc -c < "$split")"
  bytes=$(( ${bytes//[[:space:]]/} - $(grep -o -F -- "$out" "$split" | wc -l) * ${#out} ))
  [ "$bytes" -le 8000 ] || fail "the $host split build is $bytes bytes; its ceiling is 8000"
  echo "auto-pln split size: $host $bytes bytes (ceiling 8000)"
done
split_c="$real_c/auto-pln/split.md"
split_x="$real_x/auto-pln/split.md"
for term in TaskStop ListAgents '`Skill` tool'; do
  has "$split_c" "$term" "the claude split build lost '$term'"
done
has "$split_x" 'spawn_agent' "the codex split build does not launch batches natively"
has "$split_x" 'Build one batch at a time' "the codex split build runs unverified parallel batches"
for term in spawn_agent close_agent '`$auto-pln' Codex; do
  hasnt "$split_c" "$term" "'$term' leaked into the claude split build"
done
for term in TaskStop ListAgents '`Agent`' '`Skill` tool' 'Claude Code' '`/auto-pln'; do
  hasnt "$split_x" "$term" "'$term' leaked into the codex split build"
done
git -C "$REPO_DIR" ls-files --error-unmatch -- auto-pln/split.md >/dev/null 2>&1 \
  || fail "auto-pln/split.md has no tracked placeholder"

auto_c="$real_c/auto-pln/SKILL.md"
auto_x="$real_x/auto-pln/SKILL.md"
has "$auto_c" 'Invoke `pln` with the `Skill` tool' "the claude auto-pln build does not load pln with the Skill tool, so its compaction hook never registers"
has "$auto_x" '/SKILL.md` in full and follow it' "the codex auto-pln build does not say to read the pln router"
for term in '`$auto-pln' '`$pln' get_goal Codex; do
  hasnt "$auto_c" "$term" "'$term' leaked into the claude auto-pln build"
done
for term in '`/auto-pln' '`/pln' '`Skill` tool' 'Claude Code'; do
  hasnt "$auto_x" "$term" "'$term' leaked into the codex auto-pln build"
done
# On Claude Code the flag hides the skill from the model, which then mostly does
# not recognize it when it is named in the middle of a sentence. That is how half
# the observed requests were typed: with the flag, 1 of 5 such prompts loaded it
# without first searching the disk for it; without, 2 of 2 (2.1.340).
fm_of "$auto_c" | grep -q '^disable-model-invocation:' \
  && fail "the claude auto-pln build is hidden from the model, so naming it mid-sentence mostly fails"
auto_yaml="$REPO_DIR/auto-pln/agents/openai.yaml"
git -C "$REPO_DIR" ls-files --error-unmatch -- auto-pln/agents/openai.yaml >/dev/null 2>&1 \
  || fail "auto-pln/agents/openai.yaml is not tracked; Codex would invoke auto-pln implicitly"
awk '/^policy:/ { p = 1; next } /^[^[:space:]#]/ { p = 0 }
     p && /^[[:space:]]+allow_implicit_invocation:[[:space:]]*false[[:space:]]*$/ { ok = 1 }
     END { exit !ok }' "$auto_yaml" \
  || fail "$auto_yaml does not set policy.allow_implicit_invocation: false"

# ─── the project to-do list, and where its format is allowed to land ──────────
# One shared fragment, and its reach is a decision rather than an accident. The
# three cores that render or explain the list carry the whole format; every
# other core a door can fire in carries one sentence naming the helper, which
# fits where the fragment would not; and no router carries either, because the
# routers are always resident and the ceiling above is what pays for that.
#
# Anchored on the section heading and a whole sentence, never on `## Everything
# else` — the list's ungrouped catch-all heading is also ordinary prose in
# ship-watch, so that phrase alone proves nothing about which file it came from.
todo_marker='## The project to-do list'
todo_sentence='Work that is found and not done now reaches the to-do list'
door_pointer='is filed in the turn it is named'
# The remainder test rides in the same fragment as the door sentence, so every
# phase a door fires in runs it before filing, and the two closes that sweep
# carry it too. It is stated once there and never in a router, which has no
# bytes to spare for it.
remainder_anchor="A remainder of this run's own work is not a follow-up, and it is never filed"
# Beside it, the routing rule: what a live item already covers is a sub-item
# there, and `add`'s NEAR refusal names the two ways forward.
subitem_anchor='goes onto it as a sub-item, never beside it as a new item'
# 1.136.0: the follow-up bar runs wherever a candidate is filed, not only at the
# closing sweep, and a failing test that is not the run's names its file so a
# repeat sighting meets the first item as a NEAR line instead of a new item.
bar_anchor='Filing also takes the follow-up bar, at every door'
flake_anchor='is filed with `--touches` naming its file'
# 1.151.0: the bar drops by default — a candidate is filed only for a named
# reason, a severe consequence among them — and a choice is decided or asked,
# never filed as a "decide whether" item.
drop_anchor='and the bar drops by default'
severe_anchor='**Its consequence is severe**'
choice_anchor='**A choice is never filed.**'
for host_out in "$real_c" "$real_x"; do
  host_out="$(cd "$host_out" && pwd -P)"
  for rel in phases/pln/outline.md phases/pln/finish-ship.md phases/pln-pr/ship-watch.md; do
    has "$host_out/$rel" "$todo_marker" "$host_out/$rel lost the to-do-list format"
    has "$host_out/$rel" "$todo_sentence" "$host_out/$rel lost the list's standing invariant"
    # The whole precedence chain, stated in the one place that defines it. An
    # earlier wording named only date/undated/id, which skips the group level
    # `pln-todo` actually sorts on and reads as a contradiction of it — the
    # kind of drift only an assertion catches, since prose fails silently.
    has "$host_out/$rel" \
      'the flag, then the group, then date opened, then the items carrying no `opened` date, then `id`' \
      "$host_out/$rel does not state the index's full sort precedence"
  done
  # Every remaining core a door can fire in: the sentence, and not the format.
  for rel in phases/pln/interview.md phases/pln/implementation.md phases/pln/blocker.md \
    phases/pln/review-approval.md phases/pln-pr/scope-baseline.md phases/pln-pr/review.md \
    phases/pln-pr/fix.md phases/pln-pr/blocker.md phases/pln-simplify/map-synthesize.md; do
    has "$host_out/$rel" "$door_pointer" \
      "$host_out/$rel cannot file a follow-up named in the turn it is named"
    has "$host_out/$rel" "$remainder_anchor" \
      "$host_out/$rel can file a remainder of its own run's work as a follow-up"
    has "$host_out/$rel" "$subitem_anchor" \
      "$host_out/$rel files what a live item already covers as a sibling item"
    has "$host_out/$rel" "$bar_anchor" "$host_out/$rel files a candidate without the follow-up bar"
    has "$host_out/$rel" "$drop_anchor" "$host_out/$rel files a candidate no filing reason covers"
    has "$host_out/$rel" "$severe_anchor" "$host_out/$rel lost the severe-consequence filing reason"
    has "$host_out/$rel" "$choice_anchor" "$host_out/$rel can file a decision as a to-do item"
    has "$host_out/$rel" "$flake_anchor" \
      "$host_out/$rel files a failing test without its file, so repeat sightings become new items"
    has "$host_out/$rel" 'bin/pln-todo add' "$host_out/$rel names no helper call to file with"
    has "$host_out/$rel" 'add` with `--do` and `--done-when`' \
      "$host_out/$rel files without the task packet add requires"
    hasnt "$host_out/$rel" "$todo_marker" "$host_out/$rel duplicated the whole to-do-list format"
  done
  for rel in phases/pln/finish-ship.md phases/pln-pr/ship-watch.md; do
    has "$host_out/$rel" "$remainder_anchor" \
      "$host_out/$rel sweeps a remainder of its own run's work into the to-do list"
    has "$host_out/$rel" "$subitem_anchor" \
      "$host_out/$rel sweeps what a live item already covers in as a sibling item"
    has "$host_out/$rel" "$bar_anchor" "$host_out/$rel sweeps a candidate in without the follow-up bar"
    has "$host_out/$rel" "$drop_anchor" "$host_out/$rel sweeps in a candidate no filing reason covers"
    has "$host_out/$rel" "$choice_anchor" "$host_out/$rel sweeps a decision into the to-do list"
    has "$host_out/$rel" 'each first takes the remainder test above' \
      "$host_out/$rel lets the outstanding sweep skip the remainder test"
    has "$host_out/$rel" '`--do`/`--done-when`' "$host_out/$rel sweeps items in without a task packet"
  done
  # Picking up an item shows what it is tied to: at the outline when the request
  # names ids, and before the approval message for an id first found later. A
  # delegated run takes only requested work or an evidenced prerequisite.
  for rel in phases/pln/outline.md phases/pln/review-approval.md; do
    has "$host_out/$rel" "$host_out/bin/pln-todo related --id" \
      "$host_out/$rel does not show the items related to a to-do item the run takes"
    has "$host_out/$rel" 'Related, not taken:' "$host_out/$rel lost the related-items dashboard line"
  done
  has "$host_out/phases/pln/review-approval.md" 'filing again with `--distinct-from` naming every `NEAR` id' \
    "$host_out/phases/pln/review-approval.md leaves the run's own tracker item refused as a near-duplicate"
  has "$host_out/phases/pln/outline.md" 'A shared name or dependency link does not add work' \
    "$host_out/phases/pln/outline.md lets related metadata expand adopted scope"
  has "$host_out/phases/pln/implementation.md" 'every id but those on its `Related, not taken:` line' \
    "$host_out/phases/pln/implementation.md claims the related items the run did not take"
  has "$host_out/phases/pln/implementation.md" '`--touches-from-diff <the source HEAD recorded in step 1>`' \
    "$host_out/phases/pln/implementation.md leaves a claim's forecast standing after its work has landed"
  has "$host_out/phases/pln/implementation.md" 'An `OVERLAP` line is not a refusal.' \
    "$host_out/phases/pln/implementation.md lets a run drop an item another run only works beside"
  hasnt "$host_out/phases/pln-simplify/verify-record.md" "$todo_marker" \
    "the to-do-list format reached a phase no door fires in"
  # Not in any router, on any host. The 60000-byte ceiling above is the reason
  # this is a rule and not a preference.
  for router in SKILL.md pln-pr/SKILL.md pln-simplify/SKILL.md; do
    hasnt "$host_out/$router" "$todo_marker" "$host_out/$router carries the to-do-list format"
    hasnt "$host_out/$router" "$todo_sentence" "$host_out/$router carries the list's intake rules"
    hasnt "$host_out/$router" "$remainder_anchor" "$host_out/$router carries the remainder test"
    hasnt "$host_out/$router" "$subitem_anchor" "$host_out/$router carries the sub-item routing rule"
    hasnt "$host_out/$router" "$bar_anchor" "$host_out/$router carries the filing bar"
    hasnt "$host_out/$router" 'pln-todo related' "$host_out/$router carries the related-items rule"
  done
  # The helper is named through the absolute output root baked in at generation
  # time, never through {{SKILL_DIR}}: on Codex that substitutes to $_PLN_DIR, a
  # shell variable /pln-simplify's router never sets — so a bare SKILL_DIR would
  # break door 4 in the very skill this fragment brings into scope.
  todo_callers=0
  while IFS= read -r f; do
    has "$f" "$host_out/bin/pln-todo" \
      "$f names the to-do-list helper by an unresolved or relative path"
    hasnt "$f" '_PLN_DIR/bin/pln-todo' "$f reaches the to-do-list helper through a Codex shell variable"
    hasnt "$f" 'CLAUDE_SKILL_DIR}/bin/pln-todo' "$f reaches the to-do-list helper through a Claude variable"
    todo_callers=$((todo_callers + 1))
  done < <(grep -rlF 'bin/pln-todo' "$host_out")
  # 12: the two routers left at 1.157.0, when the deployment-step question
  # moved from the readiness sweep to a new plan's pre-flight.
  [ "$todo_callers" = "12" ] \
    || fail "$host_out names the to-do-list helper in $todo_callers files, expected 12"
  # The implementation phase's pre-message readiness check has the same hazard
  # and the same answer: the absolute output root, never {{SKILL_DIR}}, since
  # /pln-simplify routes into this phase document and never sets $_PLN_DIR.
  # Scoped to the `ready` invocation, because the snapshot/build/finish-check
  # calls in this file are deliberately SKILL_DIR-relative.
  has "$host_out/phases/pln/implementation.md" "$host_out/bin/pln-scheduler ready" \
    "$host_out/phases/pln/implementation.md names the readiness check by an unresolved or relative path"
  hasnt "$host_out/phases/pln/implementation.md" '_PLN_DIR/bin/pln-scheduler ready' \
    "$host_out/phases/pln/implementation.md reaches the readiness check through a Codex shell variable"
  hasnt "$host_out/phases/pln/implementation.md" 'CLAUDE_SKILL_DIR}/bin/pln-scheduler ready' \
    "$host_out/phases/pln/implementation.md reaches the readiness check through a Claude variable"
done

# The peer ladder is one shared source both skills read, and the property that
# matters is that neither carries probe logic of its own: every build of both
# targets reaches the peer through the same helper, behind the same one-time
# consent key.
for f in "$real_c/phases/pln/review-approval.md" "$real_x/phases/pln/review-approval.md" "$real_c/phases/pln-pr/review.md" "$real_x/phases/pln-pr/review.md"; do
  has "$f" '## Consulting a peer model' "$f carries no peer section"
  has "$f" 'pln-peer' "$f does not reach the peer through the picker"
  has "$f" 'peer_consent' "$f names no consent key in front of the peer"
done
for f in "$real_c/SKILL.md" "$real_x/SKILL.md" "$real_c/pln-pr/SKILL.md" "$real_x/pln-pr/SKILL.md"; do
  has "$f" '## Model and effort routing' "$f lost semantic model routing"
  has "$f" '`inherit`' "$f lost the ordinary inherited profile"
  has "$f" '`judgment`' "$f lost the judgment profile"
  has "$f" '`evidence`' "$f lost the bounded evidence profile"
  has "$f" 'actual profile, model, and effort' "$f does not require actual routing attribution"
  has "$f" 'always inherits the hosting model' "$f does not make judgment inheritance unconditional"
  hasnt "$f" 'at least `high` effort' "$f still raises judgment workers above the session's effort"
  has "$f" 'is passed no effort' "$f lets a peer be handed an effort instead of its CLI default"
  hasnt "$f" 'ask whether to inherit for this run' "$f retains the late model-inheritance gate"
  hasnt "$f" 'frontier-capability floor' "$f still claims model names are a capability test"
  has "$f" 'Start-of-invocation readiness sweep' "$f lost the early configuration sweep"
  has "$f" 'pln-update-check" --start' "$f does not mint a fresh update receipt before recovery"
  has "$f" 'pln-update-check" --consume' "$f does not mechanically consume the update receipt"
  has "$f" 'HELPER_ABSENT' "$f has no explicit helper-absent degraded outcome"
  appears_before "$f" 'pln-update-check" --start' 'On invocation or after compaction' \
    "$f can recover durable phase state before invoking the update checker"
  appears_before "$f" 'pln-update-check" --consume' 'On invocation or after compaction' \
    "$f can recover durable phase state before consuming the update receipt"
  has "$f" 'before any repository research, phase action, or long-running dispatch' \
    "$f can defer predictable configuration until work is underway"
  has "$f" 'Never raise either configuration question later in the run' \
    "$f can still block an unattended run on late peer configuration"
  has "$f" 'Before every turn that waits for user input' \
    "$f does not notify before every user-input wait"
done
# Each host forbids its own structured-question tool: a question queued there
# can be one the user never sees, and a Codex build naming only Claude's tool
# forbids nothing.
for f in "$real_c/SKILL.md" "$real_c/pln-pr/SKILL.md"; do
  has "$f" 'the `AskUserQuestion` tool' "$f does not forbid AskUserQuestion"
  hasnt "$f" 'request_user_input' "$f names Codex's question tool"
done
for f in "$real_x/SKILL.md" "$real_x/pln-pr/SKILL.md"; do
  has "$f" 'the `request_user_input` or `request_user_input_async` tool' \
    "$f does not forbid Codex's question tools"
done
for f in "$real_c/SKILL.md" "$real_x/SKILL.md"; do
  has "$f" 'Write out in full anything they must approve; never point to it.' \
    "$f lets an approval ask point at text the user cannot see"
done
for f in "$real_c/pln-pr/SKILL.md" "$real_x/pln-pr/SKILL.md"; do
  has "$f" 'never pointing to it somewhere else' \
    "$f lets an approval ask point at text the user cannot see"
done
for f in "$real_x/SKILL.md" "$real_x/pln-pr/SKILL.md"; do
  has "$f" 'omit `model` and `reasoning_effort` when `MODEL_ARGUMENT=inherit`' \
    "$f raises an inherited Codex worker's effort above the session's"
done
has "$real_c/SKILL.md" '`sonnet`' "the Claude build lost its economy alias"
hasnt "$real_c/SKILL.md" 'gpt-5.6-sol' "the Claude build contains Codex model mechanics"
has "$real_x/SKILL.md" '`gpt-5.6-luna`' "the Codex build lost its economy model"
hasnt "$real_x/SKILL.md" '`fable`' "the Codex build contains Claude model mechanics"
hasnt "$REPO_DIR/src/SKILL.core.md" 'gpt-5.6-sol' "the shared /pln core hardcodes an aging Codex model"
hasnt "$REPO_DIR/src/pln-pr/SKILL.core.md" 'gpt-5.6-sol' "the shared /pln-pr core hardcodes an aging Codex model"
# The line 1.15.0 shipped on the Codex side — that there is no second model to
# consult from here — was replaced, not kept: rung 2 reaches for `claude` from
# Codex exactly as it reaches for `codex` from Claude.
hasnt "$real_x/pln-pr/SKILL.md" 'no second one to consult' \
  "the codex build still says a peer cannot be consulted from this host"
for f in "$real_c/pln-pr/SKILL.md" "$real_x/pln-pr/SKILL.md"; do
  has "$f" 'Start-of-invocation readiness sweep' "$f lost the early PR configuration sweep"
  has "$f" 'Before every turn that waits for user input' "$f does not notify before every PR input wait"
done

# ─── the dashboard skeleton ───────────────────────────────────────────────────
# The skeleton in Step 2 is the shape every later step addresses items by: the
# number is the list's own marker so a client can reference it, and the status
# trails. Nothing else in either build pins it, so a row that drifts back to a
# checkbox — where the number is text nested inside a bullet, and some renderers
# relabel it a) b) c) — would ship silently. The sections are asserted here for
# the same reason: each is written by one step and read by another.
has "$real_c/phases/pln/outline.md" '1. <one-line summary> — ⬜ pending' \
  "the claude build's dashboard row is not number-first with a trailing status"
has "$real_x/phases/pln/outline.md" '1. <one-line summary> — ⬜ pending' \
  "the codex build's dashboard row is not number-first with a trailing status"
for f in "$real_c/phases/pln/outline.md" "$real_x/phases/pln/outline.md"; do
  hasnt "$f" '- [ ] 1.' "$f still writes the dashboard as checkbox bullets"
  has "$f" '5. <one-line summary> — 🚫 dropped' "$f lost a dashboard state from the skeleton"
  has "$f" 'Status legend: ⬜ pending · 🟦 in progress · ✅ done · ⏸ deferred · 🚫 dropped' \
    "$f lost the status legend, or its icons no longer match the rows"
  has "$f" 'Rows are never removed and numbers are never reused' \
    "$f does not say item numbers are permanent"
  for section in '## Status' '## Pre-flight findings' '## Open questions' '## Plan review' \
    '## To-do items' '## Ship' '## Reversals' '## Verification' '## Spinoffs' \
    '## Cross-item notes'; do
    has "$f" "$section" "$f lost '$section' from the dashboard skeleton"
  done

  # The outline is a turn boundary, not only a file shape. It gives the user a
  # cheap scope-editing pass before any item-level question or implementation,
  # and edits loop through the displayed dashboard until the current outline is
  # accepted. Delegated mode keeps the display but uses its advance adoption;
  # auto mode has no effect on this checkpoint.
  has "$f" "This checkpoint is the user's scope-editing surface" \
    "$f does not explain the initial outline checkpoint's purpose"
  has "$f" 'ask no item-level interview question in that turn, and perform no implementation' \
    "$f does not preserve the post-skeleton turn boundary"
  has "$f" 'update the skeleton before the interview starts, re-show the complete dashboard, and ask again' \
    "$f does not apply checkpoint edits before the interview"
  has "$f" 'In delegated mode there is nothing to ask: show the dashboard and go straight into Step 3' \
    "$f lost the delegated-mode outline display and advance adoption"
  has "$f" 'Auto mode is not advance authorization' \
    "$f lets auto mode bypass the initial outline checkpoint"
  has "$f" 'missing confirmation leaves `Phase: outline`' \
    "$f does not keep auto/normal runs durably in outline without confirmation"
  has "$f" 'do not infer confirmation from auto mode or start the interview, review, scheduling, or implementation' \
    "$f does not enumerate the forbidden pre-confirmation transitions"
done

# ─── the plan review, as skill text ───────────────────────────────────────────
# Step 3.5 keeps coordinator policy in the generated skill while the detailed
# reviewer and merge rubrics remain in installed worker contracts.
for f in "$real_c/phases/pln/review-approval.md" "$real_x/phases/pln/review-approval.md"; do
  has "$f" '### Step 3.5. Plan review' "$f lost the plan review step"
  has "$f" '## The plan review switch' "$f lost the plan review switch"
  has "$f" 'plan_review' "$f names no config key for the switch"
  has "$f" 'The size of the plan never does' "$f lost the rule that plan size changes nothing"
  has "$f" '## Plan review ownership' "$f lost review ownership policy"
  has "$f" 'src/workers/plan-review.md' "$f lost the reviewer contract pointer"
  has "$f" 'src/workers/plan-review-merge.md' "$f lost the merge contract pointer"
  has "$f" 'pln-build-review-brief' "$f no longer assembles one on-disk brief"
  has "$f" 'Never open raw findings in this context' "$f may read raw findings inline"
  has "$f" 'A finding on a user-made decision is protected from repair' \
    "$f lost coordinator-facing user-decision protection"
  hasnt "$f" 'pln-assurance classify' "$f still classifies risk"
  has "$f" 'Nothing rates a change' "$f lost the rule that lowering review is the person's call"
  has "$f" 'at most four pre-fix readers' "$f lost the PR reader cap"
  has "$f" 'peer_egress' "$f lost the separate peer-egress policy"
  has "$f" 'without asking again' "$f does not explain that consent is a standing policy"
  hasnt "$f" '### Rejected' "$f embeds worker-only rejection detail"
  hasnt "$f" 'Judge by substance, never by phrasing' "$f embeds worker-only merge detail"
done

# Assurance is phase-local and risk-calibrated. Tiny critical diffs never take
# a shortcut, reviewers provide evidence state rather than self-scored
# confidence, and every reusable gauntlet is tied to an exact candidate.
for root in "$real_c" "$real_x"; do
  review="$root/phases/pln-pr/review.md"
  scope="$root/phases/pln-pr/scope-baseline.md"
  fix="$root/phases/pln-pr/fix.md"
  blocker="$root/phases/pln-pr/blocker.md"
  ship="$root/phases/pln-pr/ship-watch.md"
  finish="$root/phases/pln/finish-ship.md"
  has "$root/pln-pr/SKILL.md" 'Every canonical ledger mutation uses' \
    "$root /pln-pr router lost the single REVIEW.md publication boundary"
  has "$root/pln-pr/SKILL.md" 'process-visible old-or-new replacement, not power-loss durability' \
    "$root /pln-pr router overstates REVIEW.md durability"
  has "$root/pln-pr/SKILL.md" 'existing pre-publisher ledger' \
    "$root /pln-pr router cannot resume a ledger without a generation"
  for phase_file in "$scope" "$review" "$fix" "$blocker" "$ship"; do
    has "$phase_file" 'pln-publish-review' \
      "$phase_file can publish canonical REVIEW.md outside the helper"
  done
  has "$scope" '--expected-digest absent --expected-generation 0' \
    "$scope lost guarded REVIEW.md creation"
  has "$review" 'never writes canonical `REVIEW.md`' \
    "$review lets merge workers write canonical REVIEW.md"
  has "$fix" 'stale publication means reread and reconcile' \
    "$fix may overwrite a newer fix checkpoint"
  has "$ship" 'before the next external action' \
    "$ship may repeat a PR/CI action before its identity is published"
  hasnt "$review" '**Write `REVIEW.md`**' \
    "$review still directs the merge worker to publish canonical REVIEW.md"
  hasnt "$fix" 'which updates `REVIEW.md`' \
    "$fix still directs post-fix merge to publish canonical REVIEW.md"
  hasnt "$fix" 'update `REVIEW.md` alone' \
    "$fix host mechanics still publish checkpoints directly"
  hasnt "$ship" 'write it into `REVIEW.md`' \
    "$ship host mechanics still publish CI findings directly"
  has "$review" '### Step 3. Review roster' "$review lost the review roster step"
  has "$review" 'at most four pre-fix readers' "$review lost the pre-fix cap"
  has "$review" '"verified"|"unverified"' "$review lost evidence-state findings"
  has "$review" 'structural_evidence?' "$review lost backward-compatible structural evidence"
  has "$review" 'direct callers or consumers' "$review lost changed-responsibility consumer traversal"
  has "$review" 'pln-build-review-brief --mode pr-merge' \
    "$review no longer dispatches PR merge through the prepared-context owner"
  has "$review" 'contract first' "$review lost contract-first prepared context"
  has "$review" 'hex-encodes branch-controlled strings' \
    "$review no longer keeps branch-controlled metadata in the typed schema"
  has "$review" 'regardless of Git ignore state while excluding `.git`' \
    "$review lets Git ignore rules omit instructions or repository internals enter the manifest"
  has "$review" 'refuses a brief over 65536 bytes' "$review lost the prepared-context byte cap"
  has "$review" 'pln-build-review-brief --verify-pr-merge' \
    "$review no longer verifies candidate, manifests, and artifacts"
  has "$review" 'reopens cited source, reruns reproductions, traces production reachability' \
    "$review lets prepared metadata replace independent semantic checks"
  has "$scope" 'evidence/review.commands' "$scope lost the review command-fingerprint input"
  has "$scope" 'evidence/review.environment' "$scope lost the review environment-fingerprint input"
  has "$scope" 'instruction manifest, skill manifest, or review artifact' \
    "$scope no longer invalidates prepared context when a manifest or artifact changes"
  hasnt "$review" 'DIFF_LINES < 30' "$review retained the line-count shortcut"
  hasnt "$review" 'confidence: 1-10' "$review retained reviewer self-scoring"
  has "$review" 'routes nothing' "$review still lets a reader's own severity authorize work"
  has "$review" 'Answer it before you write `fix`' "$review lost the ordering that stops a fix inventing its consequence"
  # 1.131.0: the review runs once. The post-fix pass checks each fix against
  # its finding; no red team follows the fixes.
  has "$fix" 'the second pass checks the fixes and looks for nothing new' "$fix lets the post-fix pass hunt for new work"
  has "$fix" 'no red-team pass follows the fixes' "$fix still runs a post-fix red team"
  hasnt "$fix" 'full fresh red-team pass' "$fix still runs a post-fix red team"
  hasnt "$fix" 'hunt for missed cross-cutting failures' "$fix still briefs the post-fix reader to hunt for new work"
  has "$fix" 'already-authorized repair work' "$fix asks permission for another repair round"
  has "$fix" 'bin/pln-assurance repair-action' "$fix does not use the deterministic repair decision"
  has "$fix" 'three consecutive failed repair attempts' "$fix has no per-defect stuck threshold"
  has "$fix" 'A different verified reproduction a later round notices is not a new finding to repair' "$fix lets a later round admit new repair work"
  has "$fix" 'Reject a candidate that carries a repair key the ledger it was dispatched on does not' \
    "$fix publishes a post-fix candidate that admitted a new repair key"
  has "$fix" 'repository-native discovery' "$fix lost private-removal discovery proof"
  has "$fix" 'rerun the structural reference check and consumer map' "$fix lost post-fix structural assurance"
  hasnt "$fix" 'second blocking round means stop' "$fix retains the global repair-round cap"
  has "$ship" '`infrastructure`, `flaky`, `permission`, or `code`' "$ship edits before classifying CI failure"
  has "$ship" 'not exactly subsumed by the required CI checks' "$ship lost local gauntlet complement coverage"
  has "$ship" 'tree/command/environment/candidate hashes' "$ship lost exact-final-candidate evidence"
  has "$finish" 'bin/pln-assurance fingerprint' "$finish lost exact pln verification identity"
  case "$root" in *real-codex*) prcmd='$pln-pr' ;; *) prcmd='/pln-pr' ;; esac
  has "$finish" "self-hosts \`$prcmd\`" "$finish lost the narrow self-hosting exception for pln-pr"
done

for f in "$real_c/SKILL.md" "$real_x/SKILL.md"; do
  has "$f" '### The fork test — what spends the user'"'"'s attention' "$f lost the fork test"
  has "$f" 'you can name two answers you would honestly implement' "$f lost the fork half of the fork test"
  has "$f" 'The consequence is theirs, and material' "$f lost the consequence half of the fork test"
  has "$f" 'anything landing on a decision the user made' "$f lost protected decision handling"
  has "$f" 'a channel to the user' "$f lost the rule that the plan record is not how the user is told"
done
for f in "$real_c/phases/pln/interview.md" "$real_x/phases/pln/interview.md"; do
  has "$f" 'How a decision is recorded' "$f lost the rule that makes the plan readable alone"
done

# The same-model reviewer is spawned on this host, so that block — and only that
# block — differs between the builds. Each must carry its own spawn, point at the
# same brief file the peer would have been handed, and say how to run it
# alongside the peer rather than after it.
spawn_of() { # spawn_of <file>
  awk '/^\*\*Spawning same-model reviewers/,/^The review runs once/' "$1"
}
spawn_c="$(spawn_of "$real_c/phases/pln/review-approval.md")"
spawn_x="$(spawn_of "$real_x/phases/pln/review-approval.md")"
[ -n "$spawn_c" ] || fail "the claude build has no same-model spawn block"
[ -n "$spawn_x" ] || fail "the codex build has no same-model spawn block"
grep -qF 'general-purpose` `Agent' <<<"$spawn_c" \
  || fail "the claude build's reviewer is not a current harness Agent"
grep -qF 'pln-codex-agent' <<<"$spawn_x" || fail "the codex build's reviewer is not a codex spawn"
grep -qF 'read-only' <<<"$spawn_x" || fail "the codex build's reviewer is not read-only"
grep -qF "points at that role's brief" <<<"$spawn_c" \
  || fail "the claude build's reviewer is not pointed at its roster brief"
grep -qF "points at that role's brief" <<<"$spawn_x" \
  || fail "the codex build's reviewer is not handed its roster brief"
grep -qF 'start its shell call in the background' <<<"$spawn_c" \
  || fail "the claude build does not say how to run the reviewer alongside the peer"
grep -qF 'Alongside the peer' <<<"$spawn_x" \
  || fail "the codex build does not say how to run the reviewer alongside the peer"
grep -qF 'wait_agent' <<<"$spawn_x" \
  || fail "the codex build's concurrency seam is not the native wait loop"

# ─── a worker killed by an API error is resumed before it is replaced ─────────
# Its transcript survives the error, so a fresh worker throws away everything it
# had read, run and concluded. Verified on Claude Code 2.1.334 and Codex 0.172.0
# (v1 and v2 tool sets) against mock model servers: a usage-limit death, then a
# continuation that still held the task, the earlier tool result and the
# follow-up. On Claude the resume runs on the launch model, which is why a
# resume that fails again is what releases the fresh worker. The rule lives in
# the two phases that dispatch single named workers and in no router, which has
# no bytes for it.
resume_anchor_c='A worker that ended on an API error is resumed once before it is replaced'
resume_anchor_x='A worker that ended on an API error is continued once before it is replaced'
for rel in phases/pln/implementation.md phases/pln-pr/fix.md; do
  has "$real_c/$rel" "$resume_anchor_c" "$real_c/$rel replaces a worker an API error stopped without resuming it"
  has "$real_c/$rel" 'runs on the model it was launched with' \
    "$real_c/$rel does not say a resumed worker keeps its launch model"
  has "$real_x/$rel" "$resume_anchor_x" "$real_x/$rel replaces a worker an API error stopped without continuing it"
  has "$real_x/$rel" "Spawning's table" "$real_x/$rel does not name which continue tool to use"
  has "$real_c/$rel" 'tell the user how long the lost worker had run' \
    "$real_c/$rel restarts a worker without saying what the restart redoes"
  has "$real_x/$rel" 'tell the user how long the lost worker had run' \
    "$real_x/$rel restarts a worker without saying what the restart redoes"
  hasnt "$real_c/$rel" "$resume_anchor_x" "$real_c/$rel carries the codex continuation rule"
  hasnt "$real_x/$rel" "$resume_anchor_c" "$real_x/$rel carries the claude resume rule"
done
for router in SKILL.md pln-pr/SKILL.md; do
  hasnt "$real_c/$router" "$resume_anchor_c" "$real_c/$router carries the API-error resume rule"
  hasnt "$real_x/$router" "$resume_anchor_x" "$real_x/$router carries the API-error continuation rule"
done

# ─── and nothing above touched the working tree ───────────────────────────────
if [ -d "$REPO_DIR/.git" ]; then
  tracked_targets="$(git -C "$REPO_DIR" ls-files -- $targets)"
  dirty="" fingerprint=""
  if [ -n "$tracked_targets" ]; then
    dirty="$(git -C "$REPO_DIR" status --porcelain -- $tracked_targets)"
    while IFS= read -r target; do
      fingerprint="$fingerprint$target $(git -C "$REPO_DIR" hash-object "$target")
"
    done <<< "$tracked_targets"
  fi
  [ "$dirty" = "$tracked_target_status_before" ] \
    || fail "the test changed tracked skill-file status: before=[$tracked_target_status_before] after=[$dirty]"
  [ "$fingerprint" = "$tracked_target_fingerprint_before" ] \
    || fail "the test changed tracked skill-file bytes"
fi

echo "OK"
