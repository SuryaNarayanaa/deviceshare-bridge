#!/bin/bash
set -euo pipefail

command -v python3 >/dev/null
source_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
app_dir="$HOME/.local/share/deviceshare"
scripts_dir="${XDG_DATA_HOME:-$HOME/.local/share}/nautilus/scripts"
install -Dm644 "$source_dir/peer.py" "$app_dir/peer.py"
mkdir -p "$scripts_dir"
cat > "$scripts_dir/Send to Windows" <<'SCRIPT'
#!/bin/bash
set -u

if ! result=$(python3 "$HOME/.local/share/deviceshare/peer.py" queue -- "$@" 2>&1); then
    if command -v notify-send >/dev/null; then
        notify-send --urgency=critical -- 'DeviceShare could not queue every file' "$result"
    fi
    printf '%s\n' "$result" >&2
    exit 1
fi
SCRIPT
chmod 755 "$scripts_dir/Send to Windows"
printf '%s\n' 'Installed Nautilus Scripts > Send to Windows.'
