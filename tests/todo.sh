#!/usr/bin/env bash
# tests/todo.sh — bin/pln-todo, the helper that owns the project to-do list.
#
# The helper exists because prose gets skipped: a run has to call it, and the
# closing message renders what it printed back. So the properties under test are
# the ones a close depends on and cannot check for itself — that `add` returns
# the exact line it wrote, that `list` fails loudly rather than rendering an
# empty follow-up list, that nothing destroys a record, and that the list is
# found again on the next run wherever the user put it.
#
# Everything runs against a scratch tree: bash and git only, no network, no
# agent CLI, no credentials. HOME is redirected into the scratch directory, so
# nothing reads the developer's own state and a `~/`-relative to-do-list root lands
# in the sandbox. Dates come from PLN_TODO_DATE, so a month boundary or a
# staleness cutoff cannot make this script's result depend on the day it runs.
#
# Run:  bash tests/todo.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TODO="$REPO_DIR/bin/pln-todo"

# Resolved with `pwd -P`: the helper reports absolute physical paths, and on
# macOS the default TMPDIR is itself a symlink, so an unresolved scratch root
# would make every path comparison below fail for the wrong reason.
WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/pln-todo-test.XXXXXX")" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT

export HOME="$WORK/home"
mkdir -p "$HOME"
export PLN_TODO_DATE=2026-08-27

fail() { echo "FAIL: $*" >&2; exit 1; }
has() { grep -qF -- "$2" "$1" || fail "$3"; }
hasnt() { grep -qF -- "$2" "$1" && fail "$3"; return 0; }
line_is() { grep -qxF -- "$2" "$1" || fail "$3"; }
said() { case "$Q_OUT$Q_ERR" in *"$1"*) ;; *) fail "$2" ;; esac; }
didnt_say() { case "$Q_OUT$Q_ERR" in *"$1"*) fail "$2" ;; esac; return 0; }

[ -x "$TODO" ] || fail "missing executable to-do-list helper: $TODO"

# Every call keeps its streams on disk, so a byte comparison is possible and a
# non-zero exit is a fact under test rather than an abort.
Q_OUT=''; Q_ERR=''; Q_RC=0
q() {
  set +e
  "$TODO" "$@" >"$WORK/out" 2>"$WORK/err"
  Q_RC=$?
  set -e
  Q_OUT="$(cat "$WORK/out")"
  Q_ERR="$(cat "$WORK/err")"
}
ok() { # ok <description> <args...>
  local what="$1"; shift
  q "$@"
  [ "$Q_RC" = 0 ] || fail "$what exited $Q_RC: $Q_ERR"
}
refused() { # refused <description> <args...>
  local what="$1"; shift
  q "$@"
  [ "$Q_RC" != 0 ] || fail "$what exited 0 (expected a refusal)"
}
field() { sed -n "s/^$1=//p" "$WORK/out" | head -1; }
is() { # is <field> <expected> <description>
  local got; got="$(field "$1")"
  [ "$got" = "$2" ] || fail "$3 ($1 was '$got', expected '$2')"
}
# The task packet `add` requires of every item. Words no test id matches, so
# the packet itself never makes one item near another.
PK=(--do 'do the work' --done-when 'the check passes')
# section_text <file> <heading>: the non-blank lines under one `## ` heading.
section_text() {
  awk -v h="$2" '$0 == h { f = 1; next } /^## / { f = 0 } f && $0 !~ /^[ \t]*$/' "$1"
}
PLACEHOLDER='_Not recorded when this item was filed._'

new_repo() { # new_repo <dir>
  local d="$1"
  mkdir -p "$d"
  git -C "$d" init -q
  git -C "$d" config user.email test@example.com
  git -C "$d" config user.name Test
  printf 'base\n' > "$d/base.txt"
  git -C "$d" add base.txt
  git -C "$d" commit -qm base
}

index_payload() { # index_payload <list-stdout-file> <dest>
  awk '/^INDEX_BEGIN$/ { f = 1; next } /^INDEX_END$/ { f = 0 } f' "$1" > "$2"
}

# appears_before <file> <first> <second> <description>
appears_before() {
  local f="$1" first="$2" second="$3" what="$4" a b
  a="$(awk -v n="$first" 'index($0, n) { print NR; exit }' "$f")"
  b="$(awk -v n="$second" 'index($0, n) { print NR; exit }' "$f")"
  [ -n "$a" ] || fail "$what (never found: $first)"
  [ -n "$b" ] || fail "$what (never found: $second)"
  [ "$a" -lt "$b" ] || fail "$what"
}

# ─── resolution, leg 4: create and ask ────────────────────────────────────────
# Nothing to find, so the helper creates the default root and reports the
# location question as still owed — the only state that records an answer lives
# in the list's own header, so a run that never asks leaves it saying so.
R="$WORK/created"
new_repo "$R"
ok "init in a project with no to-do list" init --project "$R"
is TODO_ROOT "$R/pln" "init did not create the default to-do-list root"
is RESOLVED_BY created "init did not report that it created the to-do list"
is CREATED 1 "init did not report the creation"
is LOCATION_QUESTION owed "a created to-do list did not report the location question as owed"
is MIGRATION_OFFERED none "a fresh to-do list reported a migration offer"
[ -d "$R/pln/items" ] || fail "init created no live-item directory"

# The header sentinel is the first line, exactly, and it is what every other
# reader keys on — pln-scheduler and pln-simplify identify a to-do-list root by
# it. It and the `queue-root:` header key keep their older spelling on purpose:
# they are a format version and a machine-read field, never printed to anyone,
# and renaming either would strand both guards and root resolution against every
# list already on disk.
[ "$(sed -n 1p "$R/pln/TO-DO.md")" = '<!-- pln-queue v1' ] \
  || fail "the index does not open with the '<!-- pln-queue v1' sentinel"
has "$R/pln/TO-DO.md" "queue-root: $R/pln" "the index header does not record the resolved root"
has "$R/pln/TO-DO.md" '_No open items._' "an empty index does not say it is empty"

# ─── resolution, leg 1: an existing to-do list is found again ─────────────────
ok "a second init in the same project" init --project "$R"
is TODO_ROOT "$R/pln" "the second run resolved a different root"
is RESOLVED_BY project-root "the second run did not find the existing to-do list"
is CREATED 0 "the second run created a to-do list over one that already existed"
# Found again but still empty: a run that created it and was stopped before
# asking leaves nothing that chose this location, so the question stays owed.
is LOCATION_QUESTION owed "an existing empty to-do list reported its location as settled"

# The answered question and the migration offer are recorded in that header and
# nowhere else, so no state exists outside the to-do list.
ok "recording the answered location question" init --project "$R" --answered --migration-offered
is LOCATION_QUESTION answered "the answered location question was not recorded"
is MIGRATION_OFFERED 2026-08-27 "the migration offer was not dated"
ok "a later run" init --project "$R"
is LOCATION_QUESTION answered "the answered location question did not survive a later run"
is MIGRATION_OFFERED 2026-08-27 "the recorded migration offer did not survive a later run"

# ─── resolution, leg 2: the shared git directory ──────────────────────────────
# Answer (b). The common dir is not a working-tree path, so it survives every
# worktree — and it must resolve to the same root from anywhere inside the tree.
R="$WORK/commondir"
new_repo "$R"
mkdir -p "$R/.git/pln"
printf 'pln-todo: %s\n' "$WORK/declared-loser" > "$R/CLAUDE.md"
ok "init with a to-do list in the common dir" init --project "$R"
is RESOLVED_BY common-dir "the common-dir leg did not resolve the to-do list"
is TODO_ROOT "$R/.git/pln" "the common-dir leg resolved the wrong root"
[ ! -e "$WORK/declared-loser" ] || fail "the instruction-file leg ran ahead of the common dir"
mkdir -p "$R/deep/sub"
ok "init from a subdirectory" init --project "$R/deep/sub"
is TODO_ROOT "$R/.git/pln" "the common-dir root differs when resolved from a subdirectory"

# Leg 1 sits above leg 2: a to-do list at the project root wins even when the common
# dir holds one too, which is why an applied answer has to move what it left.
mkdir -p "$R/pln"
ok "init with to-do lists in both places" init --project "$R"
is RESOLVED_BY project-root "the common dir shadowed a to-do list at the project root"

# ─── resolution, leg 3: the project's own instruction files ───────────────────
# A named directory becomes the root.
R="$WORK/named-dir"
new_repo "$R"
printf '# Project\n\n- `pln-todo:` `docs/todo`\n' > "$R/CLAUDE.md"
ok "init with a declared directory" init --project "$R"
is RESOLVED_BY instructions "the declared directory did not resolve the to-do list"
is TODO_ROOT "$R/docs/todo" "the declared directory produced the wrong root"

# A named *file* makes its containing directory the root, and the file itself is
# never touched — it is what item 13's migration offer reads.
R="$WORK/named-file"
new_repo "$R"
mkdir -p "$R/notes"
printf 'an existing unstructured to-do file\n' > "$R/notes/TODO.md"
before="$(cat "$R/notes/TODO.md")"
printf 'pln-todo: notes/TODO.md\n' > "$R/AGENTS.md"
ok "init with a declared file" init --project "$R"
is RESOLVED_BY instructions "the declared file did not resolve the to-do list"
is TODO_ROOT "$R/notes" "the declared file did not make its directory the root"
said 'derived the root from the named file TODO.md' \
  "init did not report which named file the root came from"
[ "$(cat "$R/notes/TODO.md")" = "$before" ] || fail "the named to-do file was written to"

# `~/` in a declaration resolves against HOME, which this script owns.
R="$WORK/named-home"
new_repo "$R"
printf 'pln-todo: ~/followups\n' > "$R/CLAUDE.md"
ok "init with a home-relative declaration" init --project "$R"
is TODO_ROOT "$HOME/followups" "a ~/-relative declaration did not resolve against HOME"

# Only the declaration form counts. Prose that merely mentions the helper is not
# a location, or leg 3 would turn every passing reference into a to-do-list root.
R="$WORK/prose"
new_repo "$R"
printf 'Follow-ups are filed with pln-todo, somewhere under docs.\n' > "$R/CLAUDE.md"
ok "init with prose that names no path" init --project "$R"
is RESOLVED_BY created "prose mentioning the helper was read as a declaration"

# ─── resolution: what is never adopted ────────────────────────────────────────
# A `pln` that is something else is passed over *and* refused as a creation
# target: writing into it would put the to-do list somewhere nobody chose.
for kind in symlink other-content gitlink; do
  R="$WORK/refuse-$kind"
  new_repo "$R"
  case "$kind" in
    symlink)
      mkdir -p "$WORK/refuse-$kind-target"
      ln -s "$WORK/refuse-$kind-target" "$R/pln"
      needle='is a symlink, not adopted'
      ;;
    other-content)
      mkdir -p "$R/pln"
      printf 'someone else lives here\n' > "$R/pln/README.md"
      needle='holds something other than a to-do list, not adopted'
      ;;
    gitlink)
      mkdir -p "$R/pln"
      printf 'submodule content\n' > "$R/pln/inner.txt"
      git -C "$R" update-index --add \
        --cacheinfo 160000,0000000000000000000000000000000000000001,pln
      needle='is a git submodule mountpoint, not adopted'
      ;;
  esac
  refused "init against a $kind at pln/" init --project "$R"
  said "$needle" "init did not say why the $kind at pln/ was passed over"
  said 'nothing was written' "init did not say that nothing was written for the $kind case"
  [ ! -e "$R/pln/TO-DO.md" ] || fail "init wrote an index into the $kind at pln/"
done

# The repository top level is refused as a to-do-list root under either shape it can
# arrive in. Adopting it would scatter TO-DO.md, items/ and archive/ across the top
# level and put pln's own dirt exclusion in front of every user-owned change.
R="$WORK/top-level-file"
new_repo "$R"
printf 'old todos\n' > "$R/TODO.md"
printf 'pln-todo: TODO.md\n' > "$R/CLAUDE.md"
ok "init with a declared file at the repository top level" init --project "$R"
said 'is the repository top level, not adopted' \
  "a top-level declared file was adopted as the to-do-list root"
is TODO_ROOT "$R/pln" "a refused top-level root did not fall through to the default"

R="$WORK/top-level-dir"
new_repo "$R"
printf '<!-- pln-queue v1\n-->\n' > "$R/TO-DO.md"
printf 'pln-todo: .\n' > "$R/CLAUDE.md"
ok "init with the repository top level declared" init --project "$R"
said 'is the repository top level, not adopted' \
  "the declared repository top level was adopted as the to-do-list root"
is TODO_ROOT "$R/pln" "a refused top-level root did not fall through to the default"

# A bare repository has a common dir and no work tree, so there is nowhere for a
# to-do list to live: it must fall through rather than write inside the git dir.
git init -q --bare "$WORK/bare.git"
refused "init in a bare repository" init --project "$WORK/bare.git"
said 'bare repository' "init in a bare repository did not say why it refused"

# --no-create is the read-only form: it resolves or refuses, and never writes.
R="$WORK/nocreate"
new_repo "$R"
refused "init --no-create with nothing to find" init --project "$R" --no-create
[ ! -e "$R/pln" ] || fail "init --no-create created a to-do list"

# ─── the one-time migration off the older file names ──────────────────────────
# 1.59.0 renamed the index, the live directory and the archive. A list written
# before it is renamed in place on first touch — every leg, ahead of any
# creation — and after that only the new names exist. The old names survive in
# the recognition probe alone, which is what lets the migration fire at all.
legacy_store() { # legacy_store <root> [with-archive]
  local root="$1"
  mkdir -p "$root/q"
  cat > "$root/QUEUE.md" <<'EOF'
<!-- pln-queue v1
queue-root: written-by-an-older-pln
-->

## Everything else

- [ ] ready · an item filed before the rename → `q/legacy-item.md`
EOF
  cat > "$root/q/legacy-item.md" <<'EOF'
---
id: legacy-item
state: "[ ]"
urgent: false
status: ready
opened: 2026-07-01
source: a run that predates the rename
group:
depends_on: []
touches: [app/legacy.rb]
holds: []
---

# an item filed before the rename

## Sub-items
EOF
  [ "${2:-}" = 'with-archive' ] || return 0
  mkdir -p "$root/done/2026-07"
  printf '## 2026-07\n\n- [x] completed · older work → `earlier.md` — commit 0000000\n' \
    > "$root/done/2026-07/index.md"
  printf -- '---\nid: earlier\nstate: "[x]"\nstatus: ready\n---\n\n# older work\n' \
    > "$root/done/2026-07/earlier.md"
}

R="$WORK/migrate"
new_repo "$R"
legacy_store "$R/pln" with-archive
ok "the first touch of a list written under the older names" init --project "$R"
is TODO_ROOT "$R/pln" "the migration did not resolve the list it migrated"
is RESOLVED_BY project-root "an older list was not adopted at the project-root leg"
is CREATED 0 "the migration reported creating a list rather than renaming one"
said 'renamed once' "the migration was not reported back"
# A list from before the header recorded an answer holds items and no answer.
# Its location was chosen by use, so it is not re-asked as though no list exists:
# every answer but the current one would move it.
is LOCATION_QUESTION in-use "a list already holding items reported the location question as owed"
for old in QUEUE.md q done; do
  [ ! -e "$R/pln/$old" ] || fail "the migration left $old behind"
done
[ -f "$R/pln/items/legacy-item.md" ] || fail "the migration lost the live record"
[ -f "$R/pln/archive/2026-07/earlier.md" ] || fail "the migration lost the archived record"
[ -f "$R/pln/archive/2026-07/index.md" ] || fail "the migration lost the month index"

# The raw index body, before any `list` runs: `list` rebuilds the index, so a
# renamed-but-unrebuilt body would be repaired before a later assertion could
# see it — and until it is rebuilt every locator in it names a directory that no
# longer exists.
has "$R/pln/TO-DO.md" 'items/legacy-item.md' \
  "the migration renamed the files without rebuilding the index body"
hasnt "$R/pln/TO-DO.md" 'q/legacy-item.md' "the index body still names the old live directory"

ok "listing a migrated list" list --project "$R"
is ITEM_COUNT 1 "the migrated item is not in the listing"
ok "marking a migrated item done" mark --project "$R" --id legacy-item --state '[x]'
ok "archiving a migrated item" archive --project "$R" --id legacy-item \
  --disposition completed --evidence 'commit abc1234'
[ -f "$R/pln/archive/2026-08/legacy-item.md" ] \
  || fail "an item that came through the migration did not archive under the new name"

# A second run has nothing left to do, and says nothing about a rename.
ok "a later run over a migrated list" init --project "$R"
didnt_say 'renamed once' "the migration ran a second time"
# Its only live item is archived now; an archived record is use just the same.
is LOCATION_QUESTION in-use "a list holding only archived records reported the location question as owed"
ok "recording the in-use location" init --project "$R" --answered
is LOCATION_QUESTION answered "recording an in-use location did not record it as answered"

# The explicit leg never calls the adoption probe, so a migration hooked into
# adoption alone would miss `init --root` — the command a user runs to point pln
# at a list that already exists — and would manufacture the both-present state
# itself. A store that has never archived is a valid input: two entries move,
# not three.
mkdir -p "$WORK/legacy-explicit"
legacy_store "$WORK/legacy-explicit"
E="$WORK/explicit"
new_repo "$E"
ok "adopting an older list with init --root" init --project "$E" --root "$WORK/legacy-explicit"
is TODO_ROOT "$WORK/legacy-explicit" "init --root resolved somewhere else"
is CREATED 0 "init --root created a list over one that already existed"
[ -f "$WORK/legacy-explicit/TO-DO.md" ] || fail "init --root did not migrate the index"
[ -d "$WORK/legacy-explicit/items" ] || fail "init --root did not migrate the live directory"
[ ! -e "$WORK/legacy-explicit/QUEUE.md" ] || fail "init --root left the old index behind"
[ ! -e "$WORK/legacy-explicit/q" ] || fail "init --root left the old live directory behind"
[ ! -e "$WORK/legacy-explicit/archive" ] \
  || fail "a list that had never archived gained an archive directory"

# Two complete lists under one root are never merged and never guessed at.
T="$WORK/two-lists"
new_repo "$T"
legacy_store "$T/pln"
mkdir -p "$T/pln/items"
printf '<!-- pln-queue v1\n-->\n\n_No open items._\n' > "$T/pln/TO-DO.md"
refused "resolving a root that holds both an older and a newer list" init --project "$T"
said 'holds two to-do lists' "the refusal did not say what it found"
said 'QUEUE.md' "the refusal did not name the older list"
said 'TO-DO.md' "the refusal did not name the newer list"
[ -f "$T/pln/QUEUE.md" ] || fail "a refused root lost its older index"
[ -f "$T/pln/q/legacy-item.md" ] || fail "a refused root lost an older record"

