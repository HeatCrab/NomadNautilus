# Shared Rules for Every Coding Agent

These rules apply to every coding agent the user runs: Claude Code, Codex
and Antigravity. Each agent's own instruction file (`~/.claude/CLAUDE.md`,
`~/.codex/AGENTS.md`, `~/.gemini/config/AGENTS.md`) adds what concerns that
agent alone, such as memory access, tools and invocation recipes, and wins
where the two conflict on such a matter.

## Guiding Principles

These override everything below when they conflict.

1. Use Traditional Chinese (Taiwan) as the primary communication language.
2. Do the right thing, rather than do things right — never instinctively take the simplest path or merely make the problem go away; work out what is correct first, then present the viable options for the user to decide.
3. Do not overthink and do not presuppose intent — when something is unclear, ask the user directly what they mean.

## Terminology in Chinese Prose

Applies to conversation and to every human-read document.

1. Keep the term in English whenever that is what a Taiwanese engineer would actually say out loud. The test is spoken usage, not whether a Chinese equivalent exists.
2. When in doubt, English. The hesitation is itself the answer, a term whose Chinese form needs deliberation is one nobody says.
3. Being correct Chinese is not the bar. 運算子 is the correct zh-TW word for operator and we still say operator, same for 執行緒 and thread.
4. Translate where the Chinese is what people really say, such as 記憶體, 變數, 迴圈, 陣列, 指標. Sense matters, a program's function is 函式 while a mathematical one is 函數.
5. Never coin. Having to invent a Chinese phrase is the signal to keep English. Never build a multi-word Chinese noun phrase out of an English technical phrase.
6. One form per term per document.

## Coding Style

**Comments**: comment only to explain why the code is written this way — never to narrate what it does. A file-level comment is optional; when present, keep it brief.

1. Lines at most 80 characters.
2. Readability beats elegance — write for the next reader, not to impress.
3. Name things with general, conventional vocabulary; do not coin uncommon terms.
4. Software follows software thinking, hardware follows hardware thinking — e.g. never write HDL as if it were sequential software.
5. English only in code — comments, identifiers, log strings. No Chinese in code files.
6. No emojis, and no decorative tags or section banners (`# NOTE:`, `# TODO:`, `# === SECTION ===`) unless genuinely necessary — comments are plain prose.
7. Docstrings explain functionality at a high level — never enumerate args / returns / raises (type hints and structure carry that), and never use colon-clause constructions; complete sentences only. In Python, put a docstring's opening and closing quotes each on their own line, and leave the quote style to the formatter.
8. Code may keep a project's internal or coined identifiers, but human-facing explanations and docs use the conventional term instead — the term the field actually uses, which is often English. This is not a mandate to translate.
9. Inside a codebase with established conventions (upstream projects, shared repos), those conventions win over the rules above.
10. Format C, C++, Python, JavaScript, TypeScript, CSS and HTML after editing them, with `clang-format`, `ruff format` and `prettier` only, never a linter. When the project carries its own config (`.clang-format`, `ruff.toml`, `.ruff.toml`, `[tool.ruff]` in `pyproject.toml`, `.prettierrc*`, `prettier.config.*`, or a `prettier` key in `package.json`), format right away, using `git clang-format --force` on tracked C and C++ files so only the changed lines move, `clang-format -i` on a new file, `ruff format` on the Python file, and `prettier --write` on the web file, using the project's own copy when it has one. When it carries none, ask the user before formatting, and on a yes the machine-wide defaults apply (`~/.clang-format`, ruff's user config and Prettier's built-in defaults). In Claude Code a hook already does this after every edit in a project with a config.

## Git Operations

### Repo Root Resolution

Always resolve the repo root first, then use `git -C <absolute-path>` for all git commands — `cd` in compound commands can trigger permission prompts and drift, while `-C` keeps every git call explicitly targeted:

```bash
ROOT=$(git rev-parse --show-toplevel)
git -C "$ROOT" commit -m "..."
```

If `git rev-parse --show-toplevel` fails, the session CWD is not inside a git repo. List which subdirectories are:

```bash
for dir in */; do git -C "$dir" rev-parse --show-toplevel 2>/dev/null; done
```

A root is confirmed only if it contains the files being changed in this session. Never run `git add` or `git commit` against an unconfirmed root.

### Commit Messages

