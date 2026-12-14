#!/usr/bin/env bash
set -euo pipefail

CLAUDE_DIR="$HOME/.claude"
SKILLS_DIR="$CLAUDE_DIR/skills"
GEMINI_CONFIG_DIR="$HOME/.gemini/config"
GEMINI_SKILLS_DIR="$GEMINI_CONFIG_DIR/skills"
CODEX_DIR="$HOME/.codex"
CODEX_SKILLS_DIR="$CODEX_DIR/skills"
CLAUDE_MD="$CLAUDE_DIR/CLAUDE.md"
AGENTS_DIR="$HOME/.agents"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MARKER="# === Multi-Agent Workflow (auto-installed) ==="
SHARED_IMPORT="@~/.agents/AGENTS.md"
POINTER_HEADING="## Shared rules — read first"
RETIRED_SKILLS=(codex-review antigravity-review)

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

info()  { echo -e "${GREEN}[✓]${NC} $1"; }
warn()  { echo -e "${YELLOW}[!]${NC} $1"; }
error() { echo -e "${RED}[✗]${NC} $1"; exit 1; }

echo "=== Claude Code Multi-Agent Workflow Installer ==="
echo ""

# 1. Check prerequisites
if ! command -v codex &>/dev/null; then
  warn "Missing CLI: codex"
  echo "  Install with the official standalone installer (no root required):"
  echo "    curl -fsSL https://chatgpt.com/codex/install.sh | sh"
  echo ""
  warn "Continuing — install codex before first use."
  echo ""
fi

if ! command -v agy &>/dev/null; then
  warn "Missing optional CLI: agy (needed by co-review for Antigravity)"
  echo "  curl -fsSL https://antigravity.google/cli/install.sh | bash"
  echo ""
fi

