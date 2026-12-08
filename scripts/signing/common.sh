# Shared helpers for the signing scripts (sourced, not executed).
find_tool() {
  local name="$1"
  if command -v "$name" >/dev/null 2>&1; then command -v "$name"; return; fi
  local sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}"
  local found
  found=$(ls -1d "$sdk"/build-tools/*/"$name" "$sdk"/build-tools/*/"$name".bat "$sdk"/build-tools/*/"$name".exe 2>/dev/null | sort -V | tail -1 || true)
  if [ -z "$found" ]; then
    echo "ERROR: $name not found (install Android build-tools or set ANDROID_HOME)." >&2
    exit 1
  fi
  echo "$found"
}

refuse_inside_repo() {
  local path repo
  path=$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)/$(basename "$1")
  repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)
  case "$path" in
    "$repo"/*) echo "ERROR: $1 is inside the repository. Keep keystores and lineage files outside Git." >&2; exit 1 ;;
  esac
}
