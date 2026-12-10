#!/bin/bash

# Tests for skld. Runs against a throwaway $HOME; never touches the real one.

set -u

SKLD="$(cd "$(dirname "$0")" && pwd -P)/skld"
SANDBOX=$(mktemp -d)
SANDBOX=$(cd "$SANDBOX" && pwd -P)
trap 'rm -rf "$SANDBOX"' EXIT
export HOME="$SANDBOX/home"

passed=0
failed=0

# Run a command as a test, recording and reporting the result.
# Arguments:
#   $1: description.
#   $2...: command that succeeds when the test passes.
check() {
  local description=$1
  shift
  if "$@"; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    printf 'FAIL: %s\n' "$description"
  fi
}

# Create a skill (a directory with a SKILL.md) at $1.
skill() {
  mkdir -p "$1" && touch "$1/SKILL.md"
}

# Recreate the sandbox: Claude Code and Codex installed, a repo with skills
# alpha and beta (plus one nested inside beta, which should be ignored).
reset() {
  rm -rf "$HOME" "$SANDBOX/repo" "$SANDBOX/other"
  mkdir -p "$HOME/.claude/skills/synced" "$HOME/.codex"
  skill "$SANDBOX/repo/skills/alpha"
  skill "$SANDBOX/repo/skills/beta"
  skill "$SANDBOX/repo/skills/beta/examples/nested"
}

# Succeed if $1 is a symlink pointing at $2.
links_to() {
  [[ -L "$1" && "$(readlink "$1")" == "$2" ]]
}

# Detection.
reset
agents=$("$SKLD" agents)
check "claude detected" grep -q '^claude  *yes' <<<"$agents"
check "codex detected" grep -q '^codex  *yes' <<<"$agents"
check "cursor not detected" grep -q '^cursor  *no' <<<"$agents"

# Each agent links into its documented directory and nowhere else. Written out
# here rather than read from skld, so a typo in skld's table fails the test.
EXPECTED_AGENTS='claude|.claude|.claude/skills
codex|.codex|.agents/skills
gemini|.gemini|.agents/skills
copilot|.copilot|.agents/skills
amp|.config/amp|.agents/skills
opencode|.config/opencode|.config/opencode/skills
cursor|.cursor|.cursor/skills'

# Print the number of symlinks anywhere in the sandbox $HOME.
count_links() {
  find "$HOME" -type l | wc -l | tr -d ' '
}

while IFS='|' read -r name detect target; do
  reset
  rm -rf "$HOME"
  mkdir -p "$HOME/$detect"
  check "$name detected alone" grep -q "^$name  *yes" <<<"$("$SKLD" agents)"
  "$SKLD" -q link "$SANDBOX/repo"
  check "$name links alpha into ~/$target" links_to "$HOME/$target/alpha" "$SANDBOX/repo/skills/alpha"
  check "$name links beta into ~/$target" links_to "$HOME/$target/beta" "$SANDBOX/repo/skills/beta"
  check "$name links nowhere else" test "$(count_links)" -eq 2
done <<EOF
$EXPECTED_AGENTS
EOF

expected_count=$(printf '%s\n' "$EXPECTED_AGENTS" | wc -l | tr -d ' ')
actual_count=$("$SKLD" agents | tail -n +2 | wc -l | tr -d ' ')
check "every agent in skld is tested ($actual_count vs $expected_count)" test "$actual_count" -eq "$expected_count"

# Agents sharing ~/.agents/skills get one link per skill, not one per agent.
reset
rm -rf "$HOME"
mkdir -p "$HOME/.codex" "$HOME/.gemini" "$HOME/.copilot" "$HOME/.config/amp"
agents=$("$SKLD" agents)
for name in codex gemini copilot amp; do
  check "$name detected with shared dir" grep -q "^$name  *yes" <<<"$agents"
done
"$SKLD" -q link "$SANDBOX/repo"
check "shared dir linked once" test "$(count_links)" -eq 2
check "shared dir has alpha" links_to "$HOME/.agents/skills/alpha" "$SANDBOX/repo/skills/alpha"
output=$("$SKLD" link "$SANDBOX/repo")
check "shared dir is a single target" test "$(grep -c '^skip: ' <<<"$output")" -eq 2