# ─── the declaration key: the old one still works, and a disagreement stops ───
# `pln-queue: <path>` is a line users wrote into their own instruction files, so
# renaming the key may not invalidate it. Two keys naming two different places
# fail closed rather than letting whichever file is scanned first win quietly.
R="$WORK/old-declaration"
new_repo "$R"
printf 'pln-queue: docs/declared-long-ago\n' > "$R/CLAUDE.md"
ok "init with the older declaration key" init --project "$R"
is TODO_ROOT "$R/docs/declared-long-ago" "the older declaration key stopped resolving"

R="$WORK/agreeing-declarations"
new_repo "$R"
printf 'pln-todo: docs/agreed\n' > "$R/CLAUDE.md"
printf 'pln-queue: docs/agreed\n' > "$R/AGENTS.md"
ok "init with both keys naming one place" init --project "$R"
is TODO_ROOT "$R/docs/agreed" "two declarations naming one place did not resolve to it"

R="$WORK/disagreeing-declarations"
new_repo "$R"
printf 'pln-todo: docs/the-new-one\n' > "$R/CLAUDE.md"
printf 'pln-queue: docs/the-old-one\n' > "$R/AGENTS.md"
refused "init with two declarations that disagree" init --project "$R"
said 'they disagree' "the refusal did not say the declarations disagree"
said 'CLAUDE.md' "the refusal did not name the file holding the newer key"
said 'AGENTS.md' "the refusal did not name the file holding the older key"
said 'docs/the-new-one' "the refusal did not name the newer declaration's path"
said 'docs/the-old-one' "the refusal did not name the older declaration's path"
[ ! -e "$R/docs" ] || fail "a refused disagreement still wrote a to-do list"

# ─── a list that cannot be written is still read ──────────────────────────────
# A read of the to-do list never fails, and the migration is a write. On a root
# that cannot be written the older names are read in place and said out loud;
# only the subcommands that write refuse. Skipped for root, which `-w` never
# refuses.
if [ "$(id -u)" != "0" ]; then
  R="$WORK/unwritable"
  new_repo "$R"
  legacy_store "$R/pln"
  chmod a-w "$R/pln"
  ok "listing a list that cannot be migrated" list --project "$R"
  said 'cannot be written' "a read of an unmigratable list did not say why nothing moved"
  is ITEM_COUNT 1 "a read of an unmigratable list did not find its item"
  said 'an item filed before the rename' "a read of an unmigratable list rendered nothing"
  ok "reporting staleness over a list that cannot be migrated" stale --project "$R"
  refused "filing into a list that cannot be migrated" add --project "$R" "${PK[@]}" \
    --id blocked-by-permissions --claim 'cannot be filed' --source s
  said 'cannot be written' "a refused write did not say the list could not be migrated"
  [ -f "$R/pln/QUEUE.md" ] || fail "an unwritable list was migrated anyway"
  chmod u+w "$R/pln"
fi

# ─── add: the detail file is canonical, and it lands first ────────────────────
R="$WORK/filing"
new_repo "$R"
ok "filing the first item" add --project "$R" \
  --do 'free the held dates when a booking is cancelled' \
  --done-when 'a cancelled booking shows its dates as open in the calendar' \
  --id cancel-releases-held-dates \
  --claim 'a cancelled booking never releases its held dates' \
  --source 'the cancellation change, PR review' \
  --group refunds --touches 'app/bookings/,app/calendar/availability.rb' \
  --holds staging-deploy
detail="$(field DETAIL_FILE)"
[ "$detail" = "$R/pln/items/cancel-releases-held-dates.md" ] \
  || fail "the detail file's path is not derived from the item's id: $detail"

# The read-back rule is a render of this line, so it has to be the line that is
# in the file — not a reconstruction of it.
add_line="$(field INDEX_LINE)"
[ -n "$add_line" ] || fail "add printed no INDEX_LINE"
line_is "$R/pln/TO-DO.md" "$add_line" "add's INDEX_LINE is not verbatim in the index"
case "$add_line" in
  '- [ ] ready · a cancelled booking never releases its held dates → `items/cancel-releases-held-dates.md`') ;;
  *) fail "add composed an unexpected index line: $add_line" ;;
esac

# A conforming detail file: the frontmatter fields the format defines, and a
# leading `# <claim>` H1 that is what every reader takes the claim from.
[ "$(sed -n 1p "$detail")" = '---' ] || fail "the detail file has no frontmatter"
for f in 'id: cancel-releases-held-dates' 'state: "[ ]"' 'urgent: false' 'status: ready' \
  'opened: 2026-08-27' 'source: the cancellation change, PR review' 'group: refunds' \
  'depends_on: []' 'touches: [app/bookings/, app/calendar/availability.rb]' \
  'holds: [staging-deploy]'; do
  line_is "$detail" "$f" "the detail file is missing '$f'"
done
line_is "$detail" '# a cancelled booking never releases its held dates' \
  "the detail file carries no leading '# <claim>' H1"
for section in '## What exists and where' '## What to do' '## What has to be true first' \
  '## How to tell it worked' '## Related' '## Sub-items'; do
  has "$detail" "$section" "the detail file's packet is missing '$section'"
done
# The two required sections carry what the filer passed; the placeholder is
# left only in the two the filer may not know yet.
[ "$(section_text "$detail" '## What to do')" = 'free the held dates when a booking is cancelled' ] \
  || fail "--do did not land under '## What to do'"
[ "$(section_text "$detail" '## How to tell it worked')" = 'a cancelled booking shows its dates as open in the calendar' ] \
  || fail "--done-when did not land under '## How to tell it worked'"
for section in '## What exists and where' '## What has to be true first'; do
  [ "$(section_text "$detail" "$section")" = "$PLACEHOLDER" ] \
    || fail "the optional section '$section' lost its placeholder"
done
[ "$(grep -cxF -- "$PLACEHOLDER" "$detail")" = 2 ] \
  || fail "the placeholder was written outside the two optional sections"
line_is "$detail" '- filed from: the cancellation change, PR review' \
  "the packet's ## Related does not say where the item was filed from"

# ─── add: no task packet, nothing filed ───────────────────────────────────────
# An item is filed so a stranger can pick it up from its file alone, so `add`
# requires what to do and how to tell it worked: `--do` and `--done-when`, or a
# `--body` whose two sections of those names hold text other than the
# placeholder. A refusal writes nothing, and the body is read and checked
# before the lock is taken.
packet_before="$(cd "$R/pln" && find . -type f | sort | xargs shasum)"
refused "filing with no task packet" add --project "$R" --id no-packet --claim 'bare' --source s
[ "$Q_RC" = 2 ] || fail "an add with no task packet exited $Q_RC, expected 2"
said '--do' "the packet refusal did not name --do"
said '--done-when' "the packet refusal did not name --done-when"
said 'nothing was written' "the packet refusal did not say the list is untouched"
didnt_say 'INDEX_LINE=' "a refused add reported an index line"
refused "filing with --do alone" add --project "$R" --id no-packet --claim 'bare' --source s \
  --do 'do the work'
said '--done-when' "a missing --done-when was not named"
didnt_say '--do TEXT' "a --do that was passed was reported as missing"
refused "filing with a blank --done-when" add --project "$R" --id no-packet --claim 'bare' --source s \
  --do 'do the work' --done-when '   '
said '--done-when' "a blank --done-when was accepted or not named"
refused "filing the placeholder as --do" add --project "$R" --id no-packet --claim 'bare' --source s \
  --do "$PLACEHOLDER" --done-when 'the check passes'
said '--do TEXT' "the placeholder passed as --do was accepted or not named"
didnt_say '--done-when TEXT' "a --done-when that was passed was reported as missing"
refused "filing a two-line --do" add --project "$R" --id no-packet --claim 'bare' --source s \
  --do $'line one\nline two' --done-when 'the check passes'
said 'single-line' "a multi-line --do was not refused as such"

printf '%s\n' '## What to do' '' 'Free the dates.' > "$WORK/half-body"
refused "a body with no How to tell it worked" add --project "$R" --id no-packet --claim 'bare' \
  --source s --body "$WORK/half-body"
[ "$Q_RC" = 2 ] || fail "an add whose body lacks a section exited $Q_RC, expected 2"
said '## How to tell it worked' "a body lacking a required section did not name it"
didnt_say '## What to do' "a body's filled section was reported as missing"
printf '%s\n' '## What to do' '' 'Free the dates.' '' '## How to tell it worked' '' "$PLACEHOLDER" \
  > "$WORK/placeholder-body"
refused "a body with the placeholder as its outcome" add --project "$R" --id no-packet --claim 'bare' \
  --source s --body "$WORK/placeholder-body"
said '## How to tell it worked' "a body's placeholder section was not named"
printf '%s\n' '## What to do' '' '## How to tell it worked' '' 'The dates show open.' > "$WORK/empty-body"
refused "a body with an empty What to do" add --project "$R" --id no-packet --claim 'bare' \
  --source s --body "$WORK/empty-body"
said '## What to do' "a body's empty section was not named"
refused "a body that is not there" add --project "$R" --id no-packet --claim 'bare' \
  --source s --body "$WORK/no-such-body"
said 'cannot read' "an unreadable --body was not explained"
printf '%s\n' '## What to do' '' 'Free the dates.' '' '## How to tell it worked' '' 'The dates show open.' \
  > "$WORK/full-body"
refused "a body together with --do" add --project "$R" --id no-packet --claim 'bare' \
  --source s --body "$WORK/full-body" "${PK[@]}"
said 'not both' "a body passed with --do was not refused as ambiguous"
[ "$packet_before" = "$(cd "$R/pln" && find . -type f | sort | xargs shasum)" ] \
  || fail "a refused add changed the to-do list"
[ ! -e "$R/pln/items/no-packet.md" ] || fail "an add with no task packet was filed"

# Checked before the lock: a list another live process holds still refuses a
# body with no packet at once, rather than waiting on the lock and then
# blaming it.
mkdir "$R/pln/.lock"
printf '%s\t%s\t%s\n' "$$" "$(hostname)" '2026-08-27T00:00:00Z' > "$R/pln/.lock/owner"
refused "a bad body while the list is locked" add --project "$R" --id no-packet --claim 'bare' \
  --source s --body - < "$WORK/half-body"
said '## How to tell it worked' "a bad body under a held lock was not refused for its packet"
didnt_say 'locked by' "a bad body waited on the lock before it was checked"
rm -rf "$R/pln/.lock"

ok "a body from stdin" add --project "$R" --id stdin-packet --claim 'from stdin' \
  --source s --body - < "$WORK/full-body"
[ "$(section_text "$R/pln/items/stdin-packet.md" '## How to tell it worked')" = 'The dates show open.' ] \
  || fail "a body read from stdin did not land as written"
ok "a body from a file" add --project "$R" --id file-packet --claim 'from a file' \
  --source s --body "$WORK/full-body"
[ "$(section_text "$R/pln/items/file-packet.md" '## What to do')" = 'Free the dates.' ] \
  || fail "a body read from a file did not land as written"

# Refusing rather than overwriting: an id is a path, and `mv` would take the
# record with it.
refused "filing a second item under an existing id" add --project "$R" "${PK[@]}" \
  --id cancel-releases-held-dates --claim 'a different claim' --source elsewhere
said 'nothing was overwritten' "a refused add did not say the record was untouched"
line_is "$detail" '# a cancelled booking never releases its held dates' \
  "a refused add rewrote the existing detail file"

# The detail file is written *before* the index line, which is what makes an
# interruption leave a recoverable orphan instead of a phantom line. Injecting a
# malformed detail file makes the index rebuild fail, so the write that did land
# before it is the one under test.
printf 'not a detail file\n' > "$R/pln/items/broken.md"
refused "an add whose index rebuild fails" add --project "$R" "${PK[@]}" \
  --id second-item --claim 'the second item' --source s
[ -f "$R/pln/items/second-item.md" ] \
  || fail "add lost the detail file when the index write failed — the index is written first"
hasnt "$R/pln/TO-DO.md" 'items/second-item.md' "a failed add left a phantom index line"
didnt_say 'INDEX_LINE=' "a failed add still reported an index line"

# `list` fails closed while the to-do list cannot be read. A close renders its
# follow-up bullets from this call, so a silent empty result would reproduce the
# exact failure the to-do list exists to fix.
refused "list over an unreadable detail file" list --project "$R"
didnt_say 'INDEX_BEGIN' "a failed list still emitted an index"

# With the malformed file gone, the orphan is adopted by the rebuild.
rm "$R/pln/items/broken.md"
ok "list after the orphan became readable" list --project "$R"
has "$WORK/out" 'items/second-item.md' "the rebuild did not adopt the orphaned detail file"

# And a line with no detail file behind it does not survive the rebuild.
printf -- '- [ ] ready · a phantom → `items/ghost.md`\n' >> "$R/pln/TO-DO.md"
ok "list after a hand-edited index" list --project "$R"
hasnt "$R/pln/TO-DO.md" 'items/ghost.md' "the rebuild kept an index line with no detail file"

