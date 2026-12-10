👉 [Support my work via GitHub Sponsors](https://github.com/sponsors/xenodium)

# agent-skill-linker (`skld`)

Symlink agent skills into every coding agent you have installed, so a `git pull` updates them all.

A skill is basically a directory containing a `SKILL.md` file. `skld` finds skills in a directory and symlinks each one into the skills directory of every coding agent it detects (Claude Code, Codex, Gemini CLI, Copilot CLI, Amp, OpenCode, Cursor). The links point back at your checkout, so edits take effect immediately: there's nothing to reinstall.

## Why

- **Agents disagree on where skills live.** Claude Code reads `~/.claude/skills`, Codex `~/.agents/skills`, OpenCode `~/.config/opencode/skills`, and so on.
- **Installers copy.** Plugins and skill installers take a snapshot, so you're stuck with it until you reinstall.
- **Hand-made symlinks rot.** Move or rename a repo and every link silently dangles. `skld link` and `skld prune` repair them.

## Usage

```sh
cd ~/code/my-skills
skld link
```

or

```sh
skld link ~/code/my-skills
```

### Commands

| Command | Description |
|---|---|
| `link [DIR]` | Link all skills under `DIR` (default: current directory), then prune dangling links. If `DIR` is omitted and has no skills, offers to link the git repo root's skills instead, after listing them and asking. |
| `unlink [DIR]` | Remove links pointing into `DIR` (default: current directory). |
| `prune` | Remove dangling links from every target, e.g. after moving a repo. |
| `status` | List links in every target, marking each `ok` or `dangling`. |
| `agents` | Show known agents, whether they're detected, and where they'd be linked. |

### Options

| Option | Description |
|---|---|
| `-n`, `--dry-run` | Print what would change without changing anything. |
| `-f`, `--force` | Replace existing links that point elsewhere. |
| `-q`, `--quiet` | Only print errors. |
| `-h`, `--help` | Show help. |

## Agents

An agent counts as installed when its config directory exists. Agents that read the shared `~/.agents/skills` directory are linked there once.

| Agent | Detected via | Links into |
|---|---|---|
| [Claude Code](https://code.claude.com/docs/en/skills) | `~/.claude` | `~/.claude/skills` |
| [Codex](https://developers.openai.com/codex/skills) | `~/.codex` | `~/.agents/skills` |
| [Gemini CLI](https://geminicli.com/docs/cli/skills/) | `~/.gemini` | `~/.agents/skills` |
| [Copilot CLI](https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-skills) | `~/.copilot` | `~/.agents/skills` |
| [Amp](https://ampcode.com/docs/customize/skills) | `~/.config/amp` | `~/.agents/skills` |
| [OpenCode](https://opencode.ai/docs/skills/) | `~/.config/opencode` | `~/.config/opencode/skills` |
| [Cursor](https://cursor.com/docs/context/skills) | `~/.cursor` | `~/.cursor/skills` |

Missing an agent? PRs welcome: add a row to the `AGENTS` table in `skld` and link its docs.

## Safety

- **Checks before changing.** `link` plans every change first. If two skills share a name, or a link would clash with one pointing elsewhere, it fails without touching anything.
- **Only symlinks.** `skld` never creates, replaces or removes real files or directories, even with `--force`.
- **Absolute links.** Links point at the real path of each skill.
- **No state.** There's no config or cache: the targets themselves are the record.

## Install

`skld` is a single bash script with no dependencies (works with macOS's bash 3.2).

```sh
git clone https://github.com/xenodium/agent-skill-linker
cd agent-skill-linker
make install                  # copies to /usr/local/bin
make install PREFIX=~/.local  # or anywhere else
```

| | Use when | Trade-off |
|---|---|---|
| `make install` | You just want to use `skld`. | Copies it, so pulling or switching branches won't change your installed version. Re-run to update. |
| `make link` | You're hacking on `skld`. | Symlinks it, so edits are live, but so is whatever branch the checkout is on. |

Undo with `make uninstall` or `make unlink` respectively. Both take the same `PREFIX`.

## Development

```sh
make check    # lint (shellcheck, shfmt) and test
make format   # reformat with shfmt
make test     # run tests only
```

Tests run against a throwaway `$HOME`. The prompt tests also need `git` and `python3` (for a pseudo-terminal), and are skipped without them.

Code follows the [Google Shell Style Guide](https://google.github.io/styleguide/shellguide.html), except that variables are only brace-delimited (`${var}`) where required. `make lint` enforces what it can via [ShellCheck](https://www.shellcheck.net/) (see `.shellcheckrc`) and [shfmt](https://github.com/mvdan/sh).

## Prior art

- [GNU Stow](https://www.gnu.org/software/stow/): the classic symlink farm manager. `skld` borrows the idea, but finds skills by `SKILL.md` and prunes links left dangling when a repo moves.
- [vercel-labs/skills](https://github.com/vercel-labs/skills): installs published skills into many agents.

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
