#!/bin/bash
# ============================================================
# Claude Code Sandbox — One-Time Setup
#
# Run this once:  bash setup.sh
# After setup:    clauded REPONAME
#
# Requires: macOS, Docker (OrbStack or Docker Desktop),
#           Claude Code CLI (authenticated), Node.js 18+
# ============================================================
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo ""
echo "🔧 Claude Code Sandbox Setup"
echo "=============================="
echo ""

# --- Check prerequisites ---
echo "Checking prerequisites..."

if [[ "$(uname)" != "Darwin" ]]; then
    echo "❌ This setup currently supports macOS only (uses macOS Keychain for credentials)."
    exit 1
fi
echo "  ✅ macOS detected"

if ! command -v docker &>/dev/null; then
    echo "❌ Docker not found."
    echo "   Install OrbStack (https://orbstack.dev) or Docker Desktop."
    exit 1
fi

if ! docker info &>/dev/null 2>&1; then
    echo "❌ Docker is installed but not running. Start OrbStack or Docker Desktop."
    exit 1
fi
echo "  ✅ Docker available and running"

if ! command -v claude &>/dev/null; then
    echo "❌ Claude Code CLI not found."
    echo "   Install with: npm install -g @anthropic-ai/claude-code"
    exit 1
fi
echo "  ✅ Claude Code CLI installed ($(claude --version))"

if ! security find-generic-password -s "Claude Code-credentials" -w &>/dev/null; then
    echo "❌ No Claude credentials found in macOS Keychain."
    echo "   Run 'claude' on your Mac and complete the login first."
    exit 1
fi
echo "  ✅ Claude credentials found in Keychain"

if ! command -v node &>/dev/null; then
    echo "❌ Node.js not found. Install from https://nodejs.org"
    exit 1
fi
echo "  ✅ Node.js installed ($(node --version))"

echo ""

# --- Install devcontainer CLI ---
if ! command -v devcontainer &>/dev/null; then
    echo "📦 Installing devcontainer CLI..."
    npm install -g @devcontainers/cli
    echo "  ✅ devcontainer CLI installed"
else
    echo "✅ devcontainer CLI already installed"
fi

echo ""

# --- Create config directory ---
echo "📁 Creating config directory at ~/.claude-devcontainer/"
mkdir -p ~/.claude-devcontainer

# --- Copy config files ---
cp "$SCRIPT_DIR/Dockerfile" ~/.claude-devcontainer/Dockerfile
echo "  ✅ Dockerfile"

cp "$SCRIPT_DIR/init-firewall.sh" ~/.claude-devcontainer/init-firewall.sh
chmod +x ~/.claude-devcontainer/init-firewall.sh
echo "  ✅ Firewall script"

cp "$SCRIPT_DIR/devcontainer.json" ~/.claude-devcontainer/devcontainer.json
echo "  ✅ devcontainer.json"

# --- Create launcher script ---
mkdir -p ~/.local/bin

cat > ~/.local/bin/clauded << 'LAUNCHER'
#!/bin/bash
set -e

DEVCONTAINER_SRC="$HOME/.claude-devcontainer"
DEFAULT_REPO_DIR="${CLAUDE_SANDBOX_REPO_DIR:-$HOME/Developer}"

# --- Parse arguments ---
SKIP_PERMISSIONS=true
POSITIONAL_ARGS=()

for arg in "$@"; do
    case $arg in
        --no-skip)
            SKIP_PERMISSIONS=false
            ;;
        --help|-h)
            echo "Usage: clauded [REPO_NAME_OR_PATH] [--no-skip]"
            echo ""
            echo "Launch Claude Code in a sandboxed Docker container."
            echo ""
            echo "Arguments:"
            echo "  REPO_NAME_OR_PATH  Repo name (looked up in \$CLAUDE_SANDBOX_REPO_DIR)"
            echo "                     or full path to a directory. Defaults to current dir."
            echo ""
            echo "Options:"
            echo "  --no-skip          Run with normal permission prompts (no --dangerously-skip-permissions)"
            echo "  --help, -h         Show this help"
            echo ""
            echo "Environment:"
            echo "  CLAUDE_SANDBOX_REPO_DIR  Directory to look up repos by name (default: ~/Developer)"
            exit 0
            ;;
        *)
            POSITIONAL_ARGS+=("$arg")
            ;;
    esac
done