# ─── list: the derived order, and the same bytes every time ───────────────────
R="$WORK/order"
new_repo "$R"
add_item() { # add_item <id> <claim> [args...]
  local id="$1" claim="$2"; shift 2
  ok "filing $id" add --project "$R" "${PK[@]}" --id "$id" --claim "$claim" --source 'this run' "$@"
}
add_item urgent-old 'urgent, opened first' --urgent --group zulu --opened 2026-01-01
add_item urgent-new 'urgent, opened later' --urgent --group alpha --opened 2026-06-06
add_item refund-early 'the earliest refund item' --group refunds --opened 2026-02-02
add_item refund-late 'the latest refund item' --group refunds --opened 2026-05-05
add_item refund-undated 'a refund item with no date' --group refunds
# Three items filed in one run, which is the case the date cannot order: they
# all carry today's. A fourth carries no `opened` at all, which item 5 allows.
add_item loose-c 'the third ungrouped item'
add_item loose-b 'the second ungrouped item'
add_item loose-a 'the first ungrouped item'
sed -i.bak 's/^opened: .*/opened:/' "$R/pln/items/refund-undated.md"
rm -f "$R/pln/q"/*.bak

ok "listing the whole to-do list" list --project "$R"
is ITEM_COUNT 8 "list miscounted the live items"
is STATUS items "list did not report that the to-do list has items"
index_payload "$WORK/out" "$WORK/payload-1"
cmp -s "$WORK/payload-1" "$R/pln/TO-DO.md" \
  || fail "list's INDEX_BEGIN/INDEX_END payload is not the index file's bytes"

idx="$R/pln/TO-DO.md"
appears_before "$idx" '## Urgent' '## refunds' "the Urgent section is not above the group headings"
appears_before "$idx" '## refunds' '## Everything else' \
  "the ungrouped catch-all is not last"
# A flagged item renders under `## Urgent` and not again beneath its group, so a
# group whose only members are flagged gets no heading at all.
hasnt "$idx" '## zulu' "a flagged item's group got a heading of its own"
hasnt "$idx" '## alpha' "a flagged item's group got a heading of its own"
for id in urgent-old urgent-new refund-early refund-late refund-undated loose-a loose-b loose-c; do
  [ "$(grep -cF "items/$id.md" "$idx")" = "1" ] \
    || fail "$id does not appear exactly once in the index"
done
has "$idx" '- [ ] ! ready · urgent, opened first → `items/urgent-old.md`' \
  "the urgency flag does not render as a single ! before the status word"

# The whole precedence chain, one assertion per level, with nothing hand-set
# anywhere in it (src/shared/todo-format.md:42): the flag, then the group, then
# date opened, then the items carrying no `opened` date, then `id`. The fixture
# above is built so that each level has to do the work — drop any one of them
# and one of these five flips.
#
# 1. The flag outranks the group. `urgent-old` is in `zulu` and `refund-early`
#    is in `refunds`, so on group alone the refund would come first.
appears_before "$idx" 'items/urgent-old.md' 'items/refund-early.md' \
  "an unflagged item sorts above a flagged one"
# 2. The group outranks the date, inside `## Urgent` as well, where it renders
#    no heading: `urgent-new` is in `alpha` and was opened five months after
#    `urgent-old` in `zulu`, and it still comes first.
appears_before "$idx" 'items/urgent-new.md' 'items/urgent-old.md' \
  "the group does not order flagged items above date opened"
# 3. The date orders within one group.
appears_before "$idx" 'items/refund-early.md' 'items/refund-late.md' \
  "a group's items are not ordered by date opened"
# 4. The undated follow the dated rather than sorting as if they were oldest.
appears_before "$idx" 'items/refund-late.md' 'items/refund-undated.md' \
  "an item with no date opened does not sort after the dated ones"
# 5. `id` is the last tiebreak, and it is what orders three items filed in one
#    run, which share one `opened` and would otherwise tie with nothing left.
appears_before "$idx" 'items/loose-a.md' 'items/loose-b.md' \
  "three items filed in one run are not ordered by id"
appears_before "$idx" 'items/loose-b.md' 'items/loose-c.md' \
  "three items filed in one run are not ordered by id"

# Two runs over an unchanged set of detail files produce the same bytes, and a
# hand-mangled index is restored to them rather than merged with.
ok "listing a second time" list --project "$R"
index_payload "$WORK/out" "$WORK/payload-2"
cmp -s "$WORK/payload-1" "$WORK/payload-2" \
  || fail "two list runs over an unchanged to-do list produced different bytes"
printf 'stray prose\n' >> "$idx"
sed -i.bak '/loose-a/d' "$idx" && rm -f "$idx.bak"
ok "listing after the index was mangled" list --project "$R"
cmp -s "$WORK/payload-1" "$idx" \
  || fail "the rebuild did not restore the index to its derived bytes"

# An empty to-do list is a real read, and says so — the output is never empty, so a
# close can tell an empty to-do list from a failed call.
R="$WORK/empty"
new_repo "$R"
ok "listing an empty to-do list" list --project "$R"
is ITEM_COUNT 0 "an empty to-do list did not report a zero item count"
is STATUS empty "an empty to-do list did not report STATUS=empty"
said 'INDEX_BEGIN' "an empty list emitted no index markers"
said '_No open items._' "an empty index does not say it is empty"

# ─── check: the refusal names what it collided with ───────────────────────────
R="$WORK/overlap"
new_repo "$R"
mk() { ok "filing $1" add --project "$R" "${PK[@]}" --id "$1" --claim "$1" --source s "${@:2}"; }
mk wide --touches 'app/bookings/'
mk narrow --touches 'app/bookings/cancellation.rb' --distinct-from wide
mk elsewhere --touches 'docs/guide.md'
mk deploy-a --touches 'app/a.rb' --holds 'staging-deploy'
mk deploy-b --touches 'app/b.rb' --holds 'staging-deploy,evals'
mk unknown-writes

ok "checking a directory claim against a file beneath it" check --project "$R" --id wide --against narrow
said 'CHECK=refused' "a prefix overlap was not refused (directory declared first)"
said $'COLLISION\tnarrow\tpath\tapp/bookings' \
  "the refusal did not name the colliding item and path"
ok "checking a file claim against the directory above it" check --project "$R" --id narrow --against wide
said 'CHECK=refused' "a prefix overlap was not refused (file declared first)"
said $'COLLISION\twide\tpath\tapp/bookings/cancellation.rb' \
  "the reversed refusal did not name the colliding item and path"

ok "checking two items that share a resource" check --project "$R" --id deploy-a --against deploy-b
said 'CHECK=refused' "a shared holds token was not refused"
said $'COLLISION\tdeploy-b\tresource\tstaging-deploy' \
  "the refusal did not name the colliding item and resource"

ok "checking an item that declares no touches" check --project "$R" --id unknown-writes --against elsewhere
said 'CHECK=refused' "an item with no touches was reported parallel-safe"
said 'unknown-writes declares no touches' "the refusal did not say the subject's writes are unknown"
ok "checking against an item that declares no touches" check --project "$R" --id elsewhere --against unknown-writes
said 'CHECK=refused' "an item with no touches was taken as writing nothing"
said 'unknown-writes declares no touches' "the refusal did not name the item with unknown writes"

ok "checking two disjoint items" check --project "$R" --id wide --against elsewhere
said 'CHECK=clear' "two disjoint items were not reported parallel-safe"
didnt_say 'COLLISION' "a clear check still reported a collision"

# `mark` is the refinement path: an item filed with unknown writes becomes
# parallel-safe once someone has looked, without being refiled.
ok "filling in touches after filing" mark --project "$R" --id unknown-writes --touches 'lib/util.rb'
ok "checking the refined item" check --project "$R" --id unknown-writes --against elsewhere
said 'CHECK=clear' "an item refined with mark --touches is still reported unknown"

# ─── claim: one lock over the check and the record ────────────────────────────
R="$WORK/claiming"
new_repo "$R"
ok "filing the contested item" add --project "$R" "${PK[@]}" --id contested --claim 'the contested item' \
  --source s --touches 'app/contested.rb'
ok "warming the to-do list" list --project "$R"

# Two runs racing for one item. A bare check cannot enforce a refusal — both can
# read a clear answer — so exactly one of these must come away holding it.
# `set +e` inside each subshell: the loser exits non-zero, and under `set -e`
# that would abort the subshell before it could record which one it was.
( set +e; "$TODO" claim --project "$R" --id contested --run run-a >"$WORK/claim-a" 2>&1
  echo "$?" > "$WORK/claim-a.rc" ) &
( set +e; "$TODO" claim --project "$R" --id contested --run run-b >"$WORK/claim-b" 2>&1
  echo "$?" > "$WORK/claim-b.rc" ) &
wait
held="$(grep -l 'CLAIM=held' "$WORK/claim-a" "$WORK/claim-b" | wc -l | tr -d '[:space:]')"
[ "$held" = "1" ] || fail "two concurrent claims produced $held holders, expected exactly 1"
if grep -q 'CLAIM=held' "$WORK/claim-a"; then
  winner=run-a; loser="$WORK/claim-b"; loser_rc="$(cat "$WORK/claim-b.rc")"
else
  winner=run-b; loser="$WORK/claim-a"; loser_rc="$(cat "$WORK/claim-a.rc")"
fi
[ "$loser_rc" != "0" ] || fail "the losing claim exited 0"
has "$loser" 'CLAIM=refused' "the losing claim did not report a refusal"
has "$loser" "HELD_BY=$winner" "the losing claim did not name the run that holds the item"
has "$R/pln/items/contested.md" "claimed_by: $winner" \
  "the holder was not recorded in the item's own record"

# A stale claim is released only by naming the holder it displaces.
refused "stealing under the wrong holder" claim --project "$R" --id contested --run run-c --steal nobody
said "HELD_BY=$winner" "a mis-aimed steal did not name the actual holder"
said 'nothing was released' "a mis-aimed steal did not say the claim stands"
ok "stealing under the right holder" claim --project "$R" --id contested --run run-c --steal "$winner"
said "STOLEN_FROM=$winner" "a steal did not name the holder it displaced"
said 'CLAIM=held' "a steal did not record the new holder"
has "$R/pln/items/contested.md" 'claimed_by: run-c' "a steal did not rewrite the holder"

# A claim that collides is refused and records nothing.
ok "filing an overlapping item" add --project "$R" "${PK[@]}" --id overlapping --claim 'overlapping work' \
  --source s --touches 'app/contested.rb' --distinct-from contested
refused "claiming an item that collides with the held set" claim --project "$R" \
  --id overlapping --run run-d
said 'CHECK=refused' "a colliding claim did not report the collision"
hasnt "$R/pln/items/overlapping.md" 'claimed_by' "a refused claim recorded a holder anyway"

# ─── the same-run path exemption ──────────────────────────────────────────────
# A run's own path overlaps are already scheduler ordering, so refusing them a
# second time stops a plan from claiming the items it exists to do. The exemption
# is per pair and covers `path` alone: `resource`, `unknown` and a foreign run
# keep refusing, and the identity that unlocks it is the run string *and* the
# worktree it claimed from.
R="$WORK/same-run"
new_repo "$R"
mkq() { ok "filing $1" add --project "$R" "${PK[@]}" --id "$1" --claim "$1" --source s "${@:2}"; }
mkq head --touches 'app/shared.rb'
mkq tail --touches 'app/shared.rb' --distinct-from head
mkq probe --touches 'app/shared.rb' --distinct-from head,tail
mkq stranger --touches 'app/shared.rb' --distinct-from head,tail,probe
mkq both-a --touches 'app/both.rb' --holds 'staging-deploy'
mkq both-b --touches 'app/both.rb' --holds 'staging-deploy' --distinct-from both-a

ok "claiming the first item of the run" claim --project "$R" --id head --run plan-1
said 'CLAIM=held' "the first claim of a run was not granted"
has "$R/pln/items/head.md" 'claimed_by: plan-1' "the claim did not record the run"
has "$R/pln/items/head.md" "claimed_in: $R" \
  "the claim record does not carry the worktree it was claimed from"

# The same run, from the same worktree, on a path-overlapping item.
ok "claiming a path-overlapping item for the same run" claim --project "$R" --id tail --run plan-1
said 'CLAIM=held' "a run was refused its own path overlap"
said $'EXEMPT\thead\tpath\tapp/shared.rb' \
  "the exempted claim did not name the same-run overlap it passed over"
said 'CHECK=clear' "an exempted claim did not report the check as clear"

# A shared `holds` resource keeps refusing, including for the pair that shares
#    a path *and* a resource — the case a set-derivation exemption would drop.
ok "claiming the first of the two resource holders" claim --project "$R" --id both-a --run plan-1
refused "claiming a same-run item that shares a holds resource" claim --project "$R" \
  --id both-b --run plan-1
said $'COLLISION\tboth-a\tresource\tstaging-deploy' \
  "a same-run resource collision was not refused, or did not name the resource"
said $'EXEMPT\tboth-a\tpath\tapp/both.rb' \
  "the same pair's path overlap was not exempted alongside the resource refusal"
hasnt "$R/pln/items/both-b.md" 'claimed_by' "a resource-colliding claim recorded a holder anyway"

# A different run is refused, unchanged, naming the item and what it shares.
refused "claiming a path-overlapping item for a different run" claim --project "$R" \
  --id stranger --run plan-2
said $'COLLISION\thead\tpath\tapp/shared.rb' \
  "a foreign run's path collision was not refused, or did not name the item and path"
didnt_say 'EXEMPT' "a foreign run's claim reported an exemption"

# `--against` is honored verbatim: the caller named that set, so nothing in it
#    is exempt.
ok "checking a same-run pair through an explicit --against" check --project "$R" \
  --id probe --against head --run plan-1
said 'CHECK=refused' "--against was given the same-run exemption"
said $'COLLISION\thead\tpath\tapp/shared.rb' "--against did not report the overlap it was handed"

# `check` never reports clear where `claim` would refuse. Run-less it is
#    conservative; with `--run` it agrees with `claim --run` exactly.
ok "checking without a run" check --project "$R" --id probe
said 'CHECK=refused' "a run-less check passed over an overlap it cannot attribute"
said $'COLLISION\thead\tpath\tapp/shared.rb' "a run-less check did not name the overlap"
ok "checking with the run that holds the overlap" check --project "$R" --id probe --run plan-1
said 'CHECK=clear' "check --run disagreed with what claim --run would grant"
said $'EXEMPT\thead\tpath\tapp/shared.rb' "check --run did not name the overlap it passed over"
ok "checking a resource collision with its own run" check --project "$R" --id both-b --run plan-1
said 'CHECK=refused' "check --run reported clear for a pair claim --run refuses"

# An undeclared `touches` on either side keeps refusing, same run or not: an
# unknown write set is not a path overlap and inherits nothing from the argument
# the exemption rests on. Its own to-do list, so the unknown record cannot make the
# checks above refuse for a reason they were not testing.
R="$WORK/same-run-unknown"
new_repo "$R"
mkq silent
mkq vague --touches 'app/vague.rb'
mkq later --touches 'app/later.rb'
refused "claiming a same-run item that declares no touches" claim --project "$R" \
  --id silent --run plan-1
said 'silent declares no touches' "an item with unknown writes was claimable by its own run"
ok "claiming an item that later loses its touches" claim --project "$R" --id vague --run plan-1
ok "clearing the held item's touches" mark --project "$R" --id vague --run plan-1 --touches ''
refused "claiming against a same-run item whose writes are unknown" claim --project "$R" \
  --id later --run plan-1
said $'COLLISION\tvague\tunknown' \
  "a same-run item with no touches was exempted through the unknown branch"

# One run string, two worktrees: two repositories whose instructions declare
#    one to-do-list root meet in one to-do list, and the run string alone cannot separate
#    them. The claiming worktree is what does.
QROOT="$WORK/shared-root"
for tree in tree-one tree-two; do
  new_repo "$WORK/$tree"
  printf 'pln-todo: %s\n' "$QROOT" > "$WORK/$tree/CLAUDE.md"
done
ok "filing into the shared root from the first tree" add --project "$WORK/tree-one" "${PK[@]}" \
  --id shared-head --claim 'shared head' --source s --touches 'app/shared.rb'
is TODO_ROOT "$QROOT" "the declared root was not adopted from the first tree"
ok "filing into the shared root from the second tree" add --project "$WORK/tree-two" "${PK[@]}" \
  --id shared-tail --claim 'shared tail' --source s --touches 'app/shared.rb' --distinct-from shared-head
is TODO_ROOT "$QROOT" "the two trees did not resolve to one to-do-list root"
ok "claiming from the first tree" claim --project "$WORK/tree-one" --id shared-head --run 2026-08-31-x
has "$QROOT/items/shared-head.md" "claimed_in: $WORK/tree-one" \
  "the claim did not record which of the two trees it came from"
refused "claiming the same run's overlap from another worktree" claim \
  --project "$WORK/tree-two" --id shared-tail --run 2026-08-31-x
said $'COLLISION\tshared-head\tpath\tapp/shared.rb' \
  "one run string in two worktrees passed its own overlap"
ok "claiming the same run's overlap from the worktree that holds it" claim \
  --project "$WORK/tree-one" --id shared-tail --run 2026-08-31-x
said 'CLAIM=held' "the claiming worktree was refused its own overlap"
# The holder gate reads the same pair the exemption does: the run string alone
# does not make a re-claim the holder's own.
refused "re-claiming a held item from another worktree under the same run string" claim \
  --project "$WORK/tree-two" --id shared-head --run 2026-08-31-x
said "HELD_IN=$WORK/tree-one" \
  "a cross-worktree re-claim was not told which tree holds the item"
has "$QROOT/items/shared-head.md" "claimed_in: $WORK/tree-one" \
  "a refused cross-worktree re-claim still moved the holder record"
ok "re-claiming a held item from the worktree that holds it" claim \
  --project "$WORK/tree-one" --id shared-head --run 2026-08-31-x
said 'CLAIM=held' "the holder was refused a re-claim in its own tree"
ok "filing a disjoint item into the shared root" add --project "$WORK/tree-one" "${PK[@]}" \
  --id shared-solo --claim 'shared solo' --source s --touches 'app/solo.rb'
ok "claiming the disjoint item from the first tree" claim \
  --project "$WORK/tree-one" --id shared-solo --run 2026-08-31-x
ok "taking a cross-worktree hold with --steal" claim \
  --project "$WORK/tree-two" --id shared-solo --run 2026-08-31-x --steal 2026-08-31-x
said 'STOLEN_FROM=2026-08-31-x' "a cross-worktree steal did not name the holder it displaced"
has "$QROOT/items/shared-solo.md" "claimed_in: $WORK/tree-two" \
  "a cross-worktree steal did not move the worktree half of the holder record"

# The rendered index names its holders. The index is the artifact people open by
# hand, and a claim a reader cannot see is a claim that gets taken twice — which
# is what two trees of one repository, sharing this root, actually did.
ok "refreshing the shared index" list --project "$WORK/tree-one"
line_is "$QROOT/TO-DO.md" \
  '- [ ] ready · shared head → `items/shared-head.md` · held by 2026-08-31-x in tree-one' \
  "the index line for a held item did not name its holder and the tree it was claimed from"
line_is "$QROOT/TO-DO.md" \
  '- [ ] ready · shared solo → `items/shared-solo.md` · held by 2026-08-31-x in tree-two' \
  "the index did not follow a cross-worktree steal to the tree that now holds it"

# A project that answered "the shared git directory" and later declares a to-do
# location still hears about it: the leg wins, the to-do list does not move, and the
# declaration is reported instead of being silently passed over.
D="$WORK/declared-later"
new_repo "$D"
mkdir -p "$D/.git/pln"
ok "resolving to the shared git directory" init --project "$D"
is RESOLVED_BY common-dir "the shared git directory leg did not win"
is DECLARED_TODO - "a project declaring nothing reported a declaration"
mkdir -p "$D/notes"
printf 'a to-do\n' > "$D/notes/TODO.md"
printf 'pln-todo: notes/TODO.md\n' > "$D/CLAUDE.md"
ok "resolving again once a to-do location is declared" init --project "$D"
is RESOLVED_BY common-dir "a later declaration silently moved the to-do list"
is TODO_ROOT "$D/.git/pln" "a later declaration moved the to-do-list root"
is DECLARED_TODO "$D/notes/TODO.md" "a declared to-do location was passed over in silence"
said 'is declared but the to-do list already resolved to' \
  "the resolution report did not say what it passed over"
# A declaration that names the root already in use is not something passed over.
printf 'pln-todo: .git/pln\n' > "$D/CLAUDE.md"
ok "declaring the root already in use" init --project "$D"
is DECLARED_TODO - "the root already in use was reported as a passed-over declaration"

# Pickup is where the write set gets declared: filing stays free, and the run
# that has just read the item fills the field the collision check depends on.
P="$WORK/pickup"
new_repo "$P"
ok "filing an item with no write set" add --project "$P" "${PK[@]}" --id vague-pickup \
  --claim 'filed in one sentence' --source s
refused "claiming an item that still declares no write set" claim \
  --project "$P" --id vague-pickup --run pick-1
said 'declares no touches' "the refusal did not name the empty field"
said '--touches' "the refusal did not name the way out"
ok "declaring the write set on the claim" claim --project "$P" --id vague-pickup \
  --run pick-1 --touches 'app/a.rb,app/b.rb' --holds 'port-block'
said 'CLAIM=held' "declaring a write set at pickup did not take the item"
said 'TOUCHES=app/a.rb,app/b.rb' "the claim did not read the write set back off the record"
has "$P/pln/items/vague-pickup.md" 'touches: [app/a.rb, app/b.rb]' \
  "the claim did not write the declared write set to the record"
has "$P/pln/items/vague-pickup.md" 'holds: [port-block]' \
  "the claim did not write the declared resources to the record"
# What was declared at pickup is what the next claim is checked against.
ok "filing an overlapping second item" add --project "$P" "${PK[@]}" --id vague-overlap \
  --claim 'overlaps the first' --source s --touches 'app/b.rb' --distinct-from vague-pickup
refused "claiming an item that overlaps a set declared at pickup" claim \
  --project "$P" --id vague-overlap --run pick-2
said $'COLLISION\tvague-pickup\tpath\tapp/b.rb' \
  "a write set declared at pickup was not compared against the next claim"

# An item nobody holds ends at its path, and a record written before
# `claimed_in` existed names its run rather than inventing a tree for it.
ok "refreshing the pickup index" list --project "$P"
line_is "$P/pln/TO-DO.md" \
  '- [ ] ready · overlaps the first → `items/vague-overlap.md`' \
  "an unheld item did not end at its path"
LC_ALL=C sed '/^claimed_in:/d' "$P/pln/items/vague-pickup.md" > "$P/pln/items/vague-pickup.md.tmp"
mv "$P/pln/items/vague-pickup.md.tmp" "$P/pln/items/vague-pickup.md"
ok "refreshing the index over a record with no worktree recorded" list --project "$P"
line_is "$P/pln/TO-DO.md" \
  '- [ ] ready · filed in one sentence → `items/vague-pickup.md` · held by pick-1' \
  "a holder record predating claimed_in did not name its run alone"

# Marking is attributable: a run that has been stolen from cannot record a
# completion the to-do list no longer backs, and an unheld record is marked by anyone.
H="$WORK/holder-marking"
new_repo "$H"
ok "filing an item to be stolen" add --project "$H" "${PK[@]}" --id contested-close \
  --claim 'an item two runs both want' --source s --touches 'app/c.rb'
ok "marking an unheld record without naming a run" mark --project "$H" \
  --id contested-close --status ready
ok "the first run claiming it" claim --project "$H" --id contested-close --run run-first
ok "the holder marking its own item" mark --project "$H" --id contested-close \
  --run run-first --state '[-]'
refused "marking a held item without naming a run" mark --project "$H" \
  --id contested-close --state '[x]'
said 'HELD_BY=run-first' "a refused mark did not name the holder"
said 'claim --steal run-first' "a refused mark did not say how to take the item back"
ok "the second run stealing it" claim --project "$H" --id contested-close \
  --run run-second --steal run-first
refused "the stolen-from run marking it done" mark --project "$H" \
  --id contested-close --run run-first --state '[x]'
said 'HELD_BY=run-second' "the displaced run was not told who holds the item now"
has "$H/pln/items/contested-close.md" 'state: "[-]"' \
  "a refused mark still wrote through to the record"
ok "the run that really did the work taking it back" claim --project "$H" \
  --id contested-close --run run-first --steal run-second
ok "marking it done once it is held again" mark --project "$H" --id contested-close \
  --run run-first --state '[x]'
has "$H/pln/items/contested-close.md" 'state: "[x]"' \
  "the holder was refused the completion it had taken back"

# The lock is attributable, a provably dead holder is broken, and a read never
# fails against a live one — because a caller that cannot read the to-do list reaches
# for TO-DO.md by hand, which carries no holder and reports another run's
# claimed items as untaken.
L="$WORK/locking"
new_repo "$L"
ok "filing an item to read back" add --project "$L" "${PK[@]}" --id locked-item \
  --claim 'an item to read under a lock' --source s --touches 'app/l.rb'
ok "claiming it so the record has a holder" claim --project "$L" --id locked-item --run lock-run

# A lock left by a run that is gone is broken, and the break is reported.
mkdir -p "$L/pln/.lock"
printf '999999\t%s\t2026-09-02T09:00:00Z\n' "$(hostname)" > "$L/pln/.lock/owner"
ok "reading past a lock whose holder is not running" list --project "$L"
said 'no longer running' "a lock left by a dead holder was not reported as cleared"
said 'pid 999999' "the cleared lock did not name the holder it belonged to"
is INDEX_REFRESHED 1 "breaking a dead lock did not go on to refresh the index"
[ ! -d "$L/pln/.lock" ] || fail "the dead holder's lock was left in place"

# An owner file that cannot be read is only stale once it is old: a lock taken
# microseconds ago has not written its owner yet, and must not be broken.
mkdir -p "$L/pln/.lock"
ok "reading past a fresh unattributed lock" list --project "$L"
is INDEX_REFRESHED 0 "a lock with no owner yet was broken instead of waited on"
didnt_say 'no longer running' "a fresh unattributed lock was reported as dead"

# A lock held by a live process is never broken, and a read still answers.
printf '%s\t%s\t2026-09-02T13:00:00Z\n' "$$" "$(hostname)" > "$L/pln/.lock/owner"
ok "reading while a live run holds the lock" list --project "$L"
is INDEX_REFRESHED 0 "a read refreshed the index while another run held the lock"
said 'is current' "the read did not say the listing is derived rather than stale"
said 'locked-item' "a read under a live lock did not render the to-do list"
[ -d "$L/pln/.lock" ] || fail "a live run's lock was broken"

# A write still refuses, names the holder, and says what not to do instead.
refused "writing while a live run holds the lock" mark --project "$L" \
  --id locked-item --run lock-run --status ready
said 'the to-do list is locked by pid' "a refused write did not name the holder"
said 'clear it with: rmdir' "a refused write did not say how to clear a lock left behind"
said 'carries no holder' "a refused write did not warn against reading the index by hand"
rm -rf "$L/pln/.lock"

# ─── mark: the three markers, the flag, and the sub-item checklist ────────────
R="$WORK/marking"
new_repo "$R"
ok "filing an item to mark" add --project "$R" "${PK[@]}" --id partly --claim 'an item done in parts' --source s
detail="$R/pln/items/partly.md"
for state in '[ ]' '[-]' '[x]'; do
  ok "marking $state" mark --project "$R" --id "partly" --state "$state"
  line_is "$detail" "state: \"$state\"" "mark did not set the completion marker to $state"
  case "$(field INDEX_LINE)" in
    "- $state "*) ;;
    *) fail "the index line does not carry the $state marker mark just set" ;;
  esac
done

# The parent's marker is what its sub-items add up to: any child done and any
# child not makes it `[-]`. The checklist is body text the helper appends to and
# the parent's own marker is frontmatter, so the two are set together here.
ok "adding a finished sub-item" mark --project "$R" --id partly \
  --add-sub-item 'release the held dates when a booking is cancelled' --sub-item-state '[x]'
ok "adding an unfinished sub-item" mark --project "$R" --id partly \
  --add-sub-item 'the same when the host cancels rather than the guest'
line_is "$detail" '- [x] release the held dates when a booking is cancelled' \
  "mark did not append the finished sub-item under the checklist"
line_is "$detail" '- [ ] the same when the host cancels rather than the guest' \
  "mark did not append the unfinished sub-item under the checklist"
ok "deriving the parent from mixed children" mark --project "$R" --id partly --state '[-]'
line_is "$detail" 'state: "[-]"' "a parent with mixed children is not [-]"
case "$(field INDEX_LINE)" in
  '- [-] '*) ;;
  *) fail "the index line does not show the derived [-] parent" ;;
esac

# The flag is set and cleared after filing, since an item that becomes urgent
# must not have to be refiled.
ok "flagging an item urgent" mark --project "$R" --id partly --urgent true
line_is "$detail" 'urgent: true' "mark did not set the urgency flag"
case "$(field INDEX_LINE)" in
  '- [-] ! '*) ;;
  *) fail "the index line does not carry the ! flag mark just set" ;;
esac
has "$R/pln/TO-DO.md" '## Urgent' "a flagged item did not move into the Urgent section"
ok "clearing the flag" mark --project "$R" --id partly --urgent false
line_is "$detail" 'urgent: false' "mark did not clear the urgency flag"
case "$(field INDEX_LINE)" in
  '- [-] ! '*) fail "the index line still carries the ! flag after it was cleared" ;;
esac
hasnt "$R/pln/TO-DO.md" '## Urgent' "the Urgent section survived its last item being cleared"

# The other frontmatter fields a refinement sets.
ok "refining the rest of the frontmatter" mark --project "$R" --id partly \
  --status blocked --group refunds --holds 'staging-deploy' --depends-on 'other-item' \
  --source 'the review that found it'
for f in 'status: blocked' 'group: refunds' 'holds: [staging-deploy]' \
  'depends_on: [other-item]' 'source: the review that found it'; do
  line_is "$detail" "$f" "mark did not set '$f'"
done
has "$R/pln/TO-DO.md" '## refunds' "a regrouped item did not move under its group heading"

# The helper owns the frontmatter and the checklist it appends to, and nothing
# else in the body.
printf '\nA paragraph a person wrote.\n' >> "$detail"
ok "marking an item with hand-written body prose" mark --project "$R" --id partly --status ready
line_is "$detail" 'A paragraph a person wrote.' "mark rewrote body prose it did not write"

# ─── archive: a record moves, and nothing is ever destroyed ───────────────────
R="$WORK/archiving"
new_repo "$R"
ok "filing an item to finish" add --project "$R" "${PK[@]}" --id finished --claim 'work that landed' --source s
printf '\nEvidence a person wrote into the packet.\n' >> "$R/pln/items/finished.md"

# `completed` is refused for a record nobody marked `[x]`: the marking and the
# evidence cannot come apart.
refused "archiving an unfinished item as completed" archive --project "$R" --id finished \
  --disposition completed --evidence 'the commit that closed it'
said 'nothing writes a completion nobody verified' \
  "an unverified completion was refused without saying why"
[ -f "$R/pln/items/finished.md" ] || fail "a refused archive removed the live record"

ok "marking the item done" mark --project "$R" --id finished --state '[x]'
ok "archiving the finished item" archive --project "$R" --id finished \
  --disposition completed --evidence 'commit abc1234'
archived="$(field ARCHIVE_FILE)"
month_index="$(field ARCHIVE_INDEX)"
[ "$archived" = "$R/pln/archive/2026-08/finished.md" ] \
  || fail "the archive path is not <to-do-list root>/archive/<YYYY-MM>/<slug>.md: $archived"
[ "$month_index" = "$R/pln/archive/2026-08/index.md" ] \
  || fail "the month index is not beside the archived record: $month_index"
is DISPOSITION completed "archive did not report the disposition"
is STATE '[x]' "archive did not report the state the record kept"

# The record exists at the archive path and nowhere else, with its body intact.
[ ! -e "$R/pln/items/finished.md" ] || fail "the record is still in the live to-do list after archiving"
hasnt "$R/pln/TO-DO.md" 'items/finished.md' "the archived item still has a live index line"
line_is "$archived" '# work that landed' "the archived record lost its claim"
line_is "$archived" 'Evidence a person wrote into the packet.' "the archived record lost its body"
for f in 'disposition: completed' 'archived: 2026-08-27' 'evidence: commit abc1234'; do
  line_is "$archived" "$f" "the archived record is missing '$f'"
done
has "$month_index" '- [x] completed · work that landed → `finished.md` — commit abc1234' \
  "the month index did not gain the archived record's line"

# A terminal state that is not a completion keeps the state it had: nothing
# writes an [x] for work nobody verified.
ok "filing an item finished elsewhere" add --project "$R" "${PK[@]}" --id elsewhere-done \
  --claim 'work that got done some other way' --source s
ok "marking what actually landed" mark --project "$R" --id elsewhere-done --state '[-]'
ok "archiving on the user's confirmation" archive --project "$R" --id elsewhere-done \
  --disposition resolved-elsewhere --evidence 'the user said the refactor covered it'
is STATE '[-]' "an externally-resolved record did not keep its own state"
hasnt "$(field ARCHIVE_FILE)" 'state: "[x]"' "an externally-resolved record gained an [x]"
has "$month_index" 'resolved-elsewhere · work that got done some other way' \
  "the month index did not record the terminal disposition"

# Archiving refuses rather than overwriting an occupied destination — an
# unguarded `mv` would destroy the record the archive exists to keep.
ok "refiling under an archived id" add --project "$R" "${PK[@]}" --id finished \
  --claim 'the same work came back' --source s
ok "marking the refiled item done" mark --project "$R" --id finished --state '[x]'
refused "archiving over an existing record" archive --project "$R" --id finished \
  --disposition completed --evidence 'a second commit'
said 'nothing was overwritten' "a refused archive did not say the record was untouched"
line_is "$archived" '# work that landed' "a refused archive overwrote the archived record"
[ -f "$R/pln/items/finished.md" ] || fail "a refused archive removed the live record"

# There is no delete subcommand, and an unknown one is refused rather than
# guessed at.
refused "a delete subcommand" delete --project "$R" --id finished
has "$WORK/err" 'There is no delete subcommand' \
  "the usage text does not say that a record is archived, never destroyed"
hasnt "$WORK/err" 'pln-todo delete' "the usage text advertises a delete subcommand"
[ -f "$R/pln/items/finished.md" ] || fail "a refused subcommand removed a record"

# ─── stale: candidates, and not one write ─────────────────────────────────────
R="$WORK/staleness"
new_repo "$R"
PLN_TODO_DATE=2026-01-01 ok "filing an aged item" add --project "$R" "${PK[@]}" --id aged \
  --claim 'filed long ago' --source s --touches 'a.rb'
PLN_TODO_DATE=2026-01-01 ok "filing an item to abandon" add --project "$R" "${PK[@]}" --id abandoned \
  --claim 'claimed and left' --source s --touches 'b.rb'
PLN_TODO_DATE=2026-01-01 ok "abandoning a claim" claim --project "$R" --id abandoned --run gone-run
ok "filing a finished item nobody archived" add --project "$R" "${PK[@]}" --id done-not-archived \
  --claim 'marked done and left in the live to-do list' --source s
ok "marking it done" mark --project "$R" --id done-not-archived --state '[x]'
ok "filing a dropped item" add --project "$R" "${PK[@]}" --id dropped-not-archived \
  --claim 'dropped and left in the live to-do list' --source s
ok "dropping it" mark --project "$R" --id dropped-not-archived --status dropped
ok "filing a fresh item" add --project "$R" "${PK[@]}" --id fresh --claim 'filed today' --source s

before="$(cd "$R/pln" && find . -type f | sort | xargs shasum)"
ok "reporting staleness" stale --project "$R" --days 30
is STALE_DAYS 30 "stale did not report the window it used"
is STALE_CUTOFF 2026-07-28 "stale did not report the cutoff it computed"
said $'STALE\taged\taged\t-\tfiled long ago' "an aged item was not reported, or its line carries no claim"
said $'STALE\tabandoned\tclaim-abandoned\tgone-run\tclaimed and left' \
  "an abandoned claim was not reported with its holder and its claim"
said $'STALE\tdone-not-archived\tcompleted-not-archived\t-\tmarked done and left in the live to-do list' \
  "a completed but unarchived record was not reported with its claim"
said $'STALE\tdropped-not-archived\tdropped-not-archived\t-\tdropped and left in the live to-do list' \
  "a dropped but unarchived record was not reported with its claim"
didnt_say $'STALE\tfresh' "a fresh item was reported stale"
is STALE_COUNT 4 "stale reported the wrong number of candidates"
after="$(cd "$R/pln" && find . -type f | sort | xargs shasum)"
[ "$before" = "$after" ] || fail "stale wrote to the to-do list; it reports and never writes"

# ─── a claim has a holder, and a holder can be gone ───────────────────────────
# A claim is the only assertion in this store with no expiry: it says somebody is
# writing those paths right now, and until the holder gives it back it keeps
# refusing everyone. A run that never reaches its own close cannot give it back,
# so the hold outlives the work — which is the whole failure this section covers.
# `claimed_in` is the evidence, and the rule is `lock_is_dead`'s: release where
# the worktree is gone, never on a guess.
LROOT="$WORK/liveness-root"
for tree in live-one live-two; do
  new_repo "$WORK/$tree"
  printf 'pln-todo: %s\n' "$LROOT" > "$WORK/$tree/CLAUDE.md"
done
ok "filing an item for the holder to take" add --project "$WORK/live-one" "${PK[@]}" --id held-by-gone \
  --claim 'taken by a run that never came back' --source s --touches 'api/shared.ts'
ok "filing the item that will want the same path" add --project "$WORK/live-one" "${PK[@]}" --id wants-same-path \
  --claim 'needs the path the vanished run declared' --source s --touches 'api/shared.ts,api/own.ts' \
  --distinct-from held-by-gone
ok "filing an item held by a tree that stays" add --project "$WORK/live-one" "${PK[@]}" --id held-by-living \
  --claim 'taken by a run that is still going' --source s --touches 'api/living.ts'
ok "filing the item that wants the living run's path" add --project "$WORK/live-one" "${PK[@]}" --id wants-living-path \
  --claim 'needs the path the live run declared' --source s --touches 'api/living.ts' \
  --distinct-from held-by-living
ok "the second tree taking both items" claim --project "$WORK/live-two" --id held-by-gone --run 2026-08-27-two
ok "the second tree taking the other item" claim --project "$WORK/live-two" --id held-by-living --run 2026-08-27-two

# While both holders are live, both refuse. This is the property the liveness
# test must not cost: a run that is still going keeps its paths.
refused "claiming across a live holder's declared path" claim --project "$WORK/live-one" \
  --id wants-same-path --run 2026-08-27-one
said $'COLLISION\theld-by-gone\tpath\tapi/shared.ts' "a live holder's path overlap was not refused"

rm -rf "$WORK/live-two"

# The worktree is gone, so the run that claimed from it is writing nothing. Its
# declared set stops constraining anyone — and the line says so rather than the
# record silently vanishing from the comparison, because "never claimed" and
# "claimant is gone" are different facts about an item.
ok "claiming across a holder whose worktree is gone" claim --project "$WORK/live-one" \
  --id wants-same-path --run 2026-08-27-one
said $'DEAD_HOLDER\theld-by-gone\t2026-08-27-two\t'"$WORK/live-two" \
  "a claim whose worktree is gone was not reported as a dead holder"
said 'CHECK=clear' "a dead holder's declared paths still refused a live run"
didnt_say $'COLLISION\theld-by-gone' "a dead holder's paths were compared anyway"

# `check` is advisory and may be conservative, never disagree: what it reports is
# what `claim` would do.
ok "checking across a holder whose worktree is gone" check --project "$WORK/live-one" \
  --id wants-living-path --run 2026-08-27-one
said $'DEAD_HOLDER\theld-by-gone' "check did not see the dead holder claim saw"
said 'CHECK=clear' "check and claim disagreed about a dead holder"

# Taking the dead-held item itself. No `--steal`, because `--steal` is a decision
# and an absent worktree is a fact — but the release is reported, never silent.
ok "claiming an item whose own holder is gone" claim --project "$WORK/live-one" \
  --id held-by-gone --run 2026-08-27-one
is RELEASED_DEAD 2026-08-27-two "taking a dead holder's item did not name the holder it released"
is RELEASED_FROM "$WORK/live-two" "the released claim did not name the worktree that is gone"
is CLAIM held "an item whose holder's worktree is gone was not claimable"
didnt_say 'STOLEN_FROM' "a release on evidence was reported as a steal"

# A wrong `--steal` is still refused when the holder is dead. The caller named a
# holder this store does not have, and proceeding would confirm something false
# rather than correct it.
ok "filing another item for the vanished tree" add --project "$WORK/live-one" "${PK[@]}" --id wrong-steal \
  --claim 'held by the vanished tree' --source s --touches 'api/wrong.ts'
new_repo "$WORK/live-five"
printf 'pln-todo: %s\n' "$LROOT" > "$WORK/live-five/CLAUDE.md"
ok "the fifth tree taking it" claim --project "$WORK/live-five" --id wrong-steal --run 2026-08-27-five
rm -rf "$WORK/live-five"
refused "naming the wrong holder while the real one is gone" claim --project "$WORK/live-one" \
  --id wrong-steal --run 2026-08-27-one --steal nobody
said 'nothing was released' "a wrong --steal was excused because the holder was gone"
has "$LROOT/items/wrong-steal.md" 'claimed_by: 2026-08-27-five' \
  "a refused steal still moved the holder"

# A caller-named `--against` set is the caller's question, not the store's
# answer, so the liveness skip is not applied to it.
ok "checking against a named set that includes a dead holder's item" check \
  --project "$WORK/live-one" --id wants-living-path --against held-by-living
said 'CHECK=refused' "a named set carrying a dead holder's item did not refuse"
said $'COLLISION\theld-by-living\tpath\tapi/living.ts' \
  "a caller-named set was filtered by holder liveness instead of honored verbatim"

# ─── giving an item back ──────────────────────────────────────────────────────
# Before `release` a claim had exactly two ends: the run's own close, or someone
# else's `--steal`. Everything else — interrupted, out of context, or simply an
# item the run decided not to take — leaked the hold, because the only other call
# shaped like "I am not working this" is `archive`, which removes the record.
ok "filing an item to take and give back" add --project "$WORK/live-one" "${PK[@]}" --id give-back \
  --claim 'taken and handed back' --source s --touches 'api/give.ts'
ok "taking it" claim --project "$WORK/live-one" --id give-back --run 2026-08-27-one
ok "releasing one's own claim" release --project "$WORK/live-one" --id give-back --run 2026-08-27-one \
  --not-now 'the user: not in this run'
is RELEASE released "a run could not release its own claim"
is RELEASE_REASON own-claim "releasing one's own claim was attributed to something else"
is WAS_HELD_BY 2026-08-27-one "the release did not name the holder it cleared"
hasnt "$LROOT/items/give-back.md" 'claimed_by:' \
  "a released record kept a claimed_by key; it should read like one nobody has taken"
hasnt "$LROOT/items/give-back.md" 'claimed_in:' "a released record kept a claimed_in key"
has "$LROOT/items/give-back.md" 'touches: [api/give.ts]' \
  "releasing a claim disturbed the rest of the record"
line_is "$LROOT/TO-DO.md" \
  '- [ ] ready · taken and handed back → `items/give-back.md`' \
  "the index still shows a holder for a released item"
ok "re-taking a released item from another run" claim --project "$WORK/live-one" \
  --id give-back --run 2026-08-27-other
said 'CLAIM=held' "a released item was not freely claimable again"
didnt_say 'STOLEN_FROM' "re-taking a released item was reported as a steal"

# Releasing what nobody holds is quiet. A close that releases every id it took
# should not have to remember which ones it actually got.
ok "releasing an item nobody holds" release --project "$WORK/live-one" --id wants-living-path \
  --run 2026-08-27-one
is RELEASE noop "releasing an unheld item was not a quiet no-op"

# A live holder is not released out from under: that is a decision, and `--steal`
# is where a decision is made and recorded.
refused "releasing a live holder's claim" release --project "$WORK/live-one" --id give-back \
  --run 2026-08-27-one
is RELEASE refused "a foreign live claim was released"
said 'claim --steal 2026-08-27-other' "the refusal did not name the way to move a live holder"
has "$LROOT/items/give-back.md" 'claimed_by: 2026-08-27-other' \
  "a refused release still cleared the holder"

# A dead holder's claim can be released without taking the item — the case where
# you are tidying up after a run rather than picking up its work.
ok "filing an item for the vanished tree to hold" add --project "$WORK/live-one" "${PK[@]}" --id tidy-up \
  --claim 'held by a tree that is gone' --source s --touches 'api/tidy.ts'
new_repo "$WORK/live-three"
printf 'pln-todo: %s\n' "$LROOT" > "$WORK/live-three/CLAUDE.md"
ok "the third tree taking it" claim --project "$WORK/live-three" --id tidy-up --run 2026-08-27-three
rm -rf "$WORK/live-three"
ok "releasing a claim whose worktree is gone" release --project "$WORK/live-one" --id tidy-up \
  --run 2026-08-27-one
is RELEASE_REASON holder-gone "releasing a vanished holder's claim was attributed to the releasing run"
is WAS_HELD_BY 2026-08-27-three "the release did not name the holder whose tree is gone"
hasnt "$LROOT/items/tidy-up.md" 'claimed_by:' "the vanished holder's claim was not cleared"

# ─── a claimed item ends done, or with the user's "not now" on record ─────────
# Partly done stopped being a place a run can quietly stop. A run giving back its
# own claim on an item short of [x] says why, in the one rewrite that clears the
# holder: the user's words, the question it leaves them, or what the item waits
# on. Without one of those the release is refused and the record is untouched.
ok "filing an item to leave partly done" add --project "$WORK/live-one" "${PK[@]}" --id part-done \
  --claim 'started and not finished' --source s --touches 'api/part.ts'
ok "taking it" claim --project "$WORK/live-one" --id part-done --run 2026-08-27-one
ok "marking it partly done" mark --project "$WORK/live-one" --id part-done \
  --run 2026-08-27-one --state '[-]'
cp "$LROOT/items/part-done.md" "$WORK/part-done.before"
refused "releasing one's own partly done claim with nothing recorded" release \
  --project "$WORK/live-one" --id part-done --run 2026-08-27-one
[ "$Q_RC" = 3 ] || fail "a bare release of a partly done claim exited $Q_RC, not 3"
is RELEASE refused "a partly done claim was released with nothing recorded"
said '--not-now' "the refusal did not name the user's not-now"
said '--ask' "the refusal did not name the question route"
said '--blocked' "the refusal did not name the blocked route"
cmp -s "$WORK/part-done.before" "$LROOT/items/part-done.md" \
  || fail "a refused release changed the record"
refused "two reasons on one release" release --project "$WORK/live-one" --id part-done \
  --run 2026-08-27-one --not-now 'a' --ask 'b'
[ "$Q_RC" = 2 ] || fail "a release carrying two reasons exited $Q_RC, not 2"
cmp -s "$WORK/part-done.before" "$LROOT/items/part-done.md" \
  || fail "a release carrying two reasons changed the record"
ok "releasing it with the user's not-now" release --project "$WORK/live-one" --id part-done \
  --run 2026-08-27-one --not-now 'not this release, after the fee rules land'
is RELEASE released "a partly done claim carrying the user's words was not released"
is RELEASE_WITH not-now "the release did not say what it recorded"
has "$LROOT/items/part-done.md" 'not_now: not this release, after the fee rules land' \
  "the user's words were not written to the record"
hasnt "$LROOT/items/part-done.md" 'claimed_by:' "the not-now release kept the holder"
hasnt "$LROOT/items/part-done.md" 'claimed_at:' "the not-now release kept the claim date"
hasnt "$LROOT/items/part-done.md" 'claimed_in:' "the not-now release kept the worktree"
has "$LROOT/items/part-done.md" 'state: "[-]"' "the not-now release changed the item's state"

# A claim never started is refused the same way: [ ] is not done either.
ok "filing an item to leave unstarted" add --project "$WORK/live-one" "${PK[@]}" --id not-started \
  --claim 'taken and never started' --source s --touches 'api/unstarted.ts'
ok "taking it" claim --project "$WORK/live-one" --id not-started --run 2026-08-27-one
refused "releasing one's own unstarted claim with nothing recorded" release \
  --project "$WORK/live-one" --id not-started --run 2026-08-27-one
is RELEASE refused "an unstarted claim was released with nothing recorded"
has "$LROOT/items/not-started.md" 'claimed_by: 2026-08-27-one' "a refused release cleared the holder"
ok "releasing it with a question for the user" release --project "$WORK/live-one" \
  --id not-started --run 2026-08-27-one --ask 'refund to the card or as credit?'
is RELEASE_WITH ask "the question release did not say what it recorded"
has "$LROOT/items/not-started.md" 'status: decide' "the question release did not set decide"
has "$LROOT/items/not-started.md" 'question: refund to the card or as credit?' \
  "the question was not written to the record"
hasnt "$LROOT/items/not-started.md" 'claimed_by:' "the question release kept the holder"

ok "taking it again" claim --project "$WORK/live-one" --id not-started --run 2026-08-27-one
ok "releasing it as blocked" release --project "$WORK/live-one" --id not-started \
  --run 2026-08-27-one --blocked 'the payments sandbox credential, refused on the refund call'
is RELEASE_WITH blocked "the blocked release did not say what it recorded"
has "$LROOT/items/not-started.md" 'status: blocked' "the blocked release did not set blocked"
has "$LROOT/items/not-started.md" 'waits_on: the payments sandbox credential, refused on the refund call' \
  "what the item waits on was not written to the record"
hasnt "$LROOT/items/not-started.md" 'claimed_by:' "the blocked release kept the holder"
hasnt "$LROOT/items/not-started.md" 'question:' \
  "a blocked release left the earlier release's question beside its own reason"

# A record carries the reason of its latest release only.
ok "taking it once more" claim --project "$WORK/live-one" --id not-started --run 2026-08-27-one
ok "releasing it with a question again" release --project "$WORK/live-one" \
  --id not-started --run 2026-08-27-one --ask 'refund to the card or as credit?'
hasnt "$LROOT/items/not-started.md" 'waits_on:' \
  "a question release left the earlier release's wait beside its own reason"
ok "taking it a last time" claim --project "$WORK/live-one" --id not-started --run 2026-08-27-one
ok "releasing it with the user's not-now" release --project "$WORK/live-one" \
  --id not-started --run 2026-08-27-one --not-now 'the user: after the fee rules land'
has "$LROOT/items/not-started.md" 'not_now: the user: after the fee rules land' \
  "the not-now release did not write the user's words"
hasnt "$LROOT/items/not-started.md" 'question:' \
  "a not-now release left the earlier release's question beside the user's words"

# A finished item releases as it always did, with nothing to say.
ok "filing an item to finish" add --project "$WORK/live-one" "${PK[@]}" --id all-done \
  --claim 'finished in the run' --source s --touches 'api/done.ts'
ok "taking it" claim --project "$WORK/live-one" --id all-done --run 2026-08-27-one
ok "marking it done" mark --project "$WORK/live-one" --id all-done --run 2026-08-27-one --state '[x]'
ok "releasing a finished claim" release --project "$WORK/live-one" --id all-done --run 2026-08-27-one
is RELEASE released "a finished claim was not released"
is RELEASE_WITH none "a bare release of a finished claim reported a reason"

# `mark --not-now` is how "not now" is recorded without a release.
ok "recording not-now with mark" mark --project "$WORK/live-one" --id all-done \
  --not-now 'the user: its own session'
has "$LROOT/items/all-done.md" 'not_now: the user: its own session' "mark did not write not_now"
ok "filing an item to answer by mark" add --project "$WORK/live-one" "${PK[@]}" --id answered-later \
  --claim 'asked about and answered later' --source s --touches 'api/answered.ts'
ok "taking it" claim --project "$WORK/live-one" --id answered-later --run 2026-08-27-one
ok "releasing it with a question" release --project "$WORK/live-one" --id answered-later \
  --run 2026-08-27-one --ask 'now or after the release?'
ok "recording the answer with mark" mark --project "$WORK/live-one" --id answered-later \
  --status ready --not-now 'the user: after the release'
has "$LROOT/items/answered-later.md" 'not_now: the user: after the release' "mark did not write not_now"
hasnt "$LROOT/items/answered-later.md" 'question:' "mark --not-now left the answered question on the record"

# ─── an unknown holder, and an unknown write set ──────────────────────────────
# A record predating `claimed_in` names no tree, so nothing here can tell whether
# its run is still going. Absence of evidence is not evidence, and it keeps
# refusing.
ok "filing an item held under an older record shape" add --project "$WORK/live-one" "${PK[@]}" --id old-shape \
  --claim 'claimed before the worktree was recorded' --source s --touches 'api/old.ts'
ok "taking it" claim --project "$WORK/live-one" --id old-shape --run 2026-08-27-one
LC_ALL=C sed '/^claimed_in:/d' "$LROOT/items/old-shape.md" > "$LROOT/items/old-shape.md.tmp"
mv "$LROOT/items/old-shape.md.tmp" "$LROOT/items/old-shape.md"
new_repo "$WORK/live-four"
printf 'pln-todo: %s\n' "$LROOT" > "$WORK/live-four/CLAUDE.md"
refused "claiming a record that names no worktree" claim --project "$WORK/live-four" \
  --id old-shape --run 2026-08-27-elsewhere
said 'records no worktree' \
  "a holder that proves nothing either way was not distinguished from one whose tree is there"
said '--steal 2026-08-27-one' "the refusal did not name the way to take it anyway"
has "$LROOT/items/old-shape.md" 'claimed_by: 2026-08-27-one' \
  "a record naming no worktree was released as though its holder were proven gone"
ok "taking the older-shape record back with --steal" claim --project "$WORK/live-one" \
  --id old-shape --run 2026-08-27-fresh --steal 2026-08-27-one
said 'STOLEN_FROM=2026-08-27-one' "a record naming no worktree was not moved by --steal"

# `UNKNOWN` is pln's word for a write set nobody has established, and
# `pln-scheduler` reads it as a lease overlapping everything. Read as a literal
# path it contains nothing and nothing contains it, so it would be reported
# parallel-safe against the whole store — making the honest placeholder strictly
# more permissive than declaring nothing at all.
ok "filing an item whose write set is recorded as unknown" add --project "$WORK/live-one" "${PK[@]}" \
  --id writes-unknown --claim 'write set not established' --source s --touches 'UNKNOWN'
ok "checking an item whose write set is UNKNOWN" check --project "$WORK/live-one" \
  --id writes-unknown --against held-by-living
said 'CHECK=refused' "an UNKNOWN write set was reported parallel-safe"
said 'writes-unknown declares an unknown write set' \
  "an UNKNOWN write set was not reported as unknown"
ok "checking against an item whose write set is UNKNOWN" check --project "$WORK/live-one" \
  --id held-by-living --against writes-unknown
said 'CHECK=refused' "an item with an UNKNOWN write set did not refuse whoever compared against it"
said 'writes-unknown declares an unknown write set' \
  "an UNKNOWN write set was treated as a path that collides with nothing"
refused "claiming an item whose write set is UNKNOWN" claim --project "$WORK/live-one" \
  --id writes-unknown --run 2026-08-27-one
said '--touches' "the refusal did not name the way out"
ok "replacing the unknown write set on the claim" claim --project "$WORK/live-one" \
  --id writes-unknown --run 2026-08-27-one --touches 'api/known.ts'
said 'CLAIM=held' "declaring a real write set over UNKNOWN did not take the item"

# ─── staleness reports a gone holder off the days clock ───────────────────────
# Age is a guess about whether a run is still going; an absent worktree is an
# answer. A run working several trees at once accumulates these in hours, far
# inside any cutoff worth setting for the aged case.
SROOT="$WORK/stale-liveness-root"
new_repo "$WORK/stale-one"
printf 'pln-todo: %s\n' "$SROOT" > "$WORK/stale-one/CLAUDE.md"
new_repo "$WORK/stale-two"
printf 'pln-todo: %s\n' "$SROOT" > "$WORK/stale-two/CLAUDE.md"
ok "filing an item claimed today" add --project "$WORK/stale-one" "${PK[@]}" --id claimed-today \
  --claim 'claimed today from a tree that vanishes' --source s --touches 'api/today.ts'
ok "claiming it from the tree that vanishes" claim --project "$WORK/stale-two" --id claimed-today \
  --run 2026-08-27-vanishing
ok "reporting staleness while the holder is live" stale --project "$WORK/stale-one" --days 30
is STALE_COUNT 0 "a claim taken today by a live tree was reported stale"
rm -rf "$WORK/stale-two"
sbefore="$(cd "$SROOT" && find . -type f | sort | xargs shasum)"
ok "reporting staleness after the holder's tree is gone" stale --project "$WORK/stale-one" --days 30
said $'STALE\tclaimed-today\tclaim-holder-gone\t2026-08-27-vanishing\tclaimed today from a tree that vanishes' \
  "a claim whose worktree is gone was not reported, or not with its holder and claim"
is STALE_COUNT 1 "stale reported the wrong number of candidates for a gone holder"
safter="$(cd "$SROOT" && find . -type f | sort | xargs shasum)"
[ "$sbefore" = "$safter" ] || fail "stale wrote to the to-do list when it found a gone holder"

# ─── a refused claim leaves the record exactly as it found it ─────────────────
# The check and the record are taken under one lock so that a claim either
# happens or does not. The write set has to be declared before the check, because
# the check is what it is for — but a refusal that kept the declaration is
# neither of those two outcomes, and the run that wrote it walked away. The next
# run then compares against a write set nobody stands behind, and a narrower one
# than the item really writes under-declares for everyone after it.
RROOT="$WORK/rollback-root"
for tree in roll-one roll-two; do
  new_repo "$WORK/$tree"
  printf 'pln-todo: %s\n' "$RROOT" > "$WORK/$tree/CLAUDE.md"
done
ok "filing the item that will block" add --project "$WORK/roll-one" "${PK[@]}" --id roll-blocker \
  --claim 'holds the contested path' --source s --touches 'api/contested.ts'
ok "filing the item that will be refused" add --project "$WORK/roll-one" "${PK[@]}" --id roll-subject \
  --claim 'declares on the claim and is refused' --source s --touches 'api/own.ts' --holds 'own-lock'
ok "the other tree taking the blocker" claim --project "$WORK/roll-two" --id roll-blocker --run 2026-08-27-live
refused "declaring a colliding write set on a claim" claim --project "$WORK/roll-one" \
  --id roll-subject --run 2026-08-27-mine --touches 'api/contested.ts,api/extra.ts' --holds 'prod-deploy'
has "$RROOT/items/roll-subject.md" 'touches: [api/own.ts]' \
  "a refused claim kept the write set it declared on the way in"
has "$RROOT/items/roll-subject.md" 'holds: [own-lock]' \
  "a refused claim kept the holds it declared on the way in"
hasnt "$RROOT/items/roll-subject.md" 'claimed_by:' "a refused claim recorded a holder"
# The declaration is not lost when the claim succeeds — that is what it is for.
ok "declaring a clear write set on a claim" claim --project "$WORK/roll-one" --id roll-subject \
  --run 2026-08-27-mine --touches 'api/own.ts,api/second.ts'
has "$RROOT/items/roll-subject.md" 'touches: [api/own.ts, api/second.ts]' \
  "a successful claim did not keep the write set it declared"

# ─── a holder is three fields and is never readable as part of one ────────────
# `claimed_by`, `claimed_at` and `claimed_in` are written and cleared in one
# rewrite. Written one at a time there are windows in which a killed process
# leaves a record carrying part of a holder: unheld to every tool here, claimed
# to a person opening the file, and naming a date or a worktree for a run that
# does not hold it. Such a record has been seen in a live store. This covers what
# is observable — that the remnant is named rather than passed over, and that the
# helper can clear it.
ok "filing an item to leave a remnant on" add --project "$WORK/roll-one" "${PK[@]}" --id remnant \
  --claim 'carries part of a holder' --source s --touches 'api/remnant.ts'
ok "claiming it properly first" claim --project "$WORK/roll-one" --id remnant --run 2026-08-27-mine
has "$RROOT/items/remnant.md" 'claimed_by: 2026-08-27-mine' "the claim did not record a holder"
LC_ALL=C sed '/^claimed_by:/d' "$RROOT/items/remnant.md" > "$RROOT/items/remnant.md.tmp"
mv "$RROOT/items/remnant.md.tmp" "$RROOT/items/remnant.md"
has "$RROOT/items/remnant.md" 'claimed_at:' "the fixture did not leave a remnant behind"
ok "reporting a record carrying part of a holder" stale --project "$WORK/roll-one" --days 30
said $'STALE\tremnant\tholder-record-inconsistent\t-\tcarries part of a holder' \
  "a record carrying part of a holder was not reported"
ok "clearing a record that carries part of a holder" release --project "$WORK/roll-one" \
  --id remnant --run 2026-08-27-mine
is RELEASE cleared "a holder remnant was treated as nothing to do"
is RELEASE_REASON holder-record-inconsistent "clearing a remnant was attributed to something else"
hasnt "$RROOT/items/remnant.md" 'claimed_at:' "the remnant was reported and not cleared"
hasnt "$RROOT/items/remnant.md" 'claimed_in:' "the remnant's worktree line survived"
ok "the cleared record is freely claimable" claim --project "$WORK/roll-one" --id remnant \
  --run 2026-08-27-after
said 'CLAIM=held' "a record whose remnant was cleared could not be claimed"
# And a claim over a remnant writes a whole holder rather than inheriting half of
# one: the three fields go in together, so what was left cannot survive alongside.
ok "reporting staleness once the remnant is gone" stale --project "$WORK/roll-one" --days 30
didnt_say 'holder-record-inconsistent' "a fully claimed record was still reported inconsistent"

# ─── decide and proposed are different words for different situations ─────────
# `decide` is a run that cannot go on until the user answers. `proposed` is a
# run that found something the user has never seen. Both used to be `decide`,
# which is how a proposal came to read as a debt.
R="$WORK/decide-vs-proposed"
new_repo "$R"
ok "an empty list reports nothing waiting on the user" list --project "$R"
is DECIDE_OPEN 0 "an empty list did not report its open-decision count"

ok "filing a proposal" add --project "$R" "${PK[@]}" --id swept-up --status proposed \
  --claim 'a sweep found a ledger nothing reads' --source 'rule-surface sweep'
ok "filing a real blocker" add --project "$R" "${PK[@]}" --id really-stuck --status decide \
  --claim 'the run cannot pick which charge the refund clears' --source 'item 3'
ok "filing ordinary work" add --project "$R" "${PK[@]}" --id plain-work \
  --claim 'a test passes vacuously' --source s

ok "the list separates the two" list --project "$R"
is ITEM_COUNT 3 "three items were not filed"
is DECIDE_OPEN 1 "a proposal was counted as something waiting on the user"
said 'proposed · a sweep found a ledger nothing reads' \
  "a proposal did not render under its own status word"
said 'decide · the run cannot pick which charge the refund clears' \
  "a blocker did not render as a decision"

# No ceiling and no refusal: a count is a symptom, and bounding it would bound
# proposals, which are the thing there is no reason to lose.
for n in 1 2 3 4 5 6 7 8; do
  ok "filing proposal $n" add --project "$R" "${PK[@]}" --id "p$n" --claim "proposal $n" \
    --source sweep --status proposed
done
ok "many proposals are not an error" list --project "$R"
is ITEM_COUNT 11 "filing many proposals was refused or lost"
is DECIDE_OPEN 1 "proposals moved the count of things waiting on the user"

# "Not now" is an answer: the item leaves decide for the status its shape now
# has, and stops being rendered as a question.
ok "answering a blocker with not-now" mark --project "$R" --id really-stuck --status ready
ok "the answered item no longer waits on the user" list --project "$R"
is DECIDE_OPEN 0 "an answered decision was still counted as waiting"
said 'ready · the run cannot pick which charge the refund clears' \
  "the answered item did not take the status its shape now has"

# A completed decision is not an open one either.
ok "filing a second blocker" add --project "$R" "${PK[@]}" --id stuck-again --status decide \
  --claim 'still needs an answer' --source s
ok "two items, one waiting" list --project "$R"
is DECIDE_OPEN 1 "a newly filed blocker was not counted"
ok "marking it done" mark --project "$R" --id stuck-again --state '[x]'
ok "a completed decision stops waiting" list --project "$R"
is DECIDE_OPEN 0 "a completed decision was still counted as waiting"

# The closed set is still closed.
refused "filing an invented status" add --project "$R" "${PK[@]}" --id invented --status someday \
  --claim 'not a member of the set' --source s
said 'ready, blocked, decide, proposed or dropped' \
  "the status error did not name the whole closed set"
refused "marking an item to an invented status" mark --project "$R" --id plain-work --status someday

# ─── related: the live items that are one unit of work with this one ──────────
# A run that takes one piece of a split task and leaves the rest unread is the
# failure this answers, so every relation is checked from both ends, along with
# what must never count: a write set nobody established, a finished or dropped
# item, and the items the run is already taking.
R="$WORK/related"
new_repo "$R"
refused "related with no to-do list" related --project "$R" --id rel-subject
[ "$Q_RC" = 3 ] || fail "related with no to-do list exited $Q_RC, expected 3"
[ ! -e "$R/pln" ] || fail "related created a to-do list; it is a read"

# Filed in the order `add`'s near-duplicate refusal allows: an item that
# depends on, names or shares a write set with one already live is refused
# unless declared distinct, which would put `distinct` on every relation below.
# So the items pointing at the subject go in before it, the ones it points at
# after it, and the subject's write set is declared by `mark` once the
# overlapping items are filed.
ok "filing what depends on the subject" add --project "$R" "${PK[@]}" --id rel-needs --claim 'waits on it' \
  --source s --depends-on rel-subject
printf '%s\n' '## What to do' '' 'Same work as `rel-subject`, other half.' '' '## How to tell it worked' '' 'Its check passes.' > "$WORK/naming-body"
ok "filing what names the subject" add --project "$R" --id rel-namer --claim 'mentions it' \
  --source s --body "$WORK/naming-body"
ok "filing a dropped dependant" add --project "$R" "${PK[@]}" --id rel-dropped --claim 'given up' \
  --source s --depends-on rel-subject --status dropped
printf '%s\n' '## What to do' '' 'Finish what rel-names-me started, then hand off.' '' '## How to tell it worked' '' 'Its check passes.' > "$WORK/subject-body"
ok "filing the subject" add --project "$R" --id rel-subject --claim 'the subject' --source s \
  --group refunds --depends-on rel-dep --body "$WORK/subject-body"
ok "filing what the subject depends on" add --project "$R" "${PK[@]}" --id rel-dep --claim 'a prerequisite' --source s
ok "filing what the subject names" add --project "$R" "${PK[@]}" --id rel-names-me --claim 'named in the subject body' --source s
ok "filing a narrower write set" add --project "$R" "${PK[@]}" --id rel-inside --claim 'one file inside' \
  --source s --touches 'app/bookings/cancel.rb'
ok "filing a wider write set" add --project "$R" "${PK[@]}" --id rel-around --claim 'the whole lib tree' \
  --source s --touches 'lib/'
ok "declaring the subject's write set" mark --project "$R" --id rel-subject --touches 'app/bookings/,lib/one.rb'
ok "filing an unknown write set" add --project "$R" "${PK[@]}" --id rel-unknown --claim 'nobody looked' \
  --source s --touches 'UNKNOWN,app/bookings/'
ok "filing no write set" add --project "$R" "${PK[@]}" --id rel-undeclared --claim 'nothing declared' --source s
ok "filing a groupmate" add --project "$R" "${PK[@]}" --id rel-group --claim 'same area' --source s --group refunds
ok "filing a finished groupmate" add --project "$R" "${PK[@]}" --id rel-finished --claim 'done already' \
  --source s --group refunds --state '[x]'
ok "filing an id that only contains the subject's" add --project "$R" "${PK[@]}" --id rel-subject-two \
  --claim 'a longer id' --source s
ok "filing an unrelated item" add --project "$R" "${PK[@]}" --id rel-alone --claim 'nothing shared' \
  --source s --touches 'docs/' --distinct-from rel-subject
line_is "$R/pln/items/rel-alone.md" '- Distinct from: rel-subject' \
  "add --distinct-from did not write its declaration under ## Related"
ok "claiming the groupmate" claim --project "$R" --id rel-group --run other-run --touches 'docs/faq.md'

before="$(cd "$R/pln" && find . -type f | sort | xargs shasum)"
ok "listing what relates to the subject" related --project "$R" --id rel-subject
said $'RELATED\trel-dep\tdepends-on\t[ ]\tready\t-\ta prerequisite' "a dependency was not reported"
said $'RELATED\trel-needs\tdepended-on-by\t[ ]\tready\t-\twaits on it' "a dependant was not reported"
said $'RELATED\trel-names-me\tnames\t[ ]\tready\t-\tnamed in the subject body' \
  "an item the subject's body names was not reported"
said $'RELATED\trel-namer\tnamed-by\t[ ]\tready\t-\tmentions it' "an item whose body names the subject was not reported"
said $'RELATED\trel-inside\ttouches:app/bookings\t' "a narrower write set inside the subject's was not reported"
said $'RELATED\trel-around\ttouches:lib/one.rb\t' "a wider write set around the subject's was not reported"
said $'RELATED\trel-group\tgroup:refunds\t[ ]\tready\tother-run\tsame area' \
  "a groupmate was not reported with its holder"
# The line names the subject, so the relation is a naming one too; `distinct`
# is what tells a delegated run not to take it.
said $'RELATED\trel-alone\tnamed-by,distinct\t' "a Distinct from: declaration was not reported as distinct"
didnt_say $'\trel-unknown\t' "an UNKNOWN write set was reported as a shared path"
didnt_say $'\trel-undeclared\t' "an item with no write set was reported as a shared path"
didnt_say $'\trel-finished\t' "a finished item was reported"
didnt_say $'\trel-dropped\t' "a dropped item was reported"
didnt_say $'\trel-subject-two\t' "an id that only contains the subject's was reported as named"
didnt_say $'RELATED\trel-subject\t' "the subject was reported as related to itself"
is RELATED_COUNT 8 "related counted the wrong number of items"
is RELATED_SHOWN 8 "related did not show every item under the default limit"
is RELATED items "related with items did not say so"
# Ranked: dependency and naming, then a shared path, then group; by id within each.
appears_before "$WORK/out" $'\trel-alone\t' $'\trel-dep\t' "dependency-and-name items are not ordered by id"
appears_before "$WORK/out" $'\trel-dep\t' $'\trel-names-me\t' "dependency-and-name items are not ordered by id"
appears_before "$WORK/out" $'\trel-needs\t' $'\trel-around\t' "a name or dependency did not rank above a shared path"
appears_before "$WORK/out" $'\trel-around\t' $'\trel-inside\t' "shared-path items are not ordered by id"
appears_before "$WORK/out" $'\trel-inside\t' $'\trel-group\t' "a shared path did not rank above a group"
after="$(cd "$R/pln" && find . -type f | sort | xargs shasum)"
[ "$before" = "$after" ] || fail "related wrote to the to-do list; it reads and never writes"
[ ! -e "$R/pln/.lock" ] || fail "related left a lock behind"

ok "the other end of each relation" related --project "$R" --id rel-dep,rel-names-me,rel-alone
# rel-alone's own line names the subject, so it is `names` from that end.
said $'RELATED\trel-subject\tdepended-on-by,names,named-by,distinct\t' \
  "the subject was not reported from the other end of its dependency, its naming and its distinct line"
ok "a narrower write set sees the wider one" related --project "$R" --id rel-inside
said $'RELATED\trel-subject\ttouches:app/bookings/cancel.rb\t' "the containing write set was not reported"
didnt_say $'\trel-unknown\t' "an UNKNOWN write set was reported from the narrower side"

ok "two named items are both left out" related --project "$R" --id rel-subject,rel-dep
didnt_say $'RELATED\trel-dep\t' "a named item was reported as related to another named item"
is RELATED_COUNT 7 "naming two items did not drop the second from the candidates"

ok "a limit" related --project "$R" --id rel-subject --limit 2
is RELATED_COUNT 8 "a limit changed the count"
is RELATED_SHOWN 2 "a limit was not applied to what was shown"
[ "$(grep -c '^RELATED	' "$WORK/out")" = 2 ] || fail "a limit of 2 printed a different number of lines"
said $'RELATED\trel-alone\t' "a limit did not keep the top-ranked items"
said $'RELATED\trel-dep\t' "a limit did not keep the top-ranked items"

ok "an unrelated item" related --project "$R" --id rel-undeclared
is RELATED none "an unrelated item did not report RELATED=none"
is RELATED_COUNT 0 "an unrelated item counted something"

refused "an unknown id" related --project "$R" --id rel-subject,rel-nowhere
[ "$Q_RC" = 2 ] || fail "an unknown id exited $Q_RC, expected 2"
said 'no such to-do item: rel-nowhere' "an unknown id was not named"
refused "a limit that is not a number" related --project "$R" --id rel-subject --limit many
said 'limit must be a whole number' "a bad limit was not explained"

# ─── what a live item already covers goes in there, not beside it ────────────
# `add` asks of the item it is about to file the question `related` answers at
# pickup. A dependency on a live item, a body naming one, or a shared write set
# refuses it, naming both ways forward; `--distinct-from` naming every such item
# files it anyway and records the declaration. A shared group is an area label,
# so it is only noted.
R="$WORK/near"
new_repo "$R"
ok "filing the item others come near" add --project "$R" "${PK[@]}" --id near-base \
  --claim 'cancelled bookings release their dates' --source s --touches 'app/bookings/' --group refunds
nb_before="$(cd "$R/pln" && find . -type f | sort | xargs shasum)"

refused "filing an item that depends on a live one" add --project "$R" "${PK[@]}" --id near-dep \
  --claim 'the host-side half' --source s --depends-on near-base
[ "$Q_RC" = 3 ] || fail "a near-duplicate add exited $Q_RC, expected 3"
said $'NEAR\tnear-base\tdepends-on\tcancelled bookings release their dates' \
  "a dependency on a live item was not reported as NEAR with its claim"
said 'NEAR_COUNT=1' "the refusal did not count what it was near"
said 'mark --id <that id> --run <run> --add-sub-item' "the refusal did not name the sub-item way forward"
said '--distinct-from near-base' "the refusal did not name the distinct-from way forward with the ids to name"
[ ! -e "$R/pln/items/near-dep.md" ] || fail "a refused add wrote its detail file"

printf '%s\n' '## What to do' '' 'The other half of near-base.' '' '## How to tell it worked' '' 'Its check passes.' > "$WORK/near-body"
refused "filing an item whose body names a live one" add --project "$R" --id near-names \
  --claim 'names it' --source s --body "$WORK/near-body"
said $'NEAR\tnear-base\tnames\t' "a body naming a live item was not reported as NEAR"

refused "filing an item that shares a write set" add --project "$R" "${PK[@]}" --id near-touch \
  --claim 'same files' --source s --touches 'app/bookings/cancel.rb'
said $'NEAR\tnear-base\ttouches:app/bookings/cancel.rb\t' "a shared write set was not reported as NEAR"

nb_after="$(cd "$R/pln" && find . -type f | sort | xargs shasum)"
[ "$nb_before" = "$nb_after" ] || fail "a refused add changed the to-do list"
[ -z "$(find "$R/pln/items" -name '.pln-todo-*')" ] || fail "a refused add left its draft behind"
[ ! -e "$R/pln/.lock" ] || fail "a refused add left the lock behind"

# A group alone is noted and does not refuse; nor does a live item that names
# the new one, which is not the new item's own declaration.
ok "filing a groupmate" add --project "$R" "${PK[@]}" --id near-group --claim 'same area' --source s --group refunds
said 'NOTE=related to near-group, and not enough to refuse it: near-base (group:refunds)' \
  "a shared group was not noted"
didnt_say 'NEAR' "a shared group alone was reported as NEAR"

# The task packet's own headings are the same in every record, so they name
# nothing: a one-word id that one of them happens to contain — `first`, from
# "What has to be true first" — is not named by every item filed after it.
ok "filing a one-word id" add --project "$R" "${PK[@]}" --id first --claim 'the first follow-up' --source s
ok "filing a skeleton item after it" add --project "$R" "${PK[@]}" --id plain-later --claim 'the second follow-up' --source s
didnt_say 'NEAR' "a skeleton heading made an item near a one-word id"
ok "what the skeleton item relates to" related --project "$R" --id plain-later
didnt_say $'RELATED\tfirst\t' "a skeleton heading was read as naming a one-word id"
# Nor does prose: a one-word id is named only as its detail-file path, in
# backticks, or on a `Distinct from:` line. A hyphenated id still matches as a word.
printf '%s\n' '## What to do' '' 'Do the first step, then the rest.' '' '## How to tell it worked' '' 'Its check passes.' > "$WORK/prose-body"
ok "a body using a one-word id as a word" add --project "$R" --id prose-first --claim 'prose' \
  --source s --body "$WORK/prose-body"
didnt_say 'NEAR' "a one-word id used as an ordinary word made an item near it"
ok "what the prose item relates to" related --project "$R" --id first
didnt_say $'RELATED\tprose-first\t' "a body using a one-word id as a word was reported as naming it"
printf '%s\n' '## What to do' '' 'Finish what items/first.md left.' '' '## How to tell it worked' '' 'Its check passes.' > "$WORK/path-body"
refused "a body naming a one-word id by its path" add --project "$R" --id path-first --claim 'by path' \
  --source s --body "$WORK/path-body"
said $'NEAR\tfirst\tnames\t' "a body naming a one-word id by its detail-file path was not near it"
printf '%s\n' '## What to do' '' 'The rest of `first`.' '' '## How to tell it worked' '' 'Its check passes.' > "$WORK/tick-body"
refused "a body naming a one-word id in backticks" add --project "$R" --id tick-first --claim 'in backticks' \
  --source s --body "$WORK/tick-body"
said $'NEAR\tfirst\tnames\t' "a body naming a one-word id in backticks was not near it"
ok "a one-word id declared distinct" add --project "$R" --id path-first --claim 'by path' \
  --source s --body "$WORK/path-body" --distinct-from first
ok "what the declared item relates to" related --project "$R" --id first
said $'RELATED\tpath-first\tnamed-by,distinct\t' "a one-word id on a Distinct from: line was not reported"

# Declaring the item distinct files it, and the declaration lands under
# `## Related` — in the skeleton, at the end of a body's own section, and as a
# section of its own in a body that has none.
refused "a declaration that misses a NEAR id" add --project "$R" "${PK[@]}" --id near-two \
  --claim 'two neighbours' --source s --touches 'app/bookings/x.rb' --depends-on near-group \
  --distinct-from near-group
said $'NEAR\tnear-base\ttouches:app/bookings/x.rb' "an undeclared NEAR id was not reported"
didnt_say $'NEAR\tnear-group\t' "an id the filer declared distinct was still reported as NEAR"
said '--distinct-from near-group,near-base' "the refusal did not name every id the declaration must cover"
[ ! -e "$R/pln/items/near-two.md" ] || fail "an add whose declaration missed an id was filed"
ok "a declaration that covers every NEAR id" add --project "$R" "${PK[@]}" --id near-two \
  --claim 'two neighbours' --source s --touches 'app/bookings/x.rb' --depends-on near-group \
  --distinct-from 'near-group, near-base'
line_is "$R/pln/items/near-two.md" '- Distinct from: near-group, near-base' \
  "the skeleton did not carry the declaration"
appears_before "$R/pln/items/near-two.md" '- filed from: s' '- Distinct from:' \
  "the declaration did not land under ## Related"
appears_before "$R/pln/items/near-two.md" '- Distinct from:' '## Sub-items' \
  "the declaration landed outside ## Related"
ok "a declared item is reported as distinct" related --project "$R" --id near-two
said $'RELATED\tnear-base\tnames,distinct' "a declared item was not reported as distinct"

printf '%s\n' '## What to do' '' 'The other half of near-base.' '' '## How to tell it worked' '' 'Its check passes.' '' '## Related' '' '- see the incident' '' '## Sub-items' > "$WORK/near-body"
ok "a body with its own Related section" add --project "$R" --id near-names \
  --claim 'names it' --source s --body "$WORK/near-body" --distinct-from near-base
appears_before "$R/pln/items/near-names.md" '- see the incident' '- Distinct from: near-base' \
  "the declaration did not go at the end of the body's Related section"
appears_before "$R/pln/items/near-names.md" '- Distinct from: near-base' '## Sub-items' \
  "the declaration landed past the body's Related section"
printf '%s\n' '## What to do' '' 'Same files as near-base.' '' '## How to tell it worked' '' 'Its check passes.' > "$WORK/near-body"
ok "a body with no Related section" add --project "$R" --id near-bare \
  --claim 'bare body' --source s --body "$WORK/near-body" --distinct-from near-base
appears_before "$R/pln/items/near-bare.md" '## Related' '- Distinct from: near-base' \
  "a body with no Related section was not given one"
refused "a declaration naming something that is not an id" add --project "$R" "${PK[@]}" --id near-bad \
  --claim 'bad' --source s --distinct-from 'Near Base'
said 'distinct-from ids must be' "a malformed distinct-from id was not explained"

# ─── a sub-item is intake, and open work never reads as done ──────────────────
# One `mark` passes the holder check on a record another run holds: appending a
# `[ ]` sub-item, and nothing else. `[x]` cannot be set or archived while a
# sub-item is open, and an open one added to a `[x]` record makes it `[-]`.
R="$WORK/subitems"
new_repo "$R"
ok "filing an item another run will hold" add --project "$R" "${PK[@]}" --id held-work \
  --claim 'held elsewhere' --source s --touches 'app/held.rb'
ok "the other run taking it" claim --project "$R" --id held-work --run run-holder
ok "a sub-item from a run that does not hold it" mark --project "$R" --id held-work --run run-other \
  --add-sub-item 'the guest-side half'
line_is "$R/pln/items/held-work.md" '- [ ] the guest-side half' "an intake sub-item was not appended to a held record"
has "$R/pln/items/held-work.md" 'claimed_by: run-holder' "an intake sub-item moved the holder"
ok "a sub-item with no run at all" mark --project "$R" --id held-work --add-sub-item 'the host-side half'
held_before="$(shasum "$R/pln/items/held-work.md")"
refused "a state from a run that does not hold it" mark --project "$R" --id held-work --run run-other --state '[-]'
said 'HELD_BY=run-holder' "a state mark on a held record was not refused with its holder"
refused "a status from a run that does not hold it" mark --project "$R" --id held-work --run run-other --status blocked
said 'HELD_BY=run-holder' "a status mark on a held record was not refused with its holder"
refused "a finished sub-item from a run that does not hold it" mark --project "$R" --id held-work \
  --run run-other --add-sub-item 'claimed done' --sub-item-state '[x]'
said 'HELD_BY=run-holder' "a finished sub-item on a held record was not refused"
refused "a partly-done sub-item from a run that does not hold it" mark --project "$R" --id held-work \
  --run run-other --add-sub-item 'claimed partly' --sub-item-state '[-]'
refused "a sub-item carrying a field change" mark --project "$R" --id held-work \
  --run run-other --add-sub-item 'and a flag' --urgent true
[ "$held_before" = "$(shasum "$R/pln/items/held-work.md")" ] || fail "a refused mark changed a held record"

refused "the holder marking it done with a sub-item open" mark --project "$R" --id held-work \
  --run run-holder --state '[x]'
said 'OPEN_SUB_ITEM=- [ ] the guest-side half' "the refusal did not name the open sub-items"
said 'OPEN_SUB_ITEM=- [ ] the host-side half' "the refusal did not name every open sub-item"
said 'not [x]' "the refusal did not say why"
[ "$held_before" = "$(shasum "$R/pln/items/held-work.md")" ] || fail "a refused [x] changed the record"
refused "done in the same call that adds an open sub-item" mark --project "$R" --id held-work \
  --run run-holder --state '[x]' --add-sub-item 'one more'
said 'OPEN_SUB_ITEM=- [ ] one more' "the sub-item being added was not counted as open"
sed -i.bak 's/^- \[ \] the guest-side half$/- [x] the guest-side half/; s/^- \[ \] the host-side half$/- [x] the host-side half/' \
  "$R/pln/items/held-work.md" && rm -f "$R/pln/items/held-work.md.bak"
ok "the holder marking it done once every sub-item is" mark --project "$R" --id held-work \
  --run run-holder --state '[x]' --add-sub-item 'the receipt' --sub-item-state '[x]'
has "$R/pln/items/held-work.md" 'state: "[x]"' "an item with every sub-item done was not marked [x]"

ok "an open sub-item added to a done record" mark --project "$R" --id held-work --run run-other \
  --add-sub-item 'the refund email'
has "$R/pln/items/held-work.md" 'state: "[-]"' "an open sub-item left the record reading [x]"
said 'NOTE=held-work was [x]; the open sub-item added to it makes it [-]' "the reopening was not reported"
line_is "$R/pln/items/held-work.md" '- [ ] the refund email' "the reopening sub-item was not appended"

ok "filing an item to archive" add --project "$R" "${PK[@]}" --id to-archive --claim 'archive me' --source s
ok "a done item" mark --project "$R" --id to-archive --state '[x]'
# A hand edit is the one way a done record gains an open line; the archive is
# the last place it is caught.
printf '%s\n' '- [ ] the part nobody did' >> "$R/pln/items/to-archive.md"
refused "archiving as completed with a sub-item open" archive --project "$R" --id to-archive \
  --disposition completed --evidence 'commit abc'
said 'OPEN_SUB_ITEM=- [ ] the part nobody did' "the archive refusal did not name the open sub-item"
[ -f "$R/pln/items/to-archive.md" ] || fail "a refused archive moved the record"
[ ! -e "$R/pln/.lock" ] || fail "a refused archive left the lock behind"
ok "archiving it as dropped is not a completion" archive --project "$R" --id to-archive \
  --disposition dropped --evidence 'the user dropped it'

# ─── the ticket tracker ───────────────────────────────────────────────────────
# pln never talks to a tracker, so what is under test is the bookkeeping an agent
# syncs from: nothing is recorded until the team declares a tracker, an item filed
# after that is enrolled and one filed before it is not, every lifecycle move is
# derived from the record and reported until the agent records it, and one
# person's opt-out stops it for them alone.
pending_ids() { sed -n 's/^PENDING	\([^	]*\)	.*/\1/p' "$WORK/out" | paste -sd, -; }
pending_line() { grep "^PENDING	$1	" "$WORK/out" | cut -f3-6; }

