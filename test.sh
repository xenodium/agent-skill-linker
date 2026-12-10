#!/bin/bash

# Tests for skld. Runs against a throwaway $HOME; never touches the real one.

set -u

SKLD="$(cd "$(dirname "$0")" && pwd -P)/skld"
SANDBOX=$(mktemp -d)
SANDBOX=$(cd "${SANDBOX}" && pwd -P)
readonly SKLD SANDBOX
trap 'rm -rf "${SANDBOX}"' EXIT
export HOME="${SANDBOX}/home"

# Paths the tests refer to most.
readonly CLAUDE="${HOME}/.claude/skills"
readonly SHARED="${HOME}/.agents/skills"
readonly REPO="${SANDBOX}/repo"
readonly OTHER="${SANDBOX}/other"
readonly MOVED="${SANDBOX}/moved"

passed=0
failed=0

# Output of the last skld run under test, read by the helpers below.
output=''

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
    printf 'FAIL: %s\n' "${description}"
  fi
}

# Succeed if the command fails. Its output is discarded.
fails() {
  ! "$@" >/dev/null 2>&1
}

# Succeed if $output has a line exactly equal to $1.
has_line() {
  grep -Fxq -- "$1" <<<"${output}"
}

# Succeed if $output has a line matching regex $1.
has_match() {
  grep -q -- "$1" <<<"${output}"
}

# Print how many lines of $output match regex $1.
count_matches() {
  grep -c -- "$1" <<<"${output}"
}

# Create a skill (a directory with a SKILL.md) at $1.
skill() {
  mkdir -p "$1" && touch "$1/SKILL.md"
}

# Recreate the sandbox: Claude Code and Codex installed, a repo with skills
# alpha and beta (plus one nested inside beta, which should be ignored).
reset() {
  rm -rf "${HOME}" "${REPO}" "${OTHER}" "${MOVED}"
  mkdir -p "${CLAUDE}/synced" "${HOME}/.codex"
  skill "${REPO}/skills/alpha"
  skill "${REPO}/skills/beta"
  skill "${REPO}/skills/beta/examples/nested"
}

# Like reset, but with no agents installed at all.
reset_bare() {
  reset
  rm -rf "${HOME}"
  mkdir -p "${HOME}"
}

# Like reset, with the repo as a git repo containing an empty docs directory.
reset_repo() {
  reset
  git init -q "${REPO}"
  mkdir -p "${REPO}/docs"
}

# Succeed if $1 is a symlink pointing at $2.
links_to() {
  [[ -L "$1" && "$(readlink "$1")" == "$2" ]]
}

# Succeed if $1 is a real directory, not a symlink.
is_real_dir() {
  [[ -d "$1" && ! -L "$1" ]]
}

# Print the number of symlinks anywhere in the sandbox $HOME.
count_links() {
  find "${HOME}" -type l | wc -l | tr -d ' '
}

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

# Detection.
reset
output=$("${SKLD}" agents)
check "claude detected" has_match '^claude  *yes'
check "codex detected" has_match '^codex  *yes'
check "cursor not detected" has_match '^cursor  *no'

# Each agent links into its documented directory and nowhere else. Written out
# here rather than read from skld, so a typo in skld's table fails the test.
readonly EXPECTED_AGENTS='claude|.claude|.claude/skills
codex|.codex|.agents/skills
gemini|.gemini|.agents/skills
copilot|.copilot|.agents/skills
amp|.config/amp|.agents/skills
opencode|.config/opencode|.config/opencode/skills
cursor|.cursor|.cursor/skills'

while IFS='|' read -r name detect target; do
  reset_bare
  mkdir -p "${HOME}/${detect}"
  output=$("${SKLD}" agents)
  check "${name} detected alone" has_match "^${name}  *yes"
  "${SKLD}" -q link "${REPO}"
  check "${name} links alpha into ~/${target}" \
    links_to "${HOME}/${target}/alpha" "${REPO}/skills/alpha"
  check "${name} links beta into ~/${target}" \
    links_to "${HOME}/${target}/beta" "${REPO}/skills/beta"
  check "${name} links nowhere else" test "$(count_links)" -eq 2
done <<EOF
${EXPECTED_AGENTS}
EOF

expected_count=$(printf '%s\n' "${EXPECTED_AGENTS}" | wc -l | tr -d ' ')
actual_count=$("${SKLD}" agents | tail -n +2 | wc -l | tr -d ' ')
check "every agent in skld is tested (${actual_count}/${expected_count})" \
  test "${actual_count}" -eq "${expected_count}"

# Agents sharing ~/.agents/skills get one link per skill, not one per agent.
reset_bare
mkdir -p "${HOME}/.codex" "${HOME}/.gemini" "${HOME}/.copilot" \
  "${HOME}/.config/amp"
output=$("${SKLD}" agents)
for name in codex gemini copilot amp; do
  check "${name} detected with shared dir" has_match "^${name}  *yes"
