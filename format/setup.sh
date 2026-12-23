#!/usr/bin/env bash
set -euo pipefail

# Different formatter versions lay out the same code differently, so every
# machine installs exactly these.
RUFF_VERSION="0.17.7"
CLANG_FORMAT_VERSION="23.1.5"
PRETTIER_VERSION="3.10.3"

CLAUDE_DIR="$HOME/.claude"
RUFF_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/ruff"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

info()  { echo -e "${GREEN}[✓]${NC} $1"; }
warn()  { echo -e "${YELLOW}[!]${NC} $1"; }
error() { echo -e "${RED}[✗]${NC} $1"; exit 1; }

echo "=== Code Formatters ==="
echo ""

if ! command -v uv &>/dev/null; then
  error "Missing CLI: uv (curl -LsSf https://astral.sh/uv/install.sh | sh)"
fi

# 1. Install the pinned formatters as user-level tools
uv tool install --quiet "ruff==$RUFF_VERSION"
uv tool install --quiet "clang-format==$CLANG_FORMAT_VERSION"
info "ruff $RUFF_VERSION and clang-format $CLANG_FORMAT_VERSION installed"

bin_dir="$(uv tool dir --bin)"
case ":$PATH:" in
  *":$bin_dir:"*) ;;
  *) warn "$bin_dir is not on PATH; add it so these versions are used" ;;
esac
for tool in ruff clang-format git-clang-format; do
  found="$(command -v "$tool" || true)"
  if [ -n "$found" ] && [ "$found" != "$bin_dir/$tool" ]; then
    warn "$tool resolves to $found, ahead of the pinned $bin_dir/$tool"
  fi
done

# Prettier needs Node, which a machine without web work may not have. The
# user-level prefix avoids root and puts it next to the other two.
if command -v npm &>/dev/null; then
  npm install --global --silent --prefix "$HOME/.local" \
    "prettier@$PRETTIER_VERSION"
  info "prettier $PRETTIER_VERSION installed"
  found="$(command -v prettier || true)"
  if [ "$found" != "$HOME/.local/bin/prettier" ]; then
    warn "prettier resolves to ${found:-nothing}, not $HOME/.local/bin/prettier"
  fi
else
  warn "npm not found; prettier skipped"
fi

# 2. Install the machine-wide defaults, used only where a project has none.
# A file that already differs may be someone's deliberate choice, so it is
# reported instead of overwritten.
install_default() {
  local src="$1" dest="$2"
  mkdir -p "$(dirname "$dest")"
  if [ ! -e "$dest" ]; then
    cp "$src" "$dest"
    info "Default installed → $dest"
  elif cmp -s "$src" "$dest"; then
    info "Default already current → $dest"
  else
    warn "$dest differs from $src; left as is"
  fi
}

install_default "$SCRIPT_DIR/clang-format" "$HOME/.clang-format"
install_default "$SCRIPT_DIR/ruff.toml" "$RUFF_CONFIG_DIR/ruff.toml"

# 3. Install the Claude Code hook and register it in settings.json
mkdir -p "$CLAUDE_DIR/hooks"
cp "$SCRIPT_DIR/hooks/format-on-edit.py" "$CLAUDE_DIR/hooks/"
chmod +x "$CLAUDE_DIR/hooks/format-on-edit.py"
python3 - "$CLAUDE_DIR/settings.json" \
  "$CLAUDE_DIR/hooks/format-on-edit.py" <<'EOF'
import json, os, shlex, sys

path, cmd = sys.argv[1], shlex.quote(sys.argv[2])
data = {}
if os.path.exists(path):
    with open(path) as f:
        data = json.load(f)
entries = data.setdefault("hooks", {}).setdefault("PostToolUse", [])
# Filter at hook level so hooks grouped in the same entry survive, and reruns
# converge instead of piling up.
for e in entries:
    e["hooks"] = [h for h in e.get("hooks", [])
                  if "format-on-edit" not in h.get("command", "")]
entries[:] = [e for e in entries if e.get("hooks")]
entries.append({
    "matcher": "Edit|MultiEdit|Write",
    "hooks": [{"type": "command", "command": cmd, "timeout": 30}],
})
with open(path, "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
EOF
info "Hook installed and registered → $CLAUDE_DIR/hooks/format-on-edit.py"