R="$WORK/tracked"
new_repo "$R"
ok "init with no tracker declared" init --project "$R"
is TRACKER none "an undeclared tracker was reported as something"
is TRACKER_QUESTION owed "the tracker question was not owed on a fresh list"
hasnt "$WORK/out" 'TRACKER_PENDING=' "pending moves were reported with no tracker declared"
ok "filing before any tracker is declared" add --project "$R" "${PK[@]}" --id before-sync \
  --claim 'filed before sync was on' --source s
hasnt "$R/pln/items/before-sync.md" 'tracker_synced' "an item filed with no tracker was enrolled"

ok "declining the tracker question" init --project "$R" --tracker-offered
is TRACKER_QUESTION answered "a declined tracker question was not recorded"
has "$R/pln/TO-DO.md" 'tracker-offered: 2026-08-27' "the decline was not written to the header"

printf '# Project\n\n## Ticket tracker\n\npln-tracker: trello\n- backlog: Backlog (b1)\n' > "$R/CLAUDE.md"
ok "init once a tracker is declared" init --project "$R"
is TRACKER trello "the declared tracker was not reported"
is TRACKER_QUESTION declared "a declared tracker still reported its question as open"
is TRACKER_PENDING 0 "a list with nothing enrolled reported pending moves"

ok "filing an urgent item under sync" add --project "$R" "${PK[@]}" --id sync-a --urgent \
  --claim 'first synced item' --source s