done
"${SKLD}" -q link "${REPO}"
check "shared dir linked once" test "$(count_links)" -eq 2
check "shared dir has alpha" \
  links_to "${SHARED}/alpha" "${REPO}/skills/alpha"
output=$("${SKLD}" link "${REPO}")
check "shared dir is a single target" test "$(count_matches '^skip: ')" -eq 2

# Link from a path.
reset
"${SKLD}" -q link "${REPO}"
check "links into claude" links_to "${CLAUDE}/alpha" "${REPO}/skills/alpha"
check "links into shared agents dir" \
  links_to "${SHARED}/beta" "${REPO}/skills/beta"
check "ignores nested skills" test ! -e "${CLAUDE}/nested"
check "leaves real dirs alone" is_real_dir "${CLAUDE}/synced"

# Link from the current directory, idempotently.
output=$(cd "${REPO}" && "${SKLD}" link)
check "relink reports each skipped link" \
  test "$(count_matches '^skip: .* (already linked)$')" -eq 4
check "relink reports nothing else" \
  test "$(grep -vc '^skip: ' <<<"${output}")" -eq 0
check "relink reports skill target" has_line \
  "skip: ${CLAUDE}/alpha -> ${REPO}/skills/alpha (already linked)"

# First link reports each link and created target.
reset
output=$("${SKLD}" link "${REPO}")
check "link reports each link" test "$(count_matches '^link: ')" -eq 4
check "link reports created target" \
  test "$(grep -Fxc "create: ${SHARED}" <<<"${output}")" -eq 1

# Dry run changes nothing, and reports each created target once.
reset
output=$("${SKLD}" -n link "${REPO}")
check "dry run creates nothing" test ! -e "${CLAUDE}/alpha"
check "dry run reports would-links" \
  test "$(count_matches '^would link: ')" -eq 4
check "dry run creates target once" \
  test "$(grep -Fxc "would create: ${SHARED}" <<<"${output}")" -eq 1
check "dry run doesn't call would-be targets missing" \
  test "$(count_matches 'does not exist')" -eq 0

# Duplicate names fail before changing anything.
reset
skill "${REPO}/more/alpha"
check "duplicate names fail" fails "${SKLD}" link "${REPO}"
check "duplicate names change nothing" test ! -e "${CLAUDE}/beta"

# Clashing links fail unless forced.
reset
skill "${OTHER}/alpha"
"${SKLD}" -q link "${OTHER}"
check "clash fails" fails "${SKLD}" link "${REPO}"
check "clash changes nothing" test ! -e "${CLAUDE}/beta"
output=$("${SKLD}" -f link "${REPO}")
check "force replaces link" links_to "${CLAUDE}/alpha" "${REPO}/skills/alpha"
check "force reports replaced target" has_line \
  "replace: ${CLAUDE}/alpha -> ${REPO}/skills/alpha (was -> ${OTHER}/alpha)"

# Real directories are never replaced, even forced.
reset
skill "${OTHER}/synced"
check "real dir clash fails even forced" fails "${SKLD}" -f link "${OTHER}"
check "real dir kept" is_real_dir "${CLAUDE}/synced"

# Prune after moving a repo.
reset
"${SKLD}" -q link "${REPO}"
skill "${OTHER}/gamma"
"${SKLD}" -q link "${OTHER}"
mv "${REPO}" "${MOVED}"
output=$("${SKLD}" prune)
check "prune removes dangling links" \
  test ! -L "${CLAUDE}/alpha" -a ! -L "${SHARED}/beta"
check "prune reports each pruned link" \
  test "$(count_matches '^prune: .* (was dangling -> ')" -eq 4
check "prune reports each kept link" \
  has_line "skip: ${CLAUDE}/gamma -> ${OTHER}/gamma (ok)"
"${SKLD}" -q link "${MOVED}"
check "relink after move" links_to "${CLAUDE}/alpha" "${MOVED}/skills/alpha"

# Link fixes dangling links with the same name, then prunes the rest.
reset
skill "${REPO}/skills/gone"
"${SKLD}" -q link "${REPO}"
mv "${REPO}" "${MOVED}"
rm -rf "${MOVED}/skills/gone"
output=$("${SKLD}" link "${MOVED}")
expected="fix: ${CLAUDE}/alpha -> ${MOVED}/skills/alpha"
expected+=" (was dangling -> ${REPO}/skills/alpha)"
check "link fixes dangling links" has_line "${expected}"
check "link prunes leftover dangling links" \
  has_match "^prune: ${CLAUDE}/gone (was dangling -> "
check "link doesn't repeat handled links" \
  test "$(count_matches "${CLAUDE}/alpha ")" -eq 1

# Unlink only removes links into the given directory.
reset
skill "${OTHER}/gamma"
"${SKLD}" -q link "${REPO}"
"${SKLD}" -q link "${OTHER}"
output=$("${SKLD}" unlink "${REPO}")
check "unlink removes repo links" test ! -L "${CLAUDE}/alpha"
check "unlink reports each unlinked link" \
  test "$(count_matches '^unlink: ')" -eq 4
