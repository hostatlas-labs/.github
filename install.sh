#!/usr/bin/env sh
# shellcheck shell=sh
# HostAtlas Labs installer
# Usage:
#   curl -fsSL https://tools.hostatlas.app/install.sh | sh -s <tool> [options]
#
# Tools:    sentinel atlasmap dockertop portwatch
# Options:
#   --version=X.Y.Z    Install a specific version (default: latest)
#   --user             Install to $HOME/.local/bin (no sudo required)
#   --dir=<path>       Custom install directory
#   --no-verify        Skip checksum verification
#   --help             Show this help and exit
#
# Examples:
#   curl -fsSL https://tools.hostatlas.app/install.sh | sh -s sentinel
#   curl -fsSL https://tools.hostatlas.app/install.sh | sh -s atlasmap --user
#   curl -fsSL https://tools.hostatlas.app/install.sh | sh -s portwatch --version=1.0.0
#
# (c) HostAtlas Technologies LLC — hello@hostatlas.app
# MIT

set -eu

CDN="https://tools.hostatlas.app"
KNOWN_TOOLS="sentinel atlasmap dockertop portwatch"
TOOL=""
VERSION=""
INSTALL_DIR="/usr/local/bin"
VERIFY=1

# --- helpers ---------------------------------------------------------------

err()  { printf '\033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }
info() { printf '\033[34m→\033[0m %s\n' "$*"; }
ok()   { printf '\033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '\033[33m!\033[0m %s\n' "$*" >&2; }

usage() {
  sed -n '2,16p' "$0" 2>/dev/null | sed 's/^# \{0,1\}//' || cat <<'EOF'
HostAtlas Labs installer.

Usage: curl -fsSL https://tools.hostatlas.app/install.sh | sh -s <tool> [options]

Tools:   sentinel atlasmap dockertop portwatch
Options: --version=X.Y.Z   --user   --dir=<path>   --no-verify   --help
EOF
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || err "Required command not found: $1"
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    err "No SHA-256 tool found (need sha256sum or shasum)"
  fi
}

# --- argument parsing -------------------------------------------------------

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)        usage; exit 0 ;;
    --version=*)      VERSION="${1#*=}" ;;
    --user)           INSTALL_DIR="$HOME/.local/bin" ;;
    --dir=*)          INSTALL_DIR="${1#*=}" ;;
    --no-verify)      VERIFY=0 ;;
    -*)               err "Unknown option: $1 (use --help)" ;;
    *)                if [ -z "$TOOL" ]; then TOOL="$1"; else err "Unexpected argument: $1"; fi ;;
  esac
  shift
done

if [ -z "$TOOL" ]; then
  usage
  exit 1
fi

# --- validate tool ---------------------------------------------------------

case " $KNOWN_TOOLS " in
  *" $TOOL "*) ;;
  *) err "Unknown tool '$TOOL'. Available: $KNOWN_TOOLS" ;;
esac

# --- preflight -------------------------------------------------------------

need_cmd curl
need_cmd tar
need_cmd uname

# --- detect platform -------------------------------------------------------

OS="$(uname -s | tr '[:upper:]' '[:lower:]')"
case "$OS" in
  linux|darwin) ;;
  *) err "Unsupported OS: $OS (linux, darwin only)" ;;
esac

ARCH="$(uname -m)"
case "$ARCH" in
  x86_64|amd64)   ARCH="amd64" ;;
  aarch64|arm64)  ARCH="arm64" ;;
  *) err "Unsupported architecture: $ARCH (amd64, arm64 only)" ;;
esac

# --- resolve version -------------------------------------------------------

if [ -z "$VERSION" ]; then
  info "Resolving latest version of $TOOL..."
  VERSION="$(
    curl -fsSL "$CDN/$TOOL/latest.json" \
      | tr ',' '\n' \
      | sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
      | head -1
  )"
  [ -n "$VERSION" ] || err "Could not determine latest version of $TOOL"
fi

ARCHIVE="${TOOL}_${VERSION}_${OS}_${ARCH}.tar.gz"
URL="$CDN/$TOOL/$VERSION/$ARCHIVE"

# --- download --------------------------------------------------------------

TMPDIR="$(mktemp -d 2>/dev/null || mktemp -d -t install-hostatlas)"
trap 'rm -rf "$TMPDIR"' EXIT INT TERM

info "Installing $TOOL v$VERSION for $OS/$ARCH"
info "Downloading $URL"

if ! curl -fsSL -o "$TMPDIR/$ARCHIVE" "$URL"; then
  err "Download failed — does this build exist? $URL"
fi

# --- verify checksum -------------------------------------------------------

if [ "$VERIFY" -eq 1 ]; then
  if curl -fsSL -o "$TMPDIR/checksums.txt" "$CDN/$TOOL/$VERSION/checksums.txt" 2>/dev/null; then
    EXPECTED="$(grep "  $ARCHIVE\$" "$TMPDIR/checksums.txt" | awk '{print $1}')"
    if [ -n "$EXPECTED" ]; then
      ACTUAL="$(sha256_of "$TMPDIR/$ARCHIVE")"
      if [ "$EXPECTED" = "$ACTUAL" ]; then
        ok "Checksum verified"
      else
        err "Checksum mismatch (expected $EXPECTED, got $ACTUAL)"
      fi
    else
      warn "No checksum entry for $ARCHIVE in checksums.txt — skipping verification"
    fi
  else
    warn "Could not fetch checksums.txt — skipping verification"
  fi
fi

# --- extract ---------------------------------------------------------------

tar -xzf "$TMPDIR/$ARCHIVE" -C "$TMPDIR"
[ -f "$TMPDIR/$TOOL" ] || err "Archive did not contain a '$TOOL' binary"

# --- install ---------------------------------------------------------------

mkdir -p "$INSTALL_DIR" 2>/dev/null || true

if [ -w "$INSTALL_DIR" ] || mkdir -p "$INSTALL_DIR" 2>/dev/null; then
  mv "$TMPDIR/$TOOL" "$INSTALL_DIR/$TOOL"
elif command -v sudo >/dev/null 2>&1; then
  info "Need sudo to install to $INSTALL_DIR"
  sudo mv "$TMPDIR/$TOOL" "$INSTALL_DIR/$TOOL"
else
  err "Cannot write to $INSTALL_DIR and sudo is not available. Try --user or --dir=<path>."
fi

chmod +x "$INSTALL_DIR/$TOOL"

ok "$TOOL v$VERSION installed to $INSTALL_DIR/$TOOL"

# --- PATH check ------------------------------------------------------------

case ":$PATH:" in
  *":$INSTALL_DIR:"*) ;;
  *)
    echo ""
    warn "$INSTALL_DIR is not in your PATH"
    echo "    Add this to your shell rc (.bashrc / .zshrc / .config/fish/config.fish):"
    echo ""
    echo "      export PATH=\"$INSTALL_DIR:\$PATH\""
    echo ""
    ;;
esac

info "Run \`$TOOL --version\` to verify."
