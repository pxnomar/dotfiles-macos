#!/usr/bin/env bash
set -euo pipefail

DOTFILES_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
SUDO_KEEPALIVE_PID=""

usage() {
  cat <<'EOF'
Usage: bootstrap.sh [OPTIONS]

Without options, runs all stages in order: --brew, --links, --runtimes, --ide, --dsh
(skips --dsh gracefully if the Desktop profile is not initialized yet).

Options:
  --base      Stage 1 (pre-VPN, no sudo): verify Xcode CLT, install Homebrew, install Brewfile.base (Clash Verge + Obsidian)
  --brew      Stage 2 packages: verify Xcode CLT, warm up sudo, install Homebrew if missing, run Brewfile.base + Brewfile
  --links     Idempotently symlink zsh, git, and mise configs (backs up conflicts to *.bak.<ts>)
  --runtimes  Install mise tools (node, pnpm) and uv Python 3.14 + markitdown[all]
  --ide       Install Antigravity IDE extensions from ide/extensions.txt
  --dsh       Install DeepSeek Harness Desktop plugins from dsh/plugins.txt (after first app launch + Cmd+Q)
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

ensure_homebrew() {
  if ! xcode-select -p >/dev/null 2>&1; then
    die "Xcode Command Line Tools not found. Run 'xcode-select --install', wait for it to finish, then re-run this script."
  fi

  if [[ ! -x /opt/homebrew/bin/brew ]]; then
    log "Installing Homebrew..."
    NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  fi

  eval "$(/opt/homebrew/bin/brew shellenv)"
}

run_base() {
  log "Stage: --base (pre-VPN, no sudo)"
  ensure_homebrew
  log "Installing base apps from Brewfile.base (Clash Verge + Obsidian)..."
  brew bundle --file="$DOTFILES_DIR/Brewfile.base"
}

run_brew() {
  log "Stage: --brew"
  ensure_homebrew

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

  log "Running Brewfile.base and Brewfile..."
  brew bundle --file="$DOTFILES_DIR/Brewfile.base"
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

run_ide() {
  log "Stage: --ide"

  if [[ -x /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  fi

  command -v antigravity-ide >/dev/null 2>&1 || die "antigravity-ide CLI not found. Run with --brew first."

  local extensions_file="$DOTFILES_DIR/ide/extensions.txt"
  [[ -f "$extensions_file" ]] || die "Missing extensions list: $extensions_file"

  local -a extensions=()
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="$(printf '%s' "$line" | sed -e 's/#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    [[ -n "$line" ]] && extensions+=("$line")
  done < "$extensions_file"

  if [[ ${#extensions[@]} -eq 0 ]]; then
    log "No extensions listed in $extensions_file."
    return 0
  fi

  local -a failed=()
  local ext
  for ext in "${extensions[@]}"; do
    log "Installing IDE extension: $ext"
    if ! antigravity-ide --install-extension "$ext"; then
      log "WARN: failed to install $ext (continuing)"
      failed+=("$ext")
    fi
  done

  if [[ ${#failed[@]} -gt 0 ]]; then
    log "ERROR: Failed to install the following Antigravity IDE extensions:"
    for ext in "${failed[@]}"; do
      printf '  - %s\n' "$ext" >&2
    done
    return 1
  fi

  log "All ${#extensions[@]} Antigravity IDE extensions installed."
}

run_dsh() {
  log "Stage: --dsh"

  local dsh_bin="/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh"
  local profile_manifest="$HOME/.dsh/profiles/desktop/package.json"
  local plugins_file="$DOTFILES_DIR/dsh/plugins.txt"

  [[ -f "$plugins_file" ]] || die "Missing plugins list: $plugins_file"

  if [[ ! -x "$dsh_bin" ]]; then
    if [[ "$EXPLICIT_DSH" -eq 1 ]]; then
      die "DeepSeek Harness CLI not found at $dsh_bin. Install DeepSeek Harness (--brew) first."
    fi
    log "SKIP: DeepSeek Harness.app not installed yet."
    DSH_PENDING=1
    return 0
  fi

  if [[ ! -f "$profile_manifest" ]]; then
    if [[ "$EXPLICIT_DSH" -eq 1 ]]; then
      die "DeepSeek Harness Desktop profile not initialized ($profile_manifest missing). Open DeepSeek Harness once, fully quit it (Cmd+Q), then run: $DOTFILES_DIR/bootstrap.sh --dsh"
    fi
    log "SKIP: DeepSeek Harness Desktop profile not initialized yet (open app once, quit with Cmd+Q, then run: $DOTFILES_DIR/bootstrap.sh --dsh)"
    DSH_PENDING=1
    return 0
  fi

  if pgrep -x "DeepSeek Harness" >/dev/null 2>&1; then
    if [[ "$EXPLICIT_DSH" -eq 1 ]]; then
      die "DeepSeek Harness is currently running. Fully quit it (Cmd+Q) before installing plugins."
    fi
    log "SKIP: DeepSeek Harness is running (quit with Cmd+Q, then run: $DOTFILES_DIR/bootstrap.sh --dsh)"
    DSH_PENDING=1
    return 0
  fi

  local -a plugins=()
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="$(printf '%s' "$line" | sed -e 's/#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    [[ -n "$line" ]] && plugins+=("$line")
  done < "$plugins_file"

  if [[ ${#plugins[@]} -eq 0 ]]; then
    log "No plugins listed in $plugins_file."
    return 0
  fi

  log "Installing ${#plugins[@]} DeepSeek Harness Desktop plugins (batch)..."
  if "$dsh_bin" plugin --profile desktop add "${plugins[@]}"; then
    log "All ${#plugins[@]} DeepSeek Harness plugins installed."
    return 0
  fi

  log "Batch install failed; retrying plugins one by one..."
  local -a failed=()
  local pkg
  for pkg in "${plugins[@]}"; do
    log "Installing plugin: $pkg"
    if ! "$dsh_bin" plugin --profile desktop add "$pkg"; then
      log "WARN: failed to install $pkg (skipping)"
      failed+=("$pkg")
    fi
  done

  if [[ ${#failed[@]} -gt 0 ]]; then
    log "ERROR: Failed to install the following DeepSeek Harness plugins:"
    for pkg in "${failed[@]}"; do
      printf '  - %s\n' "$pkg" >&2
    done
    return 1
  fi
}

print_base_next_steps() {
  cat <<EOF

Base stage done (Homebrew + Clash Verge + Obsidian).
Next steps:
  1. Open Obsidian to access your notes/configs.
  2. Open Clash Verge and enable TUN Mode (so brew/uv/mise/gh route through VPN).
  3. Run the full setup: $DOTFILES_DIR/bootstrap.sh
EOF
}

print_next_steps() {
  cat <<'EOF'

Done. Next manual steps:
  1. Reload your shell:     exec zsh
  2. Sign in to GitHub CLI: gh auth login
  3. Quick sanity checks:   git config --list && mise ls && uv python list && markitdown --help
  4. Configure Terminal.app (Clear Dark), macOS System Settings, and GUI apps manually.
EOF
  if [[ "$DSH_PENDING" -eq 1 ]]; then
    cat <<EOF
  5. DeepSeek Harness plugins: open DeepSeek Harness once, fully quit it (Cmd+Q),
     then run: $DOTFILES_DIR/bootstrap.sh --dsh
EOF
  fi
}

RUN_BASE=0
RUN_BREW=0
RUN_LINKS=0
RUN_RUNTIMES=0
RUN_IDE=0
RUN_DSH=0
EXPLICIT_DSH=0
DSH_PENDING=0

if [[ $# -eq 0 ]]; then
  RUN_BREW=1
  RUN_LINKS=1
  RUN_RUNTIMES=1
  RUN_IDE=1
  RUN_DSH=1
  EXPLICIT_DSH=0
else
  for arg in "$@"; do
    case "$arg" in
      --base)     RUN_BASE=1 ;;
      --brew)     RUN_BREW=1 ;;
      --links)    RUN_LINKS=1 ;;
      --runtimes) RUN_RUNTIMES=1 ;;
      --ide)      RUN_IDE=1 ;;
      --dsh)      RUN_DSH=1; EXPLICIT_DSH=1 ;;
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

if [[ "$RUN_BASE" -eq 1 && "$RUN_BREW" -eq 0 ]]; then
  run_base
fi
[[ "$RUN_BREW"     -eq 1 ]] && run_brew
[[ "$RUN_LINKS"    -eq 1 ]] && run_links
[[ "$RUN_RUNTIMES" -eq 1 ]] && run_runtimes
[[ "$RUN_IDE"      -eq 1 ]] && run_ide
[[ "$RUN_DSH"      -eq 1 ]] && run_dsh

if [[ "$RUN_BASE" -eq 1 && "$RUN_BREW" -eq 0 && "$RUN_LINKS" -eq 0 && "$RUN_RUNTIMES" -eq 0 && "$RUN_IDE" -eq 0 && "$RUN_DSH" -eq 0 ]]; then
  print_base_next_steps
else
  print_next_steps
fi