check "unlink reports each kept link" has_line \
  "skip: ${CLAUDE}/gamma -> ${OTHER}/gamma (not from ${REPO})"
check "unlink keeps other links" links_to "${CLAUDE}/gamma" "${OTHER}/gamma"

# Status.
output=$("${SKLD}" status)
check "status lists ok links" has_match 'ok  *gamma'

# No detected agents fails, pointing at PRs.
reset_bare
output=$("${SKLD}" link "${REPO}" 2>&1)
check "no agents fails" test $? -ne 0
check "no agents suggests a PR" has_match 'PRs welcome'
for command in prune status unlink; do
  check "${command} fails with no agents" fails "${SKLD}" "${command}"
done

# Errors.
reset
check "unknown command fails" fails "${SKLD}" bogus
check "missing dir fails" fails "${SKLD}" link /nonexistent
check "dir without skills fails" fails "${SKLD}" link "${HOME}/.codex"
output=$("${SKLD}" link /nonexistent 2>&1)
check "missing dir says so" has_line 'skld: no such directory: /nonexistent'
output=$("${SKLD}" link "${SKLD}" 2>&1)
check "file says not a directory" has_line "skld: not a directory: ${SKLD}"

# Falling back to the git repo root when DIR is omitted and has no skills.
readonly NO_SKILLS='skld: no skills (directories with SKILL.md) under'

if command -v git >/dev/null && command -v python3 >/dev/null; then
  reset_repo
  output=$(cd "${REPO}/docs" && with_tty y "${SKLD}" link)
  check "fallback accepted succeeds" test $? -eq 0
  check "fallback lists each skill" has_line "  ${REPO}/skills/beta"
  check "fallback asks first" has_match 'Link them? \[y/N\]'
  check "fallback accepted links root skills" \
    links_to "${CLAUDE}/alpha" "${REPO}/skills/alpha"

  for answer in n '' whatever; do
    reset_repo
    output=$(cd "${REPO}/docs" && with_tty "${answer}" "${SKLD}" link)
    check "fallback declined with '${answer}' fails" test $? -ne 0
    check "fallback declined with '${answer}' says so" \
      has_line 'skld: nothing linked'
    check "fallback declined with '${answer}' links nothing" \
      test "$(count_links)" -eq 0
  done
else
  printf 'SKIP: prompt tests need git and python3\n'
fi

if command -v git >/dev/null; then
  reset_repo
  output=$(cd "${REPO}/docs" && "${SKLD}" link </dev/null 2>&1)
  check "fallback without a terminal fails" test $? -ne 0
  check "fallback without a terminal suggests the command" \
    has_match "run: skld link ${REPO}$"
  check "fallback without a terminal links nothing" test "$(count_links)" -eq 0

  reset_repo
  output=$(cd "${REPO}/docs" && "${SKLD}" -n link </dev/null 2>&1)
  check "fallback dry run succeeds" test $? -eq 0
  check "fallback dry run lists skills" has_line "  ${REPO}/skills/alpha"
  check "fallback dry run shows plan" \
    has_line "would link: ${CLAUDE}/alpha -> ${REPO}/skills/alpha"
  check "fallback dry run links nothing" test "$(count_links)" -eq 0

  reset_repo
  output=$(cd "${REPO}" && "${SKLD}" link docs </dev/null 2>&1)
  check "explicit DIR doesn't fall back" \
    has_line "${NO_SKILLS} ${REPO}/docs"
  check "explicit DIR links nothing" test "$(count_links)" -eq 0

  reset_repo
  output=$(cd "${REPO}/skills/alpha" && "${SKLD}" link </dev/null 2>&1)
  check "skills under cwd don't fall back" \
    test "$(count_matches '^link: ')" -eq 2
  check "skills under cwd link only those" test ! -e "${CLAUDE}/beta"

  reset_repo
  rm -rf "${REPO}/skills"
  output=$(cd "${REPO}/docs" && "${SKLD}" link </dev/null 2>&1)
  check "repo without skills fails" has_line "${NO_SKILLS} ${REPO}/docs"
  check "repo without skills doesn't offer" \
    test "$(count_matches 'repo root')" -eq 0
else
  printf 'SKIP: fallback tests need git\n'
fi

reset
mkdir -p "${SANDBOX}/plain"
output=$(cd "${SANDBOX}/plain" \
  && GIT_CEILING_DIRECTORIES="${SANDBOX}" "${SKLD}" link </dev/null 2>&1)
check "outside a repo fails" has_line "${NO_SKILLS} ${SANDBOX}/plain"
check "outside a repo doesn't offer" test "$(count_matches 'repo root')" -eq 0
rm -rf "${SANDBOX}/plain"

printf '%d passed, %d failed\n' "${passed}" "${failed}"
[[ "${failed}" -eq 0 ]]
