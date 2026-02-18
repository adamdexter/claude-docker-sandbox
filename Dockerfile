FROM node:20-bookworm

# sudo: needed for iptables firewall
# iptables: network firewall (default-deny)
# dnsutils: provides dig for DNS resolution in firewall script
RUN apt-get update && apt-get install -y sudo iptables dnsutils && rm -rf /var/lib/apt/lists/*

# node:20-bookworm ships with a 'node' user (UID/GID 1000)
# Do NOT create a new user — GID 1000 already exists and will fail
RUN echo "node ALL=(ALL) NOPASSWD:ALL" >> /etc/sudoers

# Install Claude Code CLI
RUN npm install -g @anthropic-ai/claude-code

USER node
WORKDIR /workspace
