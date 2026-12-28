#!/usr/bin/env bash
# Run a Mac as a proxy node: same HTTP CONNECT proxy as the phones, kept alive
# by a LaunchAgent. Traffic exits through this Mac's internet connection.
#
#   ./proxy-node.sh build                        build dist/mobile-phone-proxy (needs Go)
#   ./proxy-node.sh install [--port N] [--host IP] [--bind IP]
#   ./proxy-node.sh deploy user@mac [install options]   build here, install there over SSH
#   ./proxy-node.sh status | uninstall
#
# --host defaults to this Mac's Tailscale IP, so only the tailnet can connect.
# The proxy has no password: use --host 0.0.0.0 only on a LAN you trust.
set -euo pipefail
cd "$(dirname "$0")"

LABEL="com.stepanic.mobilephoneproxy.node"
BIN="dist/mobile-phone-proxy"
APP_DIR="$HOME/Library/Application Support/MobilePhoneProxy"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/MobilePhoneProxy.log"
DOMAIN="gui/$(id -u)"

die() { echo "error: $*" >&2; exit 1; }

# First address in Tailscale's 100.64.0.0/10 range, without needing its CLI.
tailscale_ip() {
  ifconfig | awk '$1 == "inet" { split($2, o, "."); if (o[1] == 100 && o[2] >= 64 && o[2] <= 127) { print $2; exit } }'
}

stop_agent() {
  launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || return 0
  # bootout returns before the job is gone; bootstrapping too early fails.
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1 || return 0
    sleep 0.5
  done
  die "the old agent did not stop"
}

build() {
  command -v go >/dev/null || die "Go is not installed (brew install go)"
  local out="$PWD/dist" version arch
  version="${VERSION:-$(git describe --tags --always --dirty 2>/dev/null || echo dev)}"
  mkdir -p "$out"
  for arch in arm64 amd64; do
    (cd ../windows && CGO_ENABLED=0 GOOS=darwin GOARCH=$arch go build -trimpath \
      -ldflags "-s -w -X main.version=$version" -o "$out/proxy-$arch" ./)
  done
  lipo -create -output "$BIN" "$out/proxy-arm64" "$out/proxy-amd64"
  rm "$out/proxy-arm64" "$out/proxy-amd64"
  codesign --force --sign - "$BIN"
  echo "built macos/$BIN ($version, arm64 + x86_64)"
}

install_node() {
  local port=8888 host="" bind=""
  while [[ $# -gt 0 ]]; do
    [[ $# -ge 2 ]] || die "$1 needs a value"
    case "$1" in
      --port) port="$2" ;;
      --host) host="$2" ;;
      --bind) bind="$2" ;;
      *) die "unknown option: $1" ;;
    esac
    shift 2
  done
  [[ "$port" =~ ^[0-9]+$ ]] || die "invalid port: $port"
  [[ "$host$bind" =~ ^[0-9A-Fa-f.:]*$ ]] || die "--host and --bind take IP addresses"
  [[ -n "$host" ]] || host="$(tailscale_ip)"
  [[ -n "$host" ]] || die "no Tailscale IP found; start Tailscale or pass --host"
  [[ -x "$BIN" ]] || build

  stop_agent
  mkdir -p "$APP_DIR" "$(dirname "$PLIST")" "$(dirname "$LOG")"
  # Replace rather than overwrite: macOS kills a signed binary edited in place.
  rm -f "$APP_DIR/mobile-phone-proxy"
  cp "$BIN" "$APP_DIR/mobile-phone-proxy"

  # caffeinate keeps the Mac awake for as long as the proxy runs (-s: on AC).
  cat > "$PLIST" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/caffeinate</string><string>-is</string>
    <string>$APP_DIR/mobile-phone-proxy</string>
    <string>-host</string><string>$host</string>
    <string>-port</string><string>$port</string>
    <string>-bind</string><string>$bind</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict>
</plist>
PLIST_EOF
  plutil -lint -s "$PLIST"
  launchctl bootstrap "$DOMAIN" "$PLIST" ||
    die "launchd refused the agent; this user must be logged in on the Mac's desktop"

  local check="$host"
  [[ "$host" == "0.0.0.0" ]] && check=127.0.0.1
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    if nc -z -G 1 "$check" "$port" 2>/dev/null &&
       launchctl print "$DOMAIN/$LABEL" | grep -q 'state = running'; then
      echo "proxy running on $host:$port, starts again at login"
      [[ "$host" == "0.0.0.0" ]] && host="$(ipconfig getifaddr en0 || echo '<this-mac-ip>')"
      echo "on the other Mac: curl -x http://$host:$port https://ifconfig.me/ip"
      return 0
    fi
    sleep 0.5
  done
  tail -5 "$LOG" >&2 || true
  die "the proxy did not start (log: $LOG)"
}

deploy() {
  [[ $# -ge 1 ]] || die "usage: $0 deploy user@mac [install options]"
  local target="$1" args="" a
  shift
  for a in "$@"; do args="$args $(printf '%q' "$a")"; done
  build
  # One SSH connection, so at most one password prompt.
  COPYFILE_DISABLE=1 tar -cf - proxy-node.sh "$BIN" | ssh "$target" \
    "mkdir -p ~/mobile-phone-proxy && tar -xf - -C ~/mobile-phone-proxy && ~/mobile-phone-proxy/proxy-node.sh install$args"
}

status() {
  if launchctl print "$DOMAIN/$LABEL" 2>/dev/null | grep -E '^\s(state|pid|last exit code) ='; then
    tail -5 "$LOG"
  else
    echo "not installed"
  fi
}

uninstall() {
  stop_agent
  rm -f "$PLIST" "$APP_DIR/mobile-phone-proxy"
  rmdir "$APP_DIR" 2>/dev/null || true
  echo "removed (log kept: $LOG)"
}

cmd="${1:-}"
[[ $# -gt 0 ]] && shift
case "$cmd" in
  build) build ;;
  install) install_node "$@" ;;
  deploy) deploy "$@" ;;
  status) status ;;
  uninstall) uninstall ;;
  *) sed -n '2,12s/^# \{0,1\}//p' "$0"; exit 1 ;;
esac