# Link from a path.
reset
"$SKLD" -q link "$SANDBOX/repo"
check "links into claude" links_to "$HOME/.claude/skills/alpha" "$SANDBOX/repo/skills/alpha"
check "links into shared agents dir" links_to "$HOME/.agents/skills/beta" "$SANDBOX/repo/skills/beta"
check "ignores nested skills" test ! -e "$HOME/.claude/skills/nested"
check "leaves real dirs alone" test -d "$HOME/.claude/skills/synced" -a ! -L "$HOME/.claude/skills/synced"

# Link from the current directory, idempotently.
output=$(cd "$SANDBOX/repo" && "$SKLD" link)
check "relink reports each skipped link" test "$(grep -c '^skip: .* (already linked)$' <<<"$output")" -eq 4
check "relink reports nothing else" test "$(grep -c -v '^skip: ' <<<"$output")" -eq 0
check "relink reports skill target" grep -q "^skip: $HOME/.claude/skills/alpha -> $SANDBOX/repo/skills/alpha (already linked)$" <<<"$output"

# First link reports each link and created target.
reset
output=$("$SKLD" link "$SANDBOX/repo")
check "link reports each link" test "$(grep -c '^link: ' <<<"$output")" -eq 4
check "link reports created target" test "$(grep -c "^create: $HOME/.agents/skills$" <<<"$output")" -eq 1

# Dry run changes nothing, and reports each created target once.
reset
output=$("$SKLD" -n link "$SANDBOX/repo")
check "dry run creates nothing" test ! -e "$HOME/.claude/skills/alpha"
check "dry run reports would-links" test "$(grep -c '^would link: ' <<<"$output")" -eq 4
check "dry run creates target once" test "$(grep -c "^would create: $HOME/.agents/skills$" <<<"$output")" -eq 1
check "dry run doesn't call would-be targets missing" test "$(grep -c 'does not exist' <<<"$output")" -eq 0

# Duplicate names fail before changing anything.
reset
skill "$SANDBOX/repo/more/alpha"
check "duplicate names fail" sh -c '! "$0" link "$1" 2>/dev/null' "$SKLD" "$SANDBOX/repo"
check "duplicate names change nothing" test ! -e "$HOME/.claude/skills/beta"

# Clashing links fail unless forced.
reset
skill "$SANDBOX/other/alpha"
"$SKLD" -q link "$SANDBOX/other"
check "clash fails" sh -c '! "$0" link "$1" 2>/dev/null' "$SKLD" "$SANDBOX/repo"
check "clash changes nothing" test ! -e "$HOME/.claude/skills/beta"
output=$("$SKLD" -f link "$SANDBOX/repo")
check "force replaces link" links_to "$HOME/.claude/skills/alpha" "$SANDBOX/repo/skills/alpha"
check "force reports replaced target" grep -q "^replace: $HOME/.claude/skills/alpha -> $SANDBOX/repo/skills/alpha (was -> $SANDBOX/other/alpha)$" <<<"$output"

# Real directories are never replaced, even forced.
reset
skill "$SANDBOX/other/synced"
check "real dir clash fails even forced" sh -c '! "$0" -f link "$1" 2>/dev/null' "$SKLD" "$SANDBOX/other"
check "real dir kept" test -d "$HOME/.claude/skills/synced" -a ! -L "$HOME/.claude/skills/synced"

# Prune after moving a repo.
reset
"$SKLD" -q link "$SANDBOX/repo"
skill "$SANDBOX/other/gamma"
"$SKLD" -q link "$SANDBOX/other"
mv "$SANDBOX/repo" "$SANDBOX/moved"
output=$("$SKLD" prune)
check "prune removes dangling links" test ! -L "$HOME/.claude/skills/alpha" -a ! -L "$HOME/.agents/skills/beta"
check "prune reports each pruned link" test "$(grep -c '^prune: .* (was dangling -> ' <<<"$output")" -eq 4
check "prune reports each kept link" grep -q "^skip: $HOME/.claude/skills/gamma -> $SANDBOX/other/gamma (ok)$" <<<"$output"
"$SKLD" -q link "$SANDBOX/moved"
check "relink after move" links_to "$HOME/.claude/skills/alpha" "$SANDBOX/moved/skills/alpha"
rm -rf "$SANDBOX/moved"

