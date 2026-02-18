#!/bin/bash
# ============================================================
# Default-deny firewall for Claude Code devcontainer
# Only allowlisted domains can be reached from inside the container
# ============================================================
set -e

# Flush existing rules
sudo iptables -F OUTPUT
sudo iptables -F INPUT

# Allow loopback (localhost)
sudo iptables -A OUTPUT -o lo -j ACCEPT
sudo iptables -A INPUT -i lo -j ACCEPT

# Allow established/related connections
sudo iptables -A OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
sudo iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT

# Allow DNS (required for domain resolution)
sudo iptables -A OUTPUT -p udp --dport 53 -j ACCEPT
sudo iptables -A OUTPUT -p tcp --dport 53 -j ACCEPT

# Allow SSH (for git operations)
sudo iptables -A OUTPUT -p tcp --dport 22 -j ACCEPT

# --- Allowlisted domains ---

allow_domain() {
    local domain=$1
    local ips
    ips=$(dig +short "$domain" 2>/dev/null | grep -E '^[0-9]+\.' || true)
    for ip in $ips; do
        sudo iptables -A OUTPUT -d "$ip" -j ACCEPT
    done
}

# Anthropic API
allow_domain "api.anthropic.com"
allow_domain "statsig.anthropic.com"
allow_domain "sentry.io"

# GitHub
allow_domain "github.com"
allow_domain "api.github.com"
allow_domain "raw.githubusercontent.com"
allow_domain "objects.githubusercontent.com"

# npm registry
allow_domain "registry.npmjs.org"

# PyPI (Python packages)
allow_domain "pypi.org"
allow_domain "files.pythonhosted.org"

# --- Add custom domains above this line ---
# Examples:
#   allow_domain "registry.yarnpkg.com"     # Yarn
#   allow_domain "rubygems.org"             # Ruby
#   allow_domain "crates.io"               # Rust
#   allow_domain "proxy.golang.org"        # Go

# --- Block everything else ---
sudo iptables -A OUTPUT -j DROP

echo "✅ Firewall configured: default-deny with allowlisted domains"
echo "Allowed: Anthropic API, GitHub, npm, PyPI, DNS, SSH"