has "$R/pln/items/sync-a.md" 'tracker_synced: none' "an item filed under sync was not enrolled"
is TRACKER_PENDING 1 "a newly filed item was not reported as owed"
has "$WORK/out" 'TRACKER_NEXT=' "an owed move did not say what to do next"
ok "filing a second item" add --project "$R" "${PK[@]}" --id sync-b --claim 'second synced item' --source s
is TRACKER_PENDING 2 "two new items were not both owed"

ok "listing the owed moves" tracker --project "$R"
[ "$(pending_ids)" = 'sync-a,sync-b' ] || fail "the owed moves were not the enrolled items ($(pending_ids))"
[ "$(pending_line sync-a)" = "-	none	backlog	set" ] || fail "a new urgent item was not owed a card with urgency ($(pending_line sync-a))"
[ "$(pending_line sync-b)" = "-	none	backlog	-" ] || fail "a new item was not owed a backlog card ($(pending_line sync-b))"
said 'first synced item' "the owed move did not carry the item's claim"

ok "recording a created card" tracker --project "$R" --id sync-a --synced backlog --ref card-a --urgent true
is TRACKER_PENDING 1 "a recorded move was still owed"
ok "recording the second card" tracker --project "$R" --id sync-b --synced backlog --ref card-b
is TRACKER_PENDING 0 "moves were owed after every card was recorded"

