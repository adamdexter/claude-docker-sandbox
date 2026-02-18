# Claude Code Sandbox Kit

Run `claude --dangerously-skip-permissions` safely inside an isolated Docker container with a network firewall, filesystem isolation, and automatic credential injection.

One command to launch:

```bash
clauded my-repo
```

## Why this exists

Claude Code's `--dangerously-skip-permissions` flag lets Claude work autonomously — no more stopping to approve `mkdir` or `git status`. But running it directly on your machine means Claude has full access to your filesystem, network, and credentials. That's a bad idea.

This kit wraps Claude Code in a Docker devcontainer that provides:

- **Filesystem isolation** — only the target repo is mounted, not your home directory
- **Network firewall** — default-deny iptables rules, only Anthropic API / GitHub / npm / PyPI are reachable
- **Non-root user** — Claude runs as `node` (UID 1000), not root
- **Automatic credential injection** — pulls your OAuth token from macOS Keychain each launch (nothing stored on disk)

## Quick start

```bash
# Clone this repo
git clone https://github.com/YOUR_USERNAME/claude-code-sandbox.git
cd claude-code-sandbox

# One-time setup (~2 minutes)
bash setup.sh

# Open a new terminal, then:
clauded my-repo
```

## Requirements

- **macOS** (Apple Silicon or Intel) — uses macOS Keychain for credential injection
- **Docker** — via [OrbStack](https://orbstack.dev) (recommended) or [Docker Desktop](https://www.docker.com/products/docker-desktop/)
- **Claude Code CLI** — installed and authenticated (`npm install -g @anthropic-ai/claude-code`)
- **Node.js 18+** — for the devcontainer CLI

## Usage

```bash
# Launch on a repo by name (checks current dir, then $CLAUDE_SANDBOX_REPO_DIR)
clauded my-repo

# Launch on a repo by path
clauded ~/projects/my-repo

# Launch on current directory
cd ~/projects/my-repo
clauded

# Launch sandboxed but WITH normal permission prompts
clauded my-repo --no-skip
```

### Default repo directory

By default, `clauded` looks for repos in `~/Developer`. Set `CLAUDE_SANDBOX_REPO_DIR` in your shell profile to change this:

```bash
# In ~/.zshrc or ~/.bashrc
export CLAUDE_SANDBOX_REPO_DIR="$HOME/projects"
```

## Security model

| Layer | Protection |
|-------|-----------|
| Filesystem | Only the target repo is mounted at `/workspaces/repo-name` |
| Network | iptables default-deny; only allowlisted domains reachable |
| User | Runs as `node` (non-root, UID 1000) |
| Credentials | OAuth token injected per-session from macOS Keychain |
| Host | No access to your home directory, other repos, or system files |

### Verify security

From a second terminal while Claude is running:

```bash
docker exec -it $(docker ps -q --latest) bash

# Firewall active? (should show DROP)
sudo iptables -L OUTPUT -n | tail -1

# Random sites blocked?
curl -s --max-time 5 https://example.com && echo "NOT BLOCKED" || echo "✅ Blocked"

# Host filesystem isolated?
ls /Users 2>/dev/null && echo "HOST VISIBLE" || echo "✅ Isolated"
```

### Allowed network destinations

| Domain | Purpose |
|--------|---------|
| api.anthropic.com | Claude API |
| statsig.anthropic.com | Claude telemetry |
| sentry.io | Error reporting |
| github.com, api.github.com | Git operations |
| raw.githubusercontent.com | Raw file access |
| objects.githubusercontent.com | Git LFS / releases |
| registry.npmjs.org | npm packages |
| pypi.org, files.pythonhosted.org | Python packages |

Everything else is blocked. DNS (port 53) and SSH (port 22) are allowed for git and domain resolution.

### Adding custom domains

Edit `~/.claude-devcontainer/init-firewall.sh` and add before the `DROP` rule:

```bash
allow_domain "your.domain.com"
```

Common additions: `registry.yarnpkg.com` (Yarn), `rubygems.org` (Ruby), `crates.io` / `static.crates.io` (Rust), `dl.google.com` (Chrome/Puppeteer).

## What's in this repo

| File | Purpose |
|------|---------|
| `setup.sh` | One-time installer — creates all configs and the `clauded` command |
| `Dockerfile` | Container image: node:20 + claude-code + sudo + iptables |
| `devcontainer.json` | Container settings: non-root user, NET_ADMIN, firewall on startup |
| `init-firewall.sh` | Default-deny network firewall with domain allowlist |
| `HOWTO.md` | Detailed walkthrough with troubleshooting guide |
| `CLAUDE.md` | Architecture and gotchas for AI assistants working on this setup |

## Security limitations

Be aware of these inherent limitations:

1. **Credentials are inside the container.** Claude's OAuth token is injected for the session. A prompt injection could theoretically exfiltrate it via DNS queries.
2. **Git credentials.** If the repo has git remotes, Claude can push to branches. Use a `CLAUDE.md` in your repo to restrict Claude to feature branches only.
3. **DNS exfiltration.** Data can be encoded in DNS queries. This is inherent to any setup that allows DNS.
4. **IP resolution at startup.** The firewall resolves domain IPs when the container starts. If a CDN rotates IPs later, new IPs won't be allowlisted (rarely matters in practice).

Anthropic's own docs acknowledge these limitations: _"devcontainers don't prevent a malicious project from exfiltrating anything accessible in the devcontainer including Claude Code credentials."_

## How this aligns with Anthropic's guidance

This setup follows the officially recommended approach from:
- [Claude Code Security](https://code.claude.com/docs/en/security) — devcontainers for isolation
- [Development Containers](https://code.claude.com/docs/en/devcontainer) — reference devcontainer with firewall

The main addition is automatic macOS Keychain credential injection, since the official setup assumes VS Code handles authentication.

## Troubleshooting

See [HOWTO.md](HOWTO.md) for a comprehensive troubleshooting guide covering every issue we encountered during development.

## Contributing

Issues and PRs welcome. If you find a domain that needs to be in the default allowlist, or a gotcha not documented here, please open an issue.

## License

MIT
