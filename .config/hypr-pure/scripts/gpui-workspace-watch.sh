#!/usr/bin/env bash
# Workspace for custom GPUI binaries.
# Add absolute paths to the binaries you want on this workspace.
gpui_workspace="4"
gpui_follow="false" # true = jump to the workspace when one opens
gpui_binaries=(
  "/home/ashu/exp/gpui-hello/target/debug/gpui-hello"
)

# GPUI leaves the Wayland app_id empty by default (class is ""), so match the
# process executable instead of writing class-based window rules.
canonical_binaries=()
for binary in "${gpui_binaries[@]}"; do
  canonical_binaries+=("$(readlink -f "$binary" 2>/dev/null || printf '%s' "$binary")")
done

is_gpui() {
  local exe="$1" binary
  for binary in "${canonical_binaries[@]}"; do
    [[ "$exe" == "$binary" ]] && return 0
  done
  return 1
}

declare -A seen=()

while true; do
  clients="$(hyprctl clients -j 2>/dev/null)"
  if [[ -n "$clients" ]]; then
    current="$(jq -r '.[].address' <<<"$clients" 2>/dev/null)"

    # Forget closed windows so reused addresses are handled again.
    for addr in "${!seen[@]}"; do
      grep -qxF "$addr" <<<"$current" || unset 'seen[$addr]'
    done

    while IFS=$'\t' read -r addr pid; do
      [[ -z "$addr" || -z "$pid" || -n "${seen[$addr]:-}" ]] && continue
      seen[$addr]=1

      exe="$(readlink -f "/proc/$pid/exe" 2>/dev/null)"
      [[ -z "$exe" ]] && continue
      is_gpui "$exe" || continue

      if [[ "$gpui_follow" == "true" ]]; then
        hyprctl dispatch movetoworkspace "$gpui_workspace,address:$addr" >/dev/null 2>&1
      else
        hyprctl dispatch movetoworkspacesilent "$gpui_workspace,address:$addr" >/dev/null 2>&1
      fi
    done < <(jq -r '.[] | "\(.address)\t\(.pid)"' <<<"$clients" 2>/dev/null)
  fi

  sleep 0.5
done