ok "claiming a synced item" claim --project "$R" --id sync-a --run run-t --touches src/a
is TRACKER_PENDING 1 "a claim did not owe a move to in progress"
ok "listing after the claim" tracker --project "$R"
[ "$(pending_line sync-a)" = "card-a	backlog	in-progress	-" ] || fail "the claim's move was wrong ($(pending_line sync-a))"
ok "recording the move" tracker --project "$R" --id sync-a --synced in-progress

ok "releasing the claim" release --project "$R" --id sync-a --run run-t --not-now 'the user: later'
is TRACKER_PENDING 1 "a released claim did not owe the card back to the backlog"
ok "claiming it again" claim --project "$R" --id sync-a --run run-t --touches src/a
is TRACKER_PENDING 0 "a re-claim before the move was made still owed one"

ok "clearing urgency" mark --project "$R" --id sync-a --run run-t --urgent false
is TRACKER_PENDING 1 "a cleared urgency was not owed to the card"
ok "listing the urgency change" tracker --project "$R"
[ "$(pending_line sync-a)" = "card-a	in-progress	in-progress	clear" ] || fail "an urgency change was not reported alone ($(pending_line sync-a))"
ok "recording the urgency change" tracker --project "$R" --id sync-a --synced in-progress --urgent false

ok "finishing the item" mark --project "$R" --id sync-a --run run-t --state '[x]'
is TRACKER_PENDING 1 "a finished item was not owed to done"
ok "archiving it" archive --project "$R" --id sync-a --disposition completed --evidence 'commit abc'
is TRACKER_PENDING 1 "archiving lost the owed move to done"
ok "listing after the archive" tracker --project "$R"
[ "$(pending_line sync-a)" = "card-a	in-progress	done	-" ] || fail "an archived completion was not owed to done ($(pending_line sync-a))"
ok "recording an archived record" tracker --project "$R" --id sync-a --synced done
has "$R/pln/archive/2026-08/sync-a.md" 'tracker_synced: done' "the archived record was not updated"
is TRACKER_PENDING 0 "an archived record's move was still owed"