# Link fixes dangling links with the same name, then prunes the rest.
reset
skill "$SANDBOX/repo/skills/gone"
"$SKLD" -q link "$SANDBOX/repo"
mv "$SANDBOX/repo" "$SANDBOX/moved"
rm -rf "$SANDBOX/moved/skills/gone"
output=$("$SKLD" link "$SANDBOX/moved")
check "link fixes dangling links" grep -q "^fix: $HOME/.claude/skills/alpha -> $SANDBOX/moved/skills/alpha (was dangling -> $SANDBOX/repo/skills/alpha)$" <<<"$output"
check "link prunes leftover dangling links" grep -q "^prune: $HOME/.claude/skills/gone (was dangling -> " <<<"$output"
check "link doesn't repeat handled links" test "$(grep -c "$HOME/.claude/skills/alpha " <<<"$output")" -eq 1
rm -rf "$SANDBOX/moved"

# Unlink only removes links into the given directory.
reset
skill "$SANDBOX/other/gamma"
"$SKLD" -q link "$SANDBOX/repo"
"$SKLD" -q link "$SANDBOX/other"
output=$("$SKLD" unlink "$SANDBOX/repo")
check "unlink removes repo links" test ! -L "$HOME/.claude/skills/alpha"
check "unlink reports each unlinked link" test "$(grep -c '^unlink: ' <<<"$output")" -eq 4
check "unlink reports each kept link" grep -q "^skip: $HOME/.claude/skills/gamma -> $SANDBOX/other/gamma (not from $SANDBOX/repo)$" <<<"$output"
check "unlink keeps other links" links_to "$HOME/.claude/skills/gamma" "$SANDBOX/other/gamma"

# Status.
output=$("$SKLD" status)
check "status lists ok links" grep -q 'ok  *gamma' <<<"$output"

# No detected agents fails, pointing at PRs.
reset
rm -rf "$HOME/.claude" "$HOME/.codex"
output=$("$SKLD" link "$SANDBOX/repo" 2>&1)
check "no agents fails" test $? -ne 0
check "no agents suggests a PR" grep -q 'PRs welcome' <<<"$output"
for command in prune status unlink; do
  check "$command fails with no agents" sh -c '! "$0" "$1" 2>/dev/null' "$SKLD" "$command"
done

# Errors.
check "unknown command fails" sh -c '! "$0" bogus 2>/dev/null' "$SKLD"
check "missing dir fails" sh -c '! "$0" link /nonexistent 2>/dev/null' "$SKLD"
check "dir without skills fails" sh -c '! "$0" link "$1" 2>/dev/null' "$SKLD" "$HOME/.codex"
check "missing dir says so" grep -q 'no such directory: /nonexistent' <<<"$("$SKLD" link /nonexistent 2>&1)"
check "file says not a directory" grep -q 'not a directory: ' <<<"$("$SKLD" link "$SKLD" 2>&1)"

# Falling back to the git repo root when DIR is omitted and has no skills.

# Run a command in a pseudo-terminal, answering $1 to its [y/N] prompt.
# Arguments:
#   $1: answer.
#   $2...: command.
with_tty() {
  python3 - "$@" <<'PY'
import os, pty, sys
answer, argv = sys.argv[1], sys.argv[2:]
pid, fd = pty.fork()
if pid == 0:
    os.execvp(argv[0], argv)
out, sent = b"", False
while True:
    try:
        data = os.read(fd, 1024)
    except OSError:
        break
    if not data:
        break
    out += data
    if not sent and b"[y/N]" in out:
        os.write(fd, (answer + "\n").encode())
        sent = True
_, status = os.waitpid(pid, 0)
sys.stdout.write(out.decode().replace("\r\n", "\n"))
sys.exit(os.waitstatus_to_exitcode(status))
PY
}

