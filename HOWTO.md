# How to Set Up and Use the Claude Code Sandbox

This guide walks you through everything from scratch. Every gotcha listed here was discovered through real debugging.

---

## Prerequisites

Before starting, make sure you have:

1. **OrbStack** or **Docker Desktop** installed and running. [OrbStack](https://orbstack.dev) is recommended on Apple Silicon for better performance (VirtioFS + Apple Virtualization.framework).
2. **Claude Code CLI** installed and authenticated on your Mac:
   ```bash
   npm install -g @anthropic-ai/claude-code
   claude   # complete the login if you haven't already
   ```
3. **Node.js 18+** installed (check with `node --version`)

Verify Claude works on your Mac before doing anything else:
```bash
claude -p "say hello"
```
If that doesn't respond, fix your local Claude install first.

---

## Setup (One Time)

### Option A: Automated (recommended)

```bash
git clone https://github.com/YOUR_USERNAME/claude-code-sandbox.git
cd claude-code-sandbox
bash setup.sh
```

This checks prerequisites, creates all configs, installs the `clauded` command, and pre-builds the Docker image. Open a new terminal tab afterward (or `source ~/.zshrc`).

### Option B: Manual

If you prefer to understand each step, here's what `setup.sh` does:

#### 1. Install the devcontainer CLI

```bash
npm install -g @devcontainers/cli
```

#### 2. Create the config directory

```bash
mkdir -p ~/.claude-devcontainer
```

#### 3. Create the Dockerfile

Copy `Dockerfile` from this repo to `~/.claude-devcontainer/Dockerfile`.

**Why this specific Dockerfile:**
- `node:20-bookworm` already has a user called `node` with UID/GID 1000. Do NOT try to create another user with GID 1000 — it will fail with "GID already exists."
- `sudo` is needed so the `node` user can run `iptables` for the firewall.
- `iptables` and `dnsutils` are for the firewall script (`dnsutils` provides `dig` for DNS resolution).
- Keep it minimal. Every extra package is attack surface.

#### 4. Create the firewall script

Copy `init-firewall.sh` from this repo to `~/.claude-devcontainer/init-firewall.sh`, then:

```bash
chmod +x ~/.claude-devcontainer/init-firewall.sh
```

#### 5. Create the devcontainer.json

Copy `devcontainer.json` from this repo to `~/.claude-devcontainer/devcontainer.json`.

**Critical details:**
- `capAdd: ["NET_ADMIN"]` is required for `iptables`. Without it, the firewall script fails with "Permission denied."
- The devcontainer CLI mounts repos at `/workspaces/REPONAME`, not `/workspace`.
- The `postStartCommand` uses `${localWorkspaceFolderBasename}` to resolve the repo path dynamically.

#### 6. Install the launcher script

Copy the `clauded` script from `setup.sh` (or extract it manually) to `~/.local/bin/clauded`:

```bash
mkdir -p ~/.local/bin
chmod +x ~/.local/bin/clauded
```

#### 7. Add to PATH

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
source ~/.zshrc
```

---

## Configuring your default repo directory

The `clauded` launcher looks for repos by name in a default directory. Set `CLAUDE_SANDBOX_REPO_DIR` in your `~/.zshrc`:

```bash
export CLAUDE_SANDBOX_REPO_DIR="$HOME/projects"
```

If not set, it defaults to `~/Developer`. You can always pass a full path instead:

```bash
clauded ~/some/other/path/my-repo
```

---

## Daily Usage

### Launch Claude on a repo

```bash
# By name (looks in $CLAUDE_SANDBOX_REPO_DIR)
clauded my-repo

# By full path
clauded ~/projects/my-repo

# Current directory
cd ~/projects/my-repo
clauded

# Sandboxed but with normal permission prompts (no --dangerously-skip-permissions)
clauded my-repo --no-skip
```

### What happens when you run `clauded`

1. Copies devcontainer config into the repo's `.devcontainer/` directory
2. Starts (or reuses) the Docker container via the devcontainer CLI
3. The container applies the firewall on startup (via `postStartCommand`)
4. Extracts your Claude OAuth token from macOS Keychain
5. Injects the token into the container
6. Launches `claude --dangerously-skip-permissions` inside the container

### Verify security (from a second terminal)

```bash
docker exec -it $(docker ps -q --latest) bash

# Firewall active?
sudo iptables -L OUTPUT -n | tail -1
# Expected: DROP  0  --  0.0.0.0/0  0.0.0.0/0

# Random sites blocked?
curl -s --max-time 5 https://example.com && echo "NOT BLOCKED" || echo "✅ Blocked"

# Anthropic API reachable?
curl -s --max-time 5 https://api.anthropic.com && echo "✅ Reachable" || echo "BLOCKED"

# Host filesystem isolated?
ls /Users 2>/dev/null && echo "HOST VISIBLE" || echo "✅ Isolated"

# Running as non-root?
whoami
# Expected: node

# Only target repo mounted?
ls /workspaces/
```

### Stop the container

```bash
docker stop $(docker ps -q --latest)
```

### Clean up everything

```bash
# Stop and remove all devcontainers
docker ps -q -f label=devcontainer.local_folder | xargs -r docker stop
docker ps -aq -f label=devcontainer.local_folder | xargs -r docker rm

# Remove volumes
docker volume rm claude-code-config 2>/dev/null

# Remove images
docker images -q "vsc-*" | xargs -r docker rmi
```

---

## Recommended: Add a CLAUDE.md to your repos

For repos where Claude will work autonomously, create a `CLAUDE.md` at the repo root with instructions:

```markdown
# Project Instructions for Claude

## Workflow
- Read existing code before making changes
- Make small, incremental changes
- Run tests after each change
- Create/update documentation as you go
- Commit to a feature branch, never to main

## Testing
- Run tests after each meaningful change
- If tests fail, fix them before moving on
- Add tests for new functionality

## Git Conventions
- Use conventional commits (feat:, fix:, docs:, test:, refactor:)
- Commit frequently with descriptive messages
- Work on branch: claude/[task-description]

## Boundaries
- Do NOT modify .env or any secrets files
- Do NOT push to main or master
- Do NOT delete files without explicit instruction
```

---

## Troubleshooting

### "GID 1000 already exists" during Docker build

The `node:20-bookworm` image already has a `node` user with GID 1000. Don't create a custom user. Use `USER node` in the Dockerfile.

### Firewall script says "Permission denied"

The `devcontainer.json` is missing `"capAdd": ["NET_ADMIN"]`. Add it and rebuild:
```bash
devcontainer up --workspace-folder PATH --remove-existing-container
```

### Firewall script says "No such file or directory"

The devcontainer CLI mounts repos at `/workspaces/REPONAME`, not `/workspace`. Check:
```bash
ls /workspaces/
```

### `claude` hangs silently inside the container

This is almost always a **credential injection issue**. Claude stores OAuth tokens in the macOS Keychain, not in `~/.claude/`. The container can't access the Keychain directly, so credentials must be injected.

The `clauded` launcher handles this automatically. If you're running manually:
```bash
# From your Mac (not inside the container):
security find-generic-password -s "Claude Code-credentials" -w > /tmp/claude-creds.json
docker exec -i CONTAINER_ID bash -c 'mkdir -p /home/node/.claude && tee /home/node/.claude/.credentials.json > /dev/null' < /tmp/claude-creds.json
rm /tmp/claude-creds.json
```

Things that do NOT work for auth inside the container:
- `BROWSER=echo claude` — doesn't print a URL
- `docker cp ~/.claude/. container:/home/node/.claude/` — copies config but NOT the OAuth token (it's in Keychain, not on disk)
- `claude --debug` — also hangs with no output

### `claude` exits instantly with no output

Same as above — missing or unreadable credentials. Check:
```bash
cat /home/node/.claude/.credentials.json | head -c 50
```
Should show JSON starting with `{"claudeAiOauth":...`.

### `devcontainer exec` says "executable file not found"

You need to specify the command:
```bash
devcontainer exec --workspace-folder PATH bash
```

### Container keeps using old config

Force a fresh rebuild:
```bash
devcontainer up --workspace-folder PATH --remove-existing-container
```

### `cat >` command produces no output

Normal. `cat` with heredoc (`<< 'TAG'`) silently writes the file. Verify with:
```bash
cat ~/.claude-devcontainer/Dockerfile
```

### Need to add a domain to the firewall

Edit `~/.claude-devcontainer/init-firewall.sh` and add before the DROP rule:
```bash
allow_domain "your.domain.com"
```
Then recopy and restart:
```bash
cp ~/.claude-devcontainer/init-firewall.sh ~/path/to/repo/.devcontainer/
devcontainer up --workspace-folder ~/path/to/repo --remove-existing-container
```

---

## Background: Why not just use the permissions allowlist?

Claude Code supports a `settings.json` with allowed commands:
```json
{ "permissions": { "allow": ["Bash(git:*)", "Bash(ls:*)", ...] } }
```

This helps with common commands but has limitations:
- Edge cases always slip through (commands with pipes, unusual flags, etc.)
- You still get interrupted for anything not explicitly listed
- Anthropic's security docs warn against allowing `curl`, `wget`, `docker`, and other commands that can fetch arbitrary content or escape boundaries

The container approach is the [officially recommended solution](https://code.claude.com/docs/en/devcontainer) for running `--dangerously-skip-permissions` — it makes the flag safe by limiting what "dangerous" can actually do.