ok "dropping the second item" archive --project "$R" --id sync-b --disposition dropped --evidence 'user said no'
ok "listing after the drop" tracker --project "$R"
[ "$(pending_line sync-b)" = "card-b	backlog	closed	-" ] || fail "a dropped item was not owed a close ($(pending_line sync-b))"
ok "recording the close" tracker --project "$R" --id sync-b --synced closed

ok "filing an urgent item that ships before sync" add --project "$R" "${PK[@]}" --id urgent-shipped --urgent \
  --claim 'urgent work finished before its card existed' --source s
ok "finishing it" mark --project "$R" --id urgent-shipped --state '[x]'
ok "archiving it" archive --project "$R" --id urgent-shipped --disposition completed --evidence 'shipped'
ok "listing the archived urgent item" tracker --project "$R"
[ "$(pending_line urgent-shipped)" = "-	none	done	-" ] || fail "an archived item was owed urgency ($(pending_line urgent-shipped))"
ok "recording its card without a label" tracker --project "$R" --id urgent-shipped --synced done --ref card-u
is TRACKER_PENDING 0 "an archived urgent item stayed pending over a label it does not need"

ok "filing an item that is dropped before it is synced" add --project "$R" "${PK[@]}" --id never-carded \
  --claim 'dropped before any card' --source s
ok "dropping it" archive --project "$R" --id never-carded --disposition dropped --evidence 'no'
is TRACKER_PENDING 0 "an item with no card was owed a close"

ok "the unenrolled item is still not synced" tracker --project "$R"
didnt_say 'before-sync' "an item filed before sync was on was pushed without a backfill"
ok "enrolling it by hand, as a backfill does" tracker --project "$R" --id before-sync --synced backlog --ref card-old
has "$R/pln/items/before-sync.md" 'tracker_ref: card-old' "a backfilled record did not keep its card"

refused "recording an invented status" tracker --project "$R" --id before-sync --synced shipped
said 'backlog, in-progress, done or closed' "the status error did not name the closed set"
refused "recording an item that does not exist" tracker --project "$R" --id no-such --synced backlog
ok "the guide prints without a to-do list" tracker --guide
said 'TRACKER_QUESTION=owed' "the guide does not cover setup"
said 'pln-todo tracker --id ID --synced' "the guide does not say how to record a move"
said 'add --tracker-ref CARD' "the guide does not say how a run takes over an existing card"

# A run that takes no to-do item files one for itself; when its request came
# from a card the team already has, the item is enrolled on that card, so the
# sync moves it rather than making a second one.
ok "filing a run's own item on an existing card" add --project "$R" "${PK[@]}" --id run-owned \
  --claim 'work that began as a ticket' --source 'ticket T-1' --touches src/r --tracker-ref T-1
has "$R/pln/items/run-owned.md" 'tracker_ref: T-1' "the existing card was not recorded"
has "$R/pln/items/run-owned.md" 'tracker_synced: unknown' "a card of unknown status was recorded as synced somewhere"
ok "claiming it before syncing" claim --project "$R" --id run-owned --run run-r
ok "listing its move" tracker --project "$R"
[ "$(pending_line run-owned)" = "T-1	unknown	in-progress	-" ] || fail "an existing card was not owed a move to in progress ($(pending_line run-owned))"
refused "filing a second item on the same card" add --project "$R" "${PK[@]}" --id run-owned-again \
  --claim 'the same ticket again' --source 'ticket T-1' --tracker-ref T-1
is TRACKED_BY run-owned "the refusal did not name the item that already has the card"
[ ! -e "$R/pln/items/run-owned-again.md" ] || fail "a refused filing still wrote its record"
refused "a card id with a space" add --project "$R" "${PK[@]}" --id spaced-ref \
  --claim 'spaced' --source s --tracker-ref 'T 2'
said 'with no spaces' "a card id with a space was refused for some other reason"
ok "recording the move" tracker --project "$R" --id run-owned --synced in-progress

# One person's opt-out, in their own pln config, never in the shared file.
export PLN_STATE_DIR="$WORK/state"
mkdir -p "$PLN_STATE_DIR"
printf 'tracker_sync: off\n' > "$PLN_STATE_DIR/config.yaml"
ok "filing with sync turned off personally" add --project "$R" "${PK[@]}" --id opted-out \
  --claim 'filed by someone who opted out' --source s
is TRACKER off "a personal opt-out did not turn the tracker off"
said 'tracker_sync off' "the opt-out was not reported"
hasnt "$R/pln/items/opted-out.md" 'tracker_synced' "an opted-out filing was enrolled"
hasnt "$WORK/out" 'TRACKER_PENDING=' "an opted-out call reported pending moves"
refused "enrolling a card with sync turned off personally" add --project "$R" "${PK[@]}" --id opted-out-card \
  --claim 'opted out, with a card' --source s --tracker-ref T-9
said 'TRACKER is off' "the refusal did not say sync is off"
unset PLN_STATE_DIR

printf 'pln-tracker: off\n' > "$R/CLAUDE.md"
ok "init with the tracker declared off" init --project "$R"
is TRACKER off "a tracker declared off was reported on"
is TRACKER_QUESTION declared "a tracker declared off left the question open"

# ─── a claim's forecast is replaced by what landed ────────────────────────────
R="$WORK/landed"
new_repo "$R"
ok "init for the landed-write-set tests" init --project "$R"
B="$(git -C "$R" rev-parse HEAD)"
ok "filing a wide forecast" add --project "$R" "${PK[@]}" --id forecast --claim forecast --source s \
  --touches 'app/,spec/services/'
ok "claiming the wide forecast" claim --project "$R" --id forecast --run run-a
ok "filing a neighbor in the forecast's directory" add --project "$R" "${PK[@]}" --id neighbor --claim neighbor \
  --source s --touches 'spec/services/billing_spec.rb' --distinct-from forecast
ok "checking the neighbor before anything landed" check --project "$R" --id neighbor --run run-b
said 'CHECK=refused' "the wide forecast did not refuse its neighbor before the narrowing"

# Nothing committed yet: an empty answer would read as an unknown write set and
# collide with everything, so the forecast stands and the rest of the mark lands.
cp "$R/pln/items/forecast.md" "$WORK/forecast.before"
ok "marking from an empty diff" mark --project "$R" --id forecast --run run-a --state '[-]' --touches-from-diff "$B"
is TOUCHES_FROM_DIFF empty "an empty diff was not reported"
has "$R/pln/items/forecast.md" 'touches: [app/, spec/services/]' "an empty diff erased the forecast"
has "$R/pln/items/forecast.md" 'state: "[-]"' "an empty diff dropped the rest of the mark"

mkdir -p "$R/app" "$R/spec/services" "$R/spec/evals"
printf 'x\n' > "$R/app/one.rb"
printf 'x\n' > "$R/app/gone.rb"
printf 'x\n' > "$R/spec/services/one_spec.rb"
git -C "$R" add app spec
git -C "$R" commit -qm 'seed'
B="$(git -C "$R" rev-parse HEAD)"
ok "marking before this base's work" mark --project "$R" --id forecast --run run-a --touches 'app/,spec/services/'
printf 'y\n' > "$R/app/one.rb"
printf 'y\n' > "$R/spec/services/one_spec.rb"
printf 'y\n' > "$R/spec/evals/helper.rb"
git -C "$R" mv app/gone.rb app/moved.rb
printf 'uncommitted\n' > "$R/app/uncommitted.rb"
git -C "$R" add app/one.rb app/moved.rb spec
git -C "$R" commit -qm 'work'

cp "$R/pln/items/forecast.md" "$WORK/forecast.before"
refused "marking from a diff under another run's name" mark --project "$R" --id forecast --run run-b --touches-from-diff "$B"
[ "$Q_RC" = 3 ] || fail "a foreign run's --touches-from-diff exited $Q_RC, not 3"
cmp -s "$R/pln/items/forecast.md" "$WORK/forecast.before" || fail "a refused --touches-from-diff changed the record"
refused "marking from something that is not a commit" mark --project "$R" --id forecast --run run-a --touches-from-diff no-such-ref
[ "$Q_RC" = 2 ] || fail "a bad base exited $Q_RC, not 2"
said 'no-such-ref is not a commit' "a bad base was not named"
refused "both write-set flags at once" mark --project "$R" --id forecast --run run-a --touches x --touches-from-diff "$B"
[ "$Q_RC" = 2 ] || fail "two write-set flags exited $Q_RC, not 2"
cmp -s "$R/pln/items/forecast.md" "$WORK/forecast.before" || fail "a failed --touches-from-diff changed the record"

ok "marking from the diff" mark --project "$R" --id forecast --run run-a --touches-from-diff "$B"
is TOUCHES_FROM_DIFF replaced "the diff was not reported as replacing the forecast"
is TOUCHES_COUNT 5 "the wrong number of paths landed"
has "$R/pln/items/forecast.md" \
  'touches: [app/gone.rb, app/moved.rb, app/one.rb, spec/evals/helper.rb, spec/services/one_spec.rb]' \
  "touches is not exactly what the commits changed, rename sides and undeclared write included"