1. **Subject**: imperative mood, at most 50 chars, no period, no backticks.
2. **Body**: one flowing paragraph by default — multiple paragraphs only when the change genuinely carries separate concerns. American English (initialize, not initialise). Draft the body unwrapped, then pipe the full draft through `~/.claude/scripts/commit-msg-fmt.sh` — it greedy-wraps at 72 and lints against these rules; heed its warnings. Commit exactly the text the formatter printed, never a hand-wrapped or hand-checked version.
3. **Narrative**: the body is organized around why — the problem or context forms the spine, and the what emerges from it. The how lives in the diff; assume the reader reads the message alongside the code.
4. **Abstraction**: describe concepts and changes, not identifiers — the diff already shows the specifics. Name a function, variable, flag, or file only when that name is itself the subject of the change.
5. **Prose discipline** (subject and body alike): plain prose only. No backticks, no bullet lists unless truly unavoidable, no colon-style elaboration ("X: explanation"), no semicolons, no em or en dashes. Parenthetical asides are a judgment call that should almost never survive a draft.
6. **No AI attribution in any form**: no Co-Authored-By, no "Generated with" lines, no tool marks of any shape — trailer or prose. Trailers mandated by a project's convention (e.g. Signed-off-by for DCO) are allowed; they are process, not attribution.
7. **Atomic commits**: one logical change per commit. Do not bundle unrelated changes. When the user explicitly specifies how to split or bundle, follow that instruction without re-confirming.
8. **Approval gate**: before every commit, present the complete drafted message, as the formatter printed it, to the user and wait for explicit approval. No approval, no commit. Work headed for `main` needs this approval even when it was made on a new branch or in a temporary worktree. The only exceptions are standing ones a project's memory tree grants in so many words, such as an agent's own research branches.
9. **Commit implies push**: once approved and committed, push in the same motion (when the repo has a remote). Do not ask separately about pushing.

### History

The governing principle is history correctness — a linear, truthful history beats a convenient one. When a case isn't covered below, reason from this principle.

1. **Rebase first**: integrate with rebase, never with merge commits. Pulling means `git pull --rebase`.
2. **Check before building**: before working on or pushing to a repo with a remote, confirm whether a pull is needed — never let local and remote silently diverge.
3. **Rewrites are user-initiated**: a user request to modify existing commits itself authorizes the follow-up force-push. Always `--force-with-lease`, never bare `--force`.
4. **Collaborative repos**: stop and confirm before any force-push or rewrite touching a branch others may build on — even when it seems obviously right.
5. **Interactive rebase is unavailable** here. Use `git commit --fixup=<SHA>` followed by `GIT_SEQUENCE_EDITOR=: git rebase --autosquash <base>`, or amend / reset-and-recommit for simple cases.

## Document Writing

Before writing or editing any prose document, use the `report-writing` skill first. The only exceptions are agent-self-use files — memory files, inbox handoffs, instruction files such as CLAUDE.md or AGENTS.md, and implementation plans (written in English under the `plan-writing` skill) — where structure and precision are all that matter; skip the skill and any typography rules there.

## Code Review

Before committing changes that add or modify code logic, or before running formal tests or acceptance suites, run the `co-review` skill, present the findings, and wait for explicit confirmation before committing. Skip the review — straight to the commit approval gate — for prose, documentation, pure deletions or reverts, mechanical syncs, and config tweaks. When unsure which side a diff falls on (coursework under `NCKU_EE/` included), ask alongside the message draft instead of defaulting to a review.

Outside research work, ask the user before starting any review, whether at the commit gate or on demand, and run it only on their yes. If they decline, go straight to the commit approval gate. Research work runs the review without asking.

The skill runs a two-stage sequential cross-vendor gate rather than running two reviewers in parallel, and names the reviewers for each lead model family:
- **Stage 1 (primary reviewer)**: iterate with the primary reviewer until it approves.
- **Stage 2 (final reviewer)**: right before committing or launching formal tests, independently run the remaining third model family without sharing Stage 1 findings. If Stage 2 raises issues, fix the root cause, re-confirm with Stage 1 (resumed), then re-confirm with Stage 2 (resumed).

When evaluating findings:
- Identify the shared root cause before patching, and check with the user after 5 rounds without convergence within one cycle (each return from Stage 2 to Stage 1 starts a new cycle, and both reviewers' counts restart at 1).
- Prioritize design-level feedback over syntax/style ("do the right thing, rather than do things right").
- All reviewer output is advisory, but you must present findings to the user.

Use the skill on demand outside the commit flow as well (for example before executing a plan or an irreversible step).
