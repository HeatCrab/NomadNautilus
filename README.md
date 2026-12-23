# NomadNautilus

Portable dev kit. Clone it on any machine and feel at home.

**Platform:** macOS · Linux

## Modules

| Module | Description |
|--------|-------------|
| [`agent/`](agent/) | Multi-agent workflow — Claude Code, Codex, and Antigravity (`co-review`) |
| [`format/`](format/) | Pinned `clang-format`, `ruff` and `prettier`, machine-wide defaults, and a Claude Code hook that formats after each edit |

## Prerequisites

Install these once per machine before running any module's `install.sh`.

### Claude Code

[claude.ai/code](https://claude.ai/code)

### RTK — token-optimized CLI proxy

```bash
# macOS
brew install rtk

# Linux
cargo install rtk
```

> RTK rewrites common CLI commands (git, npm, etc.) to strip noise before it reaches Claude's context. 60–90% token savings on dev operations.  
> Repo: [rtk-ai/rtk](https://github.com/rtk-ai/rtk)

### Codex CLI

```bash
curl -fsSL https://chatgpt.com/codex/install.sh | sh
```

The official standalone installer — installs to `~/.local/bin/codex`. To upgrade, rerun the same command. (npm's `@openai/codex` also works but is no longer the recommended channel; an npm-shipped binary was once flagged by macOS Gatekeeper.)

Then store your API key with:

```bash
echo "sk-proj-..." | codex login --with-api-key
```

Get a key at [platform.openai.com/api-keys](https://platform.openai.com/api-keys). Storing via `codex login` keeps the key out of your shell profile.

### uv

```bash
curl -LsSf https://astral.sh/uv/install.sh | sh
```

Installs to `~/.local/bin` without root. The `format/` module uses it to install `clang-format` and `ruff` at pinned versions, so every machine formats the same code the same way.

### Antigravity CLI (optional)

```bash
curl -fsSL https://antigravity.google/cli/install.sh | bash
```

Needed by the `co-review` skill when Claude Code or Codex calls Antigravity (Gemini or Claude Opus). The installer also edits your shell profile. Run `agy` once afterwards to sign in.

## Setup

```bash
git clone https://github.com/HeatCrab/NomadNautilus.git
cd NomadNautilus
./install.sh
```

Checks prerequisites, then sets up all modules. Each module also has its own `setup.sh` if you want to run them individually.

The agent module installs the rules shared by every agent to `~/.agents/AGENTS.md`. Claude Code imports them from `~/.claude/CLAUDE.md`. Codex and Antigravity have no import mechanism, so their own `AGENTS.md` gets a short section telling them to read the shared file, and anything else already in those files is left alone.

The format module installs `ruff`, `clang-format` and `prettier` at the versions pinned in `format/setup.sh`, plus machine-wide defaults in `~/.clang-format` and `~/.config/ruff/ruff.toml` that apply only where a project has no config of its own. Prettier keeps its built-in defaults, and it is skipped on a machine without `npm`. The Claude Code hook formats a C, C++, Python, JavaScript, TypeScript, CSS or HTML file after each edit, but only inside a git repository that carries its own formatter config. A project with its own copy of Prettier is formatted with that copy. Elsewhere the shared rules have the agent ask first.
