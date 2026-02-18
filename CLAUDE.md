# Claude Code Sandbox — Notes for AI Assistants

This file documents the architecture, gotchas, and debugging knowledge for running Claude Code with `--dangerously-skip-permissions` inside a Docker devcontainer. If you're helping someone modify, debug, or extend this setup, read this first.

---

## Architecture

```
Host (macOS)
├── ~/.claude-devcontainer/           # Source config templates
│   ├── Dockerfile
│   ├── devcontainer.json
│   └── init-firewall.sh
├── ~/.local/bin/clauded              # Launcher script
└── $CLAUDE_SANDBOX_REPO_DIR/REPO/    # User's repos (default: ~/Developer)
    └── .devcontainer/                # Copied from templates per-repo
        ├── Dockerfile
        ├── devcontainer.json
        └── init-firewall.sh

Docker Container
├── /workspaces/REPONAME/             # Mounted repo (ONLY this repo)
├── /home/node/.claude/               # Docker volume (persists config)
│   └── .credentials.json             # Injected from macOS Keychain each launch
└── Firewall: default-deny, allowlisted domains only
```

## Critical Gotchas (Learned the Hard Way)

### 1. node:20-bookworm has an existing user at UID/GID 1000
The image ships with a `node` user (UID 1000, GID 1000). Do NOT try to create a new user with `groupadd --gid 1000` — it fails with "GID already exists." Just use `USER node`.

### 2. Devcontainer CLI mounts at /workspaces/REPONAME, not /workspace
The `devcontainer up` command mounts the repo at `/workspaces/<folder-basename>`. The Dockerfile's `WORKDIR /workspace` is irrelevant for path resolution. All paths in scripts must account for this. The `devcontainer.json` uses `${localWorkspaceFolderBasename}` to resolve dynamically.

### 3. Claude OAuth lives in macOS Keychain, NOT in ~/.claude/
On macOS, Claude Code stores its OAuth token in the system Keychain under the service name `"Claude Code-credentials"` (note the space and capital C). The `~/.claude/` directory contains config, history, and caches — but NOT the auth token. Copying `~/.claude/` into the container does NOT authenticate Claude.

**To extract:**
```bash
security find-generic-password -s "Claude Code-credentials" -w
```

**To inject into container:**
```bash
echo "$CREDS" | docker exec -i CONTAINER_ID bash -c \
  'mkdir -p /home/node/.claude && tee /home/node/.claude/.credentials.json > /dev/null'
```

### 4. Claude hangs silently when credentials are missing
If Claude Code can't find valid credentials, it tries to open a browser for OAuth. Inside a container with no browser and no display, this manifests as a silent hang — no error message, no output, just nothing. The fix is always credential injection.

Things that do NOT work for auth inside the container:
- `claude login --method api-key` — not a valid flag (at least as of v2.1.x)
- `BROWSER=echo claude` — doesn't reliably print a URL
- `docker cp ~/.claude/. container:/home/node/.claude/` — copies config but NOT the OAuth token
- `claude --debug` — also hangs with no useful output

### 5. NET_ADMIN capability is required for iptables
Without `"capAdd": ["NET_ADMIN"]` in `devcontainer.json`, the firewall script fails with "Permission denied" when trying to run iptables — but the `|| true` in `postStartCommand` swallows the error, so the container starts with NO firewall and full internet access. Always verify the firewall after startup.

### 6. devcontainer exec requires a command argument
`devcontainer exec --workspace-folder PATH` alone fails with "executable file not found." You must specify the command: `devcontainer exec --workspace-folder PATH bash`.

### 7. File ownership when copying from Mac to container
Files copied via `docker cp` from macOS arrive with UID 501 (the Mac user), which the `node` user (UID 1000) may not be able to read — especially files with `600` permissions. Use `tee` via `docker exec -i` instead, or `sudo chown` after copying.

### 8. Container reuse
`devcontainer up` reuses existing containers by default. If you change `devcontainer.json` or the Dockerfile, the old container keeps running with old config. Use `--remove-existing-container` to force a rebuild.

### 9. postStartCommand path resolution
The `postStartCommand` in `devcontainer.json` runs from the workspace root. Use `/workspaces/${localWorkspaceFolderBasename}/.devcontainer/init-firewall.sh` for the full dynamic path. Relative paths like `.devcontainer/init-firewall.sh` may or may not work depending on the working directory at startup.

---

## Firewall Domain Allowlist

Current allowed destinations:

| Domain | Purpose |
|--------|---------|
| api.anthropic.com | Claude API |
| statsig.anthropic.com | Claude telemetry |
| sentry.io | Error reporting |
| github.com | Git push/pull |
| api.github.com | GitHub API |
| raw.githubusercontent.com | Raw file access |
| objects.githubusercontent.com | Git LFS / releases |
| registry.npmjs.org | npm packages |
| pypi.org | Python packages |
| files.pythonhosted.org | Python package files |

Also allowed: DNS (port 53), SSH (port 22), loopback, established connections.

**Everything else is blocked** (DROP rule at end of OUTPUT chain).

### Common domains users may need to add
- `registry.yarnpkg.com` — Yarn
- `dl.google.com` — Chrome/Puppeteer
- `rubygems.org` — Ruby
- `crates.io`, `static.crates.io` — Rust
- `pkg.go.dev`, `proxy.golang.org`, `sum.golang.org` — Go
- Private registry domains

---

## Security Limitations

Even with this setup:

1. **Credentials are inside the container.** Claude's OAuth token is present, so a prompt injection could theoretically exfiltrate it via DNS (which is allowed for domain resolution). Anthropic's own docs acknowledge this.
2. **Git credentials.** If the repo has git remotes configured, Claude can push to branches. Users should include a CLAUDE.md in each repo restricting Claude to feature branches.
3. **DNS exfiltration.** Data can be encoded in DNS queries. This is an inherent limitation of any setup that allows DNS.
4. **The firewall resolves IPs at startup.** If a CDN rotates IPs after the container starts, new IPs won't be allowlisted. Rarely matters in practice.

---

## Testing Checklist

After any changes to the setup, verify all six:

```bash
# 1. Firewall active (last rule is DROP)
sudo iptables -L OUTPUT -n | tail -1

# 2. Non-root user
whoami  # → node

# 3. Random internet blocked
curl -s --max-time 5 https://example.com && echo "FAIL" || echo "PASS"

# 4. Anthropic API reachable
curl -s --max-time 5 https://api.anthropic.com && echo "PASS" || echo "FAIL"

# 5. Host filesystem isolated
ls /Users 2>/dev/null && echo "FAIL" || echo "PASS"

# 6. Only target repo mounted
ls /workspaces/  # should show only the one repo
```

---

## Related Resources

- [Anthropic Security Docs](https://code.claude.com/docs/en/security)
- [Anthropic Devcontainer Docs](https://code.claude.com/docs/en/devcontainer)
- [Anthropic Reference Devcontainer](https://github.com/anthropics/claude-code/tree/main/.devcontainer)
- [Trail of Bits Claude Code Devcontainer](https://github.com/trailofbits/claude-code-devcontainer)
- [Trail of Bits Claude Code Config](https://github.com/trailofbits/claude-code-config)