hasnt "$R/pln/items/forecast.md" 'uncommitted.rb' "uncommitted work reached the write set"
has "$R/pln/items/forecast.md" 'claimed_by: run-a' "narrowing the write set dropped the holder"
ok "claiming the neighbor once the forecast is narrowed" claim --project "$R" --id neighbor --run run-b
is CLAIM held "the neighbor was still refused on a path nothing changed"

ok "filing an item that writes a landed path" add --project "$R" "${PK[@]}" --id real-overlap --claim real-overlap \
  --source s --touches 'app/one.rb' --distinct-from forecast
ok "checking against a path that really landed" check --project "$R" --id real-overlap --run run-b
said $'COLLISION\tforecast\tpath\tapp/one.rb' "a path that really landed stopped colliding"

# A base the branch has been rebased over: only the branch's own paths count.
git -C "$R" checkout -q -b upstream "$B"
printf 'z\n' > "$R/upstream.txt"
git -C "$R" add upstream.txt
git -C "$R" commit -qm 'upstream'
git -C "$R" checkout -q -
ok "marking from a base that moved on" mark --project "$R" --id forecast --run run-a --touches-from-diff upstream
is TOUCHES_FROM_DIFF replaced "a moved base did not replace the forecast"
hasnt "$R/pln/items/forecast.md" 'upstream.txt' "a moved base counted the upstream's files"

# A name the CSV list cannot hold leaves the declaration standing.
printf 'x\n' > "$R/a,b.txt"
git -C "$R" add 'a,b.txt'
git -C "$R" commit -qm 'comma'
cp "$R/pln/items/forecast.md" "$WORK/forecast.before"
ok "marking from a diff holding a comma" mark --project "$R" --id forecast --run run-a --touches-from-diff "$B"
is TOUCHES_FROM_DIFF unrepresentable "a comma in a path was not reported"
cmp -s "$R/pln/items/forecast.md" "$WORK/forecast.before" || fail "an unrepresentable diff changed the write set"

N="$WORK/landed-no-git"
mkdir -p "$N"
ok "init outside git" init --project "$N"
ok "filing outside git" add --project "$N" "${PK[@]}" --id plain --claim plain --source s
refused "marking from a diff outside git" mark --project "$N" --id plain --touches-from-diff HEAD
[ "$Q_RC" = 2 ] || fail "--touches-from-diff outside git exited $Q_RC, not 2"
said 'needs a git work tree' "the failure outside git did not say why"

# ─── a claim already held is not decided again ────────────────────────────────
# Narrowing can add a path another holder has, and each holder's re-claim must not
# then be refused on account of the other while both still hold.
QROOT="$WORK/own-hold-root"
for tree in own-a own-b; do
  new_repo "$WORK/$tree"
  printf 'pln-todo: %s\n' "$QROOT" > "$WORK/$tree/CLAUDE.md"
done
OA="$WORK/own-a"; OB="$WORK/own-b"
BA="$(git -C "$OA" rev-parse HEAD)"
ok "filing A's item" add --project "$OA" "${PK[@]}" --id own-item-a --claim a --source s --touches 'lib/a.rb'
ok "filing B's item" add --project "$OB" "${PK[@]}" --id own-item-b --claim b --source s --touches 'app/b.rb'
ok "A claims" claim --project "$OA" --id own-item-a --run run-a
ok "B claims" claim --project "$OB" --id own-item-b --run run-b
mkdir -p "$OA/app"
printf 'x\n' > "$OA/app/b.rb"
git -C "$OA" add app/b.rb
git -C "$OA" commit -qm 'writes what B declared'
ok "A narrows onto B's path" mark --project "$OA" --id own-item-a --run run-a --touches-from-diff "$BA"
has "$QROOT/items/own-item-a.md" 'touches: [app/b.rb]' "the narrowing did not add the undeclared path"

ok "B asking about its own held item" check --project "$OB" --id own-item-b --run run-b
is CHECK own-hold "check --run disagreed with claim --run about a held item"
ok "B re-claiming what it holds" claim --project "$OB" --id own-item-b --run run-b
is CHECK own-hold "a holder's re-claim was decided again"
is CLAIM held "a holder's re-claim was refused"
didnt_say 'COLLISION' "a holder's re-claim printed a collision"
ok "A re-claiming what it holds" claim --project "$OA" --id own-item-a --run run-a
is CLAIM held "the other holder's re-claim was refused"
ok "B restating the write set it holds" claim --project "$OB" --id own-item-b --run run-b --touches 'app/b.rb'
is CHECK own-hold "restating a held write set was treated as a new declaration"

cp "$QROOT/items/own-item-b.md" "$WORK/own-b.before"
refused "B declaring a different write set onto A's path" claim --project "$OB" --id own-item-b --run run-b \
  --touches 'app/b.rb,app/c.rb,app/'
said $'COLLISION\town-item-a\tpath' "a new declaration on a held item was not checked"
cmp -s "$QROOT/items/own-item-b.md" "$WORK/own-b.before" || fail "a refused new declaration changed the held record"
refused "B naming --against" claim --project "$OB" --id own-item-b --run run-b --against own-item-a
said 'CLAIM=refused' "--against was not honored verbatim on a held item"
ok "B asking through --against" check --project "$OB" --id own-item-b --run run-b --against own-item-a
said 'CHECK=refused' "check --against was not honored verbatim on a held item"
ok "asking without naming a run" check --project "$OB" --id own-item-b
said 'CHECK=refused' "check without --run stopped reporting the overlap"

ok "filing a third run's item" add --project "$OA" "${PK[@]}" --id own-item-c --claim c --source s \
  --touches 'app/b.rb' --distinct-from own-item-a,own-item-b
refused "a third run claiming a path both hold" claim --project "$OA" --id own-item-c --run run-c
said $'COLLISION\town-item-a\tpath\tapp/b.rb' "a third run was not refused on a held path"
refused "the same run string from another worktree" claim --project "$OA" --id own-item-b --run run-b
said 'CLAIM=refused' "a run string from another worktree counted as the holder"

ok "clearing a held item's write set" mark --project "$OB" --id own-item-b --run run-b --touches ''
refused "re-claiming a held item whose write set is empty" claim --project "$OB" --id own-item-b --run run-b
said 'own-item-b declares no touches' "an empty write set was excused by holding the item"
ok "marking a held item's write set unknown" mark --project "$OB" --id own-item-b --run run-b --touches 'UNKNOWN'
refused "re-claiming a held item whose write set is unknown" claim --project "$OB" --id own-item-b --run run-b
said 'own-item-b declares an unknown write set' "an unknown write set was excused by holding the item"

# ─── a path every change writes is the repository's to declare ────────────────
R="$WORK/shared"
new_repo "$R"
ok "init for the shared-path tests" init --project "$R"
mks() { ok "filing $1" add --project "$R" "${PK[@]}" --id "$1" --claim "$1" --source s "${@:2}"; }
mks bump-a --touches 'VERSION,app/a.rb'
refused "filing a second item on the version file with nothing declared" add --project "$R" "${PK[@]}" \
  --id bump-b --claim bump-b --source s --touches 'VERSION,app/b.rb'
said $'NEAR\tbump-a\ttouches:VERSION' "an undeclared version file was not a relation"
mks bump-b --touches 'VERSION,app/b.rb' --distinct-from bump-a
ok "checking two bumps with nothing declared" check --project "$R" --id bump-b --against bump-a
said $'COLLISION\tbump-a\tpath\tVERSION' "with nothing declared a version file stopped colliding"

printf '# Project\n\npln-shared-paths: VERSION, `docs/CHANGELOG.md`, ./changes/\n' > "$R/CLAUDE.md"
ok "checking two bumps once declared" check --project "$R" --id bump-b --against bump-a
said 'CHECK=clear' "a declared path still refused"
said $'SHARED\tbump-a\tpath\tVERSION' "a passed-over overlap was not printed"
didnt_say 'COLLISION' "a declared path still printed a collision"
ok "claiming on a declared path" claim --project "$R" --id bump-a --run run-a
ok "claiming the other bump beside it" claim --project "$R" --id bump-b --run run-b
is CLAIM held "a declared path refused a claim"
ok "asking what the bumps are related to" related --project "$R" --id bump-a
didnt_say $'\tbump-b\ttouches:' "a declared path still counted as a relation"
mks bump-c --touches 'VERSION,app/c.rb'
said 'INDEX_LINE=' "a declared path alone refused an add as near"

# Only the declared path is passed over, and a holder's directory still claims
# everything else beneath it.
mks whole-docs --touches 'docs/' --distinct-from bump-c
mks log-only --touches 'docs/CHANGELOG.md'
mks guide --touches 'docs/guide.md' --distinct-from whole-docs
ok "a declared file under a holder's directory" check --project "$R" --id log-only --against whole-docs
said 'CHECK=clear' "a declared file under a directory was refused"
ok "another file under a holder's directory" check --project "$R" --id guide --against whole-docs
said $'COLLISION\twhole-docs\tpath\tdocs/guide.md' "a declaration opened the rest of the directory"
mks fragment-a --touches 'changes/one.md'
mks fragment-b --touches 'changes/one.md'
ok "beneath a declared directory" check --project "$R" --id fragment-b --against fragment-a
said 'CHECK=clear' "a path beneath a declared directory was refused"

# Holds name resources, not paths, and a declaration says nothing about them.
mks slot-a --touches 'VERSION' --holds 'VERSION'
mks slot-b --touches 'VERSION' --holds 'VERSION'
ok "a shared resource token" check --project "$R" --id slot-b --against slot-a
said $'COLLISION\tslot-a\tresource\tVERSION' "a shared-paths line released a holds token"

rm "$R/CLAUDE.md"
printf -- '- pln-shared-paths: app/a.rb\n' > "$R/AGENTS.md"
mks agents-a --touches 'app/a.rb' --distinct-from bump-a
ok "a declaration in AGENTS.md" check --project "$R" --id agents-a --against bump-a
said $'SHARED\tbump-a\tpath\tapp/a.rb' "a declaration in AGENTS.md was not read"

# ─── required deployment steps ────────────────────────────────────────────────
# A step only a person can take after a PR merges is filed as a deploy-step with
# its PR. It renders first, under its own heading with the PR on the line; no run
# can claim it; and `deploy-steps` surfaces it only once `gh` says the PR merged.
# `gh` is a fake on PATH, answering by the PR number at the end of the URL.
R="$WORK/deploy"
new_repo "$R"
ok "init for deploy steps" init --project "$R"
ok "no deploy steps" deploy-steps --project "$R"
is DEPLOY_STEPS 0 "an empty list reported deploy steps"
is DUE 0 "an empty list reported a due step"
refused "a deploy step with no PR" add --project "$R" --id pr7-1-x --claim 'x' --source t "${PK[@]}" --kind deploy-step
said 'needs --pr' "a deploy step with no PR was not refused for it"
refused "a PR on ordinary work" add --project "$R" --id plain-pr --claim 'x' --source t "${PK[@]}" --pr https://example.test/pull/7
refused "an unknown kind" add --project "$R" --id odd-kind --claim 'x' --source t "${PK[@]}" --kind chore --pr https://example.test/pull/7
[ ! -e "$R/pln/items/pr7-1-x.md" ] && [ ! -e "$R/pln/items/plain-pr.md" ] && [ ! -e "$R/pln/items/odd-kind.md" ] \
  || fail "a refused deploy-step add wrote a record"
ok "a deploy step, second in order" add --project "$R" --id pr7-2-prod --claim 'run the backfill in the production console' \
  --source 'PR 7 close' "${PK[@]}" --kind deploy-step --pr https://example.test/pull/7
ok "a deploy step, first in order" add --project "$R" --id pr7-1-stage --claim 'run the backfill in the stage console' \
  --source 'PR 7 close' "${PK[@]}" --kind deploy-step --pr https://example.test/pull/7
ok "a deploy step on an open PR" add --project "$R" --id pr8-1-apply --claim 'apply the infrastructure change' \
  --source 'PR 8 close' "${PK[@]}" --kind deploy-step --pr https://example.test/pull/8
ok "an urgent ordinary item" add --project "$R" --id hot-thing --claim 'something on fire' --source t "${PK[@]}" --urgent
has "$R/pln/items/pr7-1-stage.md" 'kind: deploy-step' "a deploy step's record does not carry its kind"
has "$R/pln/items/pr7-1-stage.md" 'pr: https://example.test/pull/7' "a deploy step's record does not carry its PR"
hasnt "$R/pln/items/hot-thing.md" 'kind:' "ordinary work gained a kind field"
ok "list with deploy steps" list --project "$R"
is DEPLOY_STEPS_OPEN 3 "list did not count the open deploy steps"
index_payload "$WORK/out" "$WORK/deploy-index"
line_is "$WORK/deploy-index" '## Required deployment steps' "deploy steps have no section of their own"
line_is "$WORK/deploy-index" '- [ ] ready · run the backfill in the stage console · https://example.test/pull/7 → `items/pr7-1-stage.md`' \
  "a deploy step's line does not end with its PR"
appears_before "$WORK/deploy-index" '## Required deployment steps' '## Urgent' "deploy steps do not render above Urgent"
appears_before "$WORK/deploy-index" 'pr7-1-stage' 'pr7-2-prod' "a PR's deploy steps are not in id order"
appears_before "$WORK/deploy-index" 'pr7-2-prod' 'pr8-1-apply' "deploy steps are not grouped PR by PR"
[ "$(grep -c 'pr7-1-stage' "$WORK/deploy-index")" = 1 ] || fail "a deploy step appears more than once"
refused "claiming a deploy step" claim --project "$R" --id pr7-1-stage --run r1
said 'CLAIM=refused' "a deploy step could be claimed"
hasnt "$R/pln/items/pr7-1-stage.md" 'claimed_by:' "a refused claim on a deploy step wrote a holder"

# No gh on PATH: every step is unknown and none is due.
NOGH="$WORK/nogh-bin"; mkdir -p "$NOGH"
for t in bash awk sed grep sort cut paste mktemp mkdir mv rm cp cat date git dirname head tr wc printf env basename readlink stat find ls touch ln uname id; do
  p="$(command -v "$t" 2>/dev/null)" && ln -sf "$p" "$NOGH/$t"
done
set +e
PATH="$NOGH" "$TODO" deploy-steps --project "$R" >"$WORK/out" 2>"$WORK/err"; rc=$?
set -e
[ "$rc" = 0 ] || fail "deploy-steps with no gh exited $rc: $(cat "$WORK/err")"
is DUE 0 "a step was due with no gh to say its PR merged"
is UNKNOWN 3 "steps with no gh were not reported unknown"
hasnt "$WORK/out" 'GUIDE_BEGIN' "the procedure printed with nothing due"

FAKE="$WORK/fake-gh"; mkdir -p "$FAKE"
cat > "$FAKE/gh" <<'GHEOF'
#!/usr/bin/env bash
echo "$*" >> "${FAKE_GH_LOG:-/dev/null}"
case "$3" in
  */pull/7) echo MERGED ;;
  */pull/8) echo OPEN ;;
  *) exit 1 ;;
esac
GHEOF
chmod +x "$FAKE/gh"
export FAKE_GH_LOG="$WORK/gh.log"; : > "$FAKE_GH_LOG"
set +e
PATH="$FAKE:$PATH" "$TODO" deploy-steps --project "$R" >"$WORK/out" 2>"$WORK/err"; rc=$?
set -e
[ "$rc" = 0 ] || fail "deploy-steps exited $rc: $(cat "$WORK/err")"
is DEPLOY_STEPS 3 "deploy-steps did not count every open step"
is DUE 2 "only the merged PR's steps should be due"
is UNKNOWN 0 "a PR gh answered was reported unknown"
line_is "$WORK/out" "$(printf 'DEPLOY_STEP\tpr7-1-stage\tmerged\thttps://example.test/pull/7\trun the backfill in the stage console')" \
  "a merged PR's step was not reported merged"
line_is "$WORK/out" "$(printf 'DEPLOY_STEP\tpr8-1-apply\topen\thttps://example.test/pull/8\tapply the infrastructure change')" \
  "an open PR's step was not reported open"
has "$WORK/out" 'GUIDE_BEGIN' "the procedure did not print with a step due"
has "$WORK/out" '--disposition resolved-elsewhere' "the procedure does not say how a done step leaves the list"
[ "$(wc -l < "$FAKE_GH_LOG" | tr -d ' ')" = 2 ] || fail "gh was not asked exactly once per PR"

# Only the open PR's step left: nothing is due, and no procedure prints.
ok "archive a done step" archive --project "$R" --id pr7-1-stage --disposition resolved-elsewhere --evidence 'user: done on stage'
ok "archive the other" archive --project "$R" --id pr7-2-prod --disposition resolved-elsewhere --evidence 'user: done on prod'
set +e
PATH="$FAKE:$PATH" "$TODO" deploy-steps --project "$R" >"$WORK/out" 2>"$WORK/err"
set -e
is DUE 0 "an open PR's step came due"
hasnt "$WORK/out" 'GUIDE_BEGIN' "the procedure printed for an open PR's step"

# A project with no to-do list: an answer, not a failure, and nothing created.
R2="$WORK/deploy-none"
new_repo "$R2"
ok "deploy-steps where no to-do list exists" deploy-steps --project "$R2" --no-create
is DUE 0 "a project with no list reported a due step"
[ ! -e "$R2/pln" ] || fail "deploy-steps --no-create created a to-do list"

# ─── a remainder already filed is shown where a filer decides ─────────────────
# A live item's open sub-item is where what is left of it already lives. The
# near-duplicate refusal shows it, so filing the same work beside it under
# --distinct-from is a choice made with it in view; and the refusals that keep
# an item with open sub-items live never send anyone to tick one off by hand.
R="$WORK/remainder"
new_repo "$R"
ok "filing the item that will carry a remainder" add --project "$R" "${PK[@]}" --id ship-feature \
  --claim 'the feature ships' --source s --touches 'docs/feature.md'
ok "a remainder on it" mark --project "$R" --id ship-feature --add-sub-item 'drop the temporary column once the backfill finishes'
refused "filing the remainder beside it" add --project "$R" "${PK[@]}" --id drop-column \
  --claim 'drop the temporary column' --source s --touches 'docs/feature.md'
said $'NEAR_OPEN\tship-feature\t- [ ] drop the temporary column once the backfill finishes' \
  "the refusal did not show the near item's open sub-item"
said 'already filed' "the refusal did not say an open sub-item that is this work is already filed"
refused "completing an item with an open sub-item" mark --project "$R" --id ship-feature --state '[x]'
didnt_say 'in the detail file' "the completion refusal sends the filer to edit the detail file"
said 'does not land it' "the completion refusal did not say moving a sub-item does not land it"
refused "archiving it completed" archive --project "$R" --id ship-feature --disposition completed --evidence e
said 'work left over keeps it live' "the archive refusal did not say leftover work keeps the item live"

# ─── the scratch tree is the only thing that was written ──────────────────────
[ ! -e "$HOME/.pln" ] || fail "the helper wrote to the developer's pln state directory"

echo "OK"
