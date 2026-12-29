#!/usr/bin/env bash
set -euo pipefail

DOTFILES_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
SUDO_KEEPALIVE_PID=""

usage() {
  cat <<'EOF'
Usage: bootstrap.sh [OPTIONS]

Without options, runs all stages in order: --brew, --links, --runtimes.

Options:
  --brew      Verify Xcode CLT, warm up sudo, install Homebrew if missing, run brew bundle
  --links     Idempotently symlink zsh, git, and mise configs (backs up conflicts to *.bak.<ts>)
  --runtimes  Install mise tools (node, pnpm) and uv Python 3.14 + markitdown[all]
  -h, --help  Show this help message and exit
EOF
}

log() {
  printf '[bootstrap] %s\n' "$*"
}

die() {
  printf '[bootstrap] ERROR: %s\n' "$*" >&2
  exit 1
}

cleanup() {
  if [[ -n "$SUDO_KEEPALIVE_PID" ]]; then
    kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
    wait "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
  fi
}
trap cleanup EXIT

check_platform() {
  if [[ "$(uname -s)" != "Darwin" ]]; then
    die "This script supports macOS only."
  fi
  if [[ "$(uname -m)" != "arm64" ]]; then
    die "Expected Apple Silicon (arm64) with Homebrew in /opt/homebrew."
  fi
}

run_brew() {
  log "Stage: --brew"

  if ! xcode-select -p >/dev/null 2>&1; then
    die "Xcode Command Line Tools not found. Run 'xcode-select --install', wait for it to finish, then re-run this script."
  fi

  # Warm up sudo once for .pkg casks (e.g. openvpn-connect, windows-app).
  log "Requesting sudo credentials for .pkg casks..."
  sudo -v
  (
    while true; do
      sudo -n true
      sleep 60
      kill -0 "$$" 2>/dev/null || exit 0
    done
  ) 2>/dev/null &
  SUDO_KEEPALIVE_PID=$!

  if [[ ! -x /opt/homebrew/bin/brew ]]; then
    log "Installing Homebrew..."
    NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  fi

  eval "$(/opt/homebrew/bin/brew shellenv)"
  log "Running brew bundle..."
  brew bundle --file="$DOTFILES_DIR/Brewfile"
}

link_file() {
  local src="$1"
  local dst="$2"

  [[ -f "$src" ]] || die "Missing source file: $src"
  mkdir -p "$(dirname "$dst")"

  if [[ -L "$dst" && "$(readlink "$dst")" == "$src" ]]; then
    log "OK (already linked): $dst -> $src"
    return 0
  fi

  if [[ -e "$dst" || -L "$dst" ]]; then
    local backup="${dst}.bak.$(date +%Y%m%d-%H%M%S)"
    mv "$dst" "$backup"
    log "BACKUP: $dst -> $backup"
  fi

  ln -sfn "$src" "$dst"
  log "LINK: $dst -> $src"
}

run_links() {
  log "Stage: --links"
  link_file "$DOTFILES_DIR/zsh/zshenv"       "$HOME/.zshenv"
  link_file "$DOTFILES_DIR/zsh/zprofile"     "$HOME/.zprofile"
  link_file "$DOTFILES_DIR/zsh/zshrc"        "$HOME/.zshrc"
  link_file "$DOTFILES_DIR/git/gitconfig"    "$HOME/.gitconfig"
  link_file "$DOTFILES_DIR/mise/config.toml" "$HOME/.config/mise/config.toml"
}

run_runtimes() {
  log "Stage: --runtimes"

  if [[ -x /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  fi

  command -v mise >/dev/null 2>&1 || die "mise not found. Run with --brew first."
  command -v uv   >/dev/null 2>&1 || die "uv not found. Run with --brew first."

  log "Installing mise tools (node, pnpm)..."
  mise install

  log "Installing Python 3.14 via uv..."
  uv python install 3.14

  log "Installing markitdown[all] via uv tool (Python 3.14)..."
  uv tool install --upgrade --python 3.14 'markitdown[all]'
}

print_next_steps() {
  cat <<'EOF'

Done. Next manual steps:
  1. Reload your shell:     exec zsh
  2. Sign in to GitHub CLI: gh auth login
  3. Quick sanity checks:   git config --list && mise ls && uv python list && markitdown --help
  4. Configure Terminal.app (Clear Dark), macOS System Settings, and GUI apps manually.
EOF
}

RUN_BREW=0
RUN_LINKS=0
RUN_RUNTIMES=0

if [[ $# -eq 0 ]]; then
  RUN_BREW=1
  RUN_LINKS=1
  RUN_RUNTIMES=1
else
  for arg in "$@"; do
    case "$arg" in
      --brew)     RUN_BREW=1 ;;
      --links)    RUN_LINKS=1 ;;
      --runtimes) RUN_RUNTIMES=1 ;;
      -h|--help)  usage; exit 0 ;;
      *)
        printf '[bootstrap] ERROR: Unknown option: %s\n\n' "$arg" >&2
        usage >&2
        exit 1
        ;;
    esac
  done
fi

check_platform

[[ "$RUN_BREW"     -eq 1 ]] && run_brew
[[ "$RUN_LINKS"    -eq 1 ]] && run_links
[[ "$RUN_RUNTIMES" -eq 1 ]] && run_runtimes

print_next_steps
