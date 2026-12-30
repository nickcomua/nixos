# Install the latest stable T3 Code desktop release into ~/.local/opt.
# Usage: t3-code-update [--restart]
#   --restart  also restart T3 Code, which interrupts running threads

repo=pingdotgg/t3code
opt="$HOME/.local/opt"
current="$opt/t3-code"

log() { printf '%s\n' "$*"; }
die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

app_pids() { pgrep -f "^$opt/t3-code-[^/]+/t3code\.bin" || true; }

# The Electron main process; stopping it shuts the rest down cleanly.
main_pids() {
  ps -eo pid=,args= | awk -v prefix="$opt/t3-code-" '
    index($2, prefix) == 1 && $2 ~ /\/t3code\.bin$/ && $3 !~ /^--(type|require|input-type)/ &&
    $0 !~ /SnapShotAccessibilityWorker/ { print $1 }'
}

wait_for_exit() {
  for _ in $(seq 60); do
    [[ -n "$(app_pids)" ]] || return 0
    sleep 0.25
  done
  return 1
}

restart_app() {
  mapfile -t pids < <(main_pids)
  ((${#pids[@]} == 0)) || kill -TERM "${pids[@]}" || true
  if ! wait_for_exit; then
    mapfile -t pids < <(app_pids)
    kill -KILL "${pids[@]}" || true
  fi
  systemd-run --user --collect --quiet --slice=app.slice \
    --property=KillMode=process --description="T3 Code" \
    --unit="app-com.t3tools.T3Code-$(date +%s)" \
    /run/current-system/sw/bin/t3-code
}

restart=0
case "${1:-}" in
  "") ;;
  --restart) restart=1 ;;
  --restart-now)
    restart_app
    exit
    ;;
  *) die "usage: t3-code-update [--restart]" ;;
esac

case "$(uname -m)" in
  x86_64) arch=amd64 manifest=latest-linux.yml ;;
  aarch64) arch=arm64 manifest=latest-linux-arm64.yml ;;
  *) die "unsupported architecture" ;;
esac

mkdir -p "$opt"
exec 9>"$opt/.t3-code-update.lock"
flock -n 9 || die "another update is running"

fetch() { curl -fsSL --connect-timeout 20 --speed-limit 1000 --speed-time 30 "$@"; }

# GitHub downloads sometimes stall, so give up on a dead connection and resume.
download() {
  for _ in $(seq 10); do
    fetch -C - -o "$1" "$2" && return 0
    sleep 5
  done
  die "could not download $2"
}

tag=$(fetch "https://api.github.com/repos/$repo/releases/latest" --retry 3 | jq -er .tag_name)
version=${tag#v}
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "unexpected version: $version"
target="$opt/t3-code-$version"
installed=$(readlink "$current" || true)

if [[ "$installed" == "t3-code-$version" && -x "$target/t3code.bin" ]]; then
  log "T3 Code $version is already installed"
else
  if [[ ! -x "$target/t3code.bin" ]]; then
    deb="T3-Code-$version-$arch.deb"
    url="https://github.com/$repo/releases/download/$tag"
    work=$(mktemp -d "$opt/.t3-code-update.XXXXXX")
    trap 'rm -rf "$work"' EXIT

    log "Downloading $deb"
    download "$work/$deb" "$url/$deb"
    expected=$(fetch --retry 3 "$url/$manifest" | tr -d '\r' | awk -v deb="$deb" '
      $1 == "-" && $2 == "url:" { found = ($3 == deb); next }
      found && $1 == "sha512:" { print $2; exit }')
    [[ -n "$expected" ]] || die "no checksum for $deb in $manifest"
    actual=$(openssl dgst -sha512 -binary "$work/$deb" | base64 -w0)
    [[ "$actual" == "$expected" ]] || die "checksum mismatch for $deb"

    mkdir "$work/root"
    (cd "$work" && ar x "$deb")
    tar -xf "$work"/data.tar.* -C "$work/root"
    asar=$(find "$work/root" -path '*/resources/app.asar' -print -quit)
    [[ -n "$asar" ]] || die "no app.asar in $deb"
    app=$(dirname "$(dirname "$asar")")
    # Anything that runs the app by its original name gets the launcher.
    mv "$app/t3code" "$app/t3code.bin"
    ln -s /run/current-system/sw/bin/t3-code "$app/t3code"
    if [[ -d "$work/root/usr/share/icons" ]]; then
      mkdir -p "$HOME/.local/share/icons"
      cp -r "$work/root/usr/share/icons/." "$HOME/.local/share/icons/"
    fi
    [[ ! -e "$target" ]] || die "$target exists but is incomplete; remove it"
    mv "$app" "$target"
  fi

  ln -sfn "t3-code-$version" "$opt/.t3-code.new"
  mv -T "$opt/.t3-code.new" "$current"
  log "Installed T3 Code $version"

  # Keep the previous version, and any version that is still running.
  running=$(ps -eo args=)
  for dir in "$opt"/t3-code-[0-9]*; do
    [[ "$dir" != "$target" && "${dir##*/}" != "$installed" ]] || continue
    [[ "$running" != *"$dir/"* ]] || continue
    log "Removing ${dir##*/}"
    rm -rf "$dir"
  done

  if ((!restart)) && [[ -n "$(app_pids)" ]]; then
    notify-send -a "T3 Code" "T3 Code $version is installed" \
      "Reopen T3 Code to use it." || true
  fi
fi

if ((restart)); then
  # Detached, so it survives when T3 Code itself runs this command.
  systemd-run --user --collect --quiet --description="Restart T3 Code" \
    "$0" --restart-now
fi
