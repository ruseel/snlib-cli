#!/usr/bin/env bash
set -euo pipefail
umask 077

fail() { printf '%s\n' "$*" >&2; exit 1; }

if (( $# > 1 )); then
  printf '%s\n' 'Usage: snlib-cli.sh <command>; supply one JSON object on stdin, not CLI flags.' >&2
  exit 2
fi
command="${1:---help}"
if [[ "$command" != "help" && "$command" != "--help" && -t 0 ]]; then
  printf '%s\n' 'Supply one JSON object on stdin (use {} for commands without fields).' >&2
  exit 2
fi

# Explicit local development override; never downloads or builds in this mode.
if [[ -n "${SNLIB_CLI_BINARY:-}" ]]; then
  [[ "$SNLIB_CLI_BINARY" = /* && -x "$SNLIB_CLI_BINARY" ]] ||
    fail 'SNLIB_CLI_BINARY must be an absolute path to a trusted executable.'
  exec "$SNLIB_CLI_BINARY" "$command"
fi

# The CLI is a MoonBit Wasm package run with moonx. The pinned coordinate
# lives in references/moonx-package.txt (written by clawhub-release.bb
# prepare); SNLIB_MOONX_PACKAGE overrides it for development.
package="${SNLIB_MOONX_PACKAGE:-}"
if [[ -z "$package" ]]; then
  script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
  manifest="$script_dir/../references/moonx-package.txt"
  [[ -f "$manifest" ]] ||
    fail 'Moonx package pin missing. Maintainer: run clawhub-release.bb prepare --version VERSION.'
  IFS= read -r package < "$manifest"
fi
[[ "$package" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*(/[A-Za-z0-9][A-Za-z0-9._-]*)*(@[A-Za-z0-9][A-Za-z0-9._+-]*)?$ ]] ||
  fail 'Invalid moonx package coordinate.'

moonx="$(command -v moonx || true)"
if [[ -z "$moonx" && -x "${HOME:-}/.moon/bin/moonx" ]]; then
  moonx="$HOME/.moon/bin/moonx"
fi
[[ -n "$moonx" ]] ||
  fail 'Install MoonBit (https://www.moonbitlang.com/download) so moonx is available.'

exec "$moonx" "$package" -- "$command"