# Like reset, with the repo as a git repo containing an empty docs directory.
reset_repo() {
  reset
  git init -q "$SANDBOX/repo"
  mkdir -p "$SANDBOX/repo/docs"
}

if command -v git >/dev/null && command -v python3 >/dev/null; then
  reset_repo
  output=$(cd "$SANDBOX/repo/docs" && with_tty y "$SKLD" link)
  check "fallback accepted succeeds" test $? -eq 0
  check "fallback lists each skill" grep -q "^  $SANDBOX/repo/skills/beta$" <<<"$output"
  check "fallback asks first" grep -q 'Link them? \[y/N\]' <<<"$output"
  check "fallback accepted links root skills" links_to "$HOME/.claude/skills/alpha" "$SANDBOX/repo/skills/alpha"

  for answer in n '' whatever; do
    reset_repo
    output=$(cd "$SANDBOX/repo/docs" && with_tty "$answer" "$SKLD" link)
    check "fallback declined with '$answer' fails" test $? -ne 0
    check "fallback declined with '$answer' says so" grep -q 'nothing linked' <<<"$output"
    check "fallback declined with '$answer' links nothing" test "$(count_links)" -eq 0
  done
else
  printf 'SKIP: prompt tests need git and python3\n'
fi

if command -v git >/dev/null; then
  reset_repo
  output=$(cd "$SANDBOX/repo/docs" && "$SKLD" link </dev/null 2>&1)
  check "fallback without a terminal fails" test $? -ne 0
  check "fallback without a terminal suggests the command" grep -q "run: skld link $SANDBOX/repo$" <<<"$output"
  check "fallback without a terminal links nothing" test "$(count_links)" -eq 0

  reset_repo
  output=$(cd "$SANDBOX/repo/docs" && "$SKLD" -n link </dev/null 2>&1)
  check "fallback dry run succeeds" test $? -eq 0
  check "fallback dry run lists skills" grep -q "^  $SANDBOX/repo/skills/alpha$" <<<"$output"
  check "fallback dry run shows plan" grep -q "^would link: $HOME/.claude/skills/alpha -> $SANDBOX/repo/skills/alpha$" <<<"$output"
  check "fallback dry run links nothing" test "$(count_links)" -eq 0

  reset_repo
  output=$(cd "$SANDBOX/repo" && "$SKLD" link docs </dev/null 2>&1)
  check "explicit DIR doesn't fall back" grep -q "^skld: no skills (directories with SKILL.md) under $SANDBOX/repo/docs$" <<<"$output"
  check "explicit DIR links nothing" test "$(count_links)" -eq 0

  reset_repo
  output=$(cd "$SANDBOX/repo/skills/alpha" && "$SKLD" link </dev/null 2>&1)
  check "skills under cwd don't fall back" test "$(grep -c '^link: ' <<<"$output")" -eq 2
  check "skills under cwd link only those" test ! -e "$HOME/.claude/skills/beta"

  reset_repo
  rm -rf "$SANDBOX/repo/skills"
  output=$(cd "$SANDBOX/repo/docs" && "$SKLD" link </dev/null 2>&1)
  check "repo without skills fails" grep -q "^skld: no skills (directories with SKILL.md) under $SANDBOX/repo/docs$" <<<"$output"
  check "repo without skills doesn't offer" test "$(grep -c 'repo root' <<<"$output")" -eq 0
else
  printf 'SKIP: fallback tests need git\n'
fi

reset
mkdir -p "$SANDBOX/plain"
output=$(cd "$SANDBOX/plain" && GIT_CEILING_DIRECTORIES="$SANDBOX" "$SKLD" link </dev/null 2>&1)
check "outside a repo fails" grep -q "^skld: no skills (directories with SKILL.md) under $SANDBOX/plain$" <<<"$output"
check "outside a repo doesn't offer" test "$(grep -c 'repo root' <<<"$output")" -eq 0
rm -rf "$SANDBOX/plain"

printf '%d passed, %d failed\n' "$passed" "$failed"
[[ "$failed" -eq 0 ]]