# --- Determine target directory ---
if [ ${#POSITIONAL_ARGS[@]} -eq 0 ]; then
    TARGET_DIR="$(pwd)"
elif [ -d "${POSITIONAL_ARGS[0]}" ]; then
    TARGET_DIR="$(cd "${POSITIONAL_ARGS[0]}" && pwd)"
elif [ -d "$DEFAULT_REPO_DIR/${POSITIONAL_ARGS[0]}" ]; then
    TARGET_DIR="$DEFAULT_REPO_DIR/${POSITIONAL_ARGS[0]}"
else
    echo "❌ Directory not found: ${POSITIONAL_ARGS[0]}"
    echo "   Checked:"
    echo "     ${POSITIONAL_ARGS[0]}"
    echo "     $DEFAULT_REPO_DIR/${POSITIONAL_ARGS[0]}"
    echo ""
    echo "   Set CLAUDE_SANDBOX_REPO_DIR to change the lookup directory."
    exit 1
fi

REPO_NAME=$(basename "$TARGET_DIR")
echo ""
echo "🔒 Claude Code Sandbox: $REPO_NAME"
echo "   Source: $TARGET_DIR"
echo ""

# --- Copy devcontainer config into repo ---
mkdir -p "$TARGET_DIR/.devcontainer"
cp "$DEVCONTAINER_SRC/Dockerfile" "$TARGET_DIR/.devcontainer/"
cp "$DEVCONTAINER_SRC/devcontainer.json" "$TARGET_DIR/.devcontainer/"
cp "$DEVCONTAINER_SRC/init-firewall.sh" "$TARGET_DIR/.devcontainer/"

# --- Start container ---
echo "🐳 Starting container..."
OUTPUT=$(devcontainer up --workspace-folder "$TARGET_DIR" 2>&1)
OUTCOME=$(echo "$OUTPUT" | tail -1 | grep -o '"outcome":"[^"]*"' | cut -d'"' -f4)

if [ "$OUTCOME" != "success" ]; then
    echo "❌ Container failed to start:"
    echo "$OUTPUT"
    exit 1
fi
echo "   Container running"

# --- Get container ID ---
CONTAINER_ID=$(docker ps -q -f label=devcontainer.local_folder="$TARGET_DIR")
if [ -z "$CONTAINER_ID" ]; then
    echo "❌ Could not find running container"
    exit 1
fi

# --- Inject credentials from macOS Keychain ---
echo "🔑 Injecting credentials..."
CREDS=$(security find-generic-password -s "Claude Code-credentials" -w 2>/dev/null)
if [ -z "$CREDS" ]; then
    echo "❌ No Claude credentials found in macOS Keychain."
    echo "   Run 'claude' on your Mac and complete login first."
    exit 1
fi
echo "$CREDS" | docker exec -i "$CONTAINER_ID" bash -c \
    'mkdir -p /home/node/.claude && tee /home/node/.claude/.credentials.json > /dev/null'
echo "   Credentials injected"

# --- Verify firewall ---
FIREWALL_CHECK=$(docker exec "$CONTAINER_ID" sudo iptables -L OUTPUT -n 2>/dev/null | tail -1)
if echo "$FIREWALL_CHECK" | grep -q "DROP"; then
    echo "🛡️  Firewall active (default-deny)"
else
    echo "⚠️  Firewall not active — running with full network access"
fi

# --- Launch Claude ---
echo ""
if [ "$SKIP_PERMISSIONS" = true ]; then
    echo "🚀 Launching Claude Code (sandboxed + permissions bypassed)..."
    echo ""
    docker exec -it "$CONTAINER_ID" bash -c "cd /workspaces/$REPO_NAME && claude --dangerously-skip-permissions"
else
    echo "🚀 Launching Claude Code (sandboxed, normal permissions)..."
    echo ""
    docker exec -it "$CONTAINER_ID" bash -c "cd /workspaces/$REPO_NAME && claude"
fi
LAUNCHER

chmod +x ~/.local/bin/clauded
echo "  ✅ clauded launcher installed"

# --- Add to PATH ---
if ! grep -q 'local/bin' ~/.zshrc 2>/dev/null; then
    echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
    echo "  ✅ Added ~/.local/bin to PATH in ~/.zshrc"
else
    echo "  ✅ ~/.local/bin already in PATH"
fi

# --- Pre-build the Docker image ---
echo ""
echo "🏗️  Pre-building Docker image (this may take ~30 seconds the first time)..."
TEMP_DIR=$(mktemp -d)
mkdir -p "$TEMP_DIR/.devcontainer"
cp ~/.claude-devcontainer/* "$TEMP_DIR/.devcontainer/"
docker build -t claude-sandbox-base -f "$TEMP_DIR/.devcontainer/Dockerfile" "$TEMP_DIR/.devcontainer" 2>&1 | tail -1
rm -rf "$TEMP_DIR"
echo "  ✅ Image built"

echo ""
echo "=============================="
echo "✅ Setup complete!"
echo ""
echo "Usage:"
echo "  clauded REPONAME           Launch sandboxed Claude on \$CLAUDE_SANDBOX_REPO_DIR/REPONAME"
echo "  clauded /path/to/repo      Launch on any repo by path"
echo "  clauded                    Launch on current directory"
echo "  clauded REPO --no-skip     Launch with normal permission prompts"
echo "  clauded --help             Show all options"
echo ""
echo "Default repo directory: ~/Developer"
echo "Change with:  export CLAUDE_SANDBOX_REPO_DIR=\"\$HOME/your/path\""
echo ""
echo "⚠️  Open a new terminal tab (or run 'source ~/.zshrc') before first use."
echo ""