# 2. Install all skills (discover every SKILL.md under skills/)
install_skills() {
  local dest="$1"
  local prune_retired="${2:-0}"
  local rules="${3:-}"
  if [ "$prune_retired" -eq 1 ]; then
    local keep_retired=0
    if [ -f "$rules" ] && grep -qE '(codex|antigravity)-review' "$rules"; then
      keep_retired=1
    fi
    for old in "${RETIRED_SKILLS[@]}"; do
      if [ -d "$dest/$old" ]; then
        if [ "$keep_retired" -eq 1 ]; then
          warn "Keeping $dest/$old ($rules still references it; migrate to /co-review)"
        else
          rm -rf "$dest/$old"
        fi
      fi
    done
  fi
  for skill_dir in "$SCRIPT_DIR"/skills/*/; do
    [ -f "$skill_dir/SKILL.md" ] || continue
    skill_name=$(basename "$skill_dir")
    mkdir -p "$dest/$skill_name"
    cp "$skill_dir/SKILL.md" "$dest/$skill_name/SKILL.md"
  done
  info "Skills installed → $dest"
}

# Codex and Antigravity have no import mechanism, so their rule files get a
# section telling them to read the shared rules. Only the section is added;
# whatever else the file holds belongs to this machine and stays untouched.
add_shared_pointer() {
  local rules="$1" snippet="$2" title="$3"
  if [ -f "$rules" ] && grep -qF "$POINTER_HEADING" "$rules"; then
    info "Shared rules pointer already present → $rules"
    return
  fi
  mkdir -p "$(dirname "$rules")"
  python3 - "$rules" "$snippet" "$title" "$HOME" <<'EOF'
import os, sys

rules, snippet, title, home = sys.argv[1:]
with open(snippet) as f:
    section = f.read().replace("$HOME", home).rstrip("\n") + "\n"
text = ""
if os.path.exists(rules):
    with open(rules) as f:
        text = f.read()
lines = text.splitlines(keepends=True)
if lines and lines[0].startswith("# "):
    head, rest = lines[0], "".join(lines[1:]).lstrip("\n")
else:
    head, rest = title + "\n", text.lstrip("\n")
out = head + "\n" + section
if rest:
    out += "\n" + rest
with open(rules, "w") as f:
    f.write(out)
EOF
  info "Shared rules pointer added → $rules"
}

install_skills "$SKILLS_DIR" 1 "$CLAUDE_MD"
if [ -d "$HOME/.gemini" ] || command -v agy &>/dev/null; then
  install_skills "$GEMINI_SKILLS_DIR" 0
  add_shared_pointer "$GEMINI_CONFIG_DIR/AGENTS.md" \
    "$SCRIPT_DIR/antigravity-AGENTS.md.snippet" "# Antigravity — Global Rules"
fi
if [ -d "$CODEX_DIR" ] || command -v codex &>/dev/null; then
  install_skills "$CODEX_SKILLS_DIR" 0
  add_shared_pointer "$CODEX_DIR/AGENTS.md" \
    "$SCRIPT_DIR/codex-AGENTS.md.snippet" "# Codex — Global Rules"
fi

# 3. Install the shared rules every agent reads
mkdir -p "$AGENTS_DIR"
cp "$SCRIPT_DIR/AGENTS.md" "$AGENTS_DIR/AGENTS.md"
info "Shared rules installed → $AGENTS_DIR/AGENTS.md"

# 4. Install helper scripts
mkdir -p "$CLAUDE_DIR/scripts"
cp "$SCRIPT_DIR/scripts/commit-msg-fmt.sh" "$CLAUDE_DIR/scripts/"
cp "$SCRIPT_DIR/scripts/agy-review.py" "$CLAUDE_DIR/scripts/"
chmod +x "$CLAUDE_DIR/scripts/commit-msg-fmt.sh" \
  "$CLAUDE_DIR/scripts/agy-review.py"
info "Helper scripts installed → $CLAUDE_DIR/scripts"

# 5. Install hooks and register them in settings.json (idempotent)
mkdir -p "$CLAUDE_DIR/hooks"
cp "$SCRIPT_DIR/hooks/memory-tidy-reminder.py" "$CLAUDE_DIR/hooks/"
chmod +x "$CLAUDE_DIR/hooks/memory-tidy-reminder.py"
python3 - "$CLAUDE_DIR/settings.json" \
  "$CLAUDE_DIR/hooks/memory-tidy-reminder.py" <<'EOF'
import json, os, shlex, sys

path, cmd = sys.argv[1], shlex.quote(sys.argv[2])
data = {}
if os.path.exists(path):
    with open(path) as f:
        data = json.load(f)
entries = data.setdefault("hooks", {}).setdefault("SessionStart", [])
# Drop registrations left by older kit versions (renamed or unquoted
# variants of the same hook) so reruns converge instead of piling up.
# Filter at hook level so hooks grouped in the same entry survive.
for e in entries:
    e["hooks"] = [h for h in e.get("hooks", [])
                  if "memory-tidy-reminder" not in h.get("command", "")]
entries[:] = [e for e in entries if e.get("hooks")]
entries.append(
    {"hooks": [{"type": "command", "command": cmd, "timeout": 10}]})
with open(path, "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
EOF
info "Hooks installed and registered → $CLAUDE_DIR/hooks"

# 6. Append CLAUDE.md snippet (idempotent)
# Rules from an older kit version carry the full rulebook inline. Appending
# the new snippet next to them would load every shared rule twice, so they
# are left for a manual swap instead.
if grep -qF "$SHARED_IMPORT" "$CLAUDE_MD" 2>/dev/null; then
  warn "CLAUDE.md already imports the shared rules — skipping"
elif grep -qF "$MARKER" "$CLAUDE_MD" 2>/dev/null \
  || grep -qE '^## Code Review$' "$CLAUDE_MD" 2>/dev/null; then
  warn "CLAUDE.md holds rules from an older kit version"
  echo "  Replace them by hand with $SCRIPT_DIR/CLAUDE.md.snippet"
else
  printf '\n' >> "$CLAUDE_MD"
  cat "$SCRIPT_DIR/CLAUDE.md.snippet" >> "$CLAUDE_MD"
  info "CLAUDE.md rules appended → $CLAUDE_MD"
fi
if grep -qE '(codex|antigravity)-review' "$CLAUDE_MD" 2>/dev/null; then
  warn "$CLAUDE_MD still names a retired review skill"
  echo "  Switch it to co-review, then re-run setup.sh to prune the old skills"
fi

# 7. Auth and API key instructions
echo ""
echo "=== Auth Required ==="
echo ""
echo "Codex — store via codex login (keeps key out of shell profile):"
echo "  echo \"sk-proj-...\" | codex login --with-api-key"
echo "  → Get key: https://platform.openai.com/api-keys"
echo ""
info "Done. Open a new Claude Code session to activate."
