#!/usr/bin/env bash
set -euo pipefail

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
env_file="${ENV_FILE:-${project_dir}/.env}"
compose_file="${COMPOSE_FILE:-${project_dir}/compose.yaml}"
service="${FRAPPE_SERVICE:-frappe}"

if [[ -f "${env_file}" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "${env_file}"
  set +a
fi

bench_name="${BENCH_NAME:-frappe-bench}"
dev_dir="${DEV_DIR:-development}"
bench_dir="/workspace/${dev_dir}/${bench_name}"

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" || $# -eq 0 ]]; then
  cat <<EOF
Runs \`bench\` inside the '${service}' container.

Usage:
  ${0} <bench-args...>

Examples:
  ${0} version
  ${0} --site "\${SITE_NAME:-dev.localhost}" list-apps
  ${0} --site "\${SITE_NAME:-dev.localhost}" console

Notes:
  - Runs from: ${bench_dir}
  - Override compose/env via: COMPOSE_FILE=... ENV_FILE=... FRAPPE_SERVICE=...
EOF
  exit 0
fi

tty_flag=(-T)
if [[ -t 0 && -t 1 ]]; then
  tty_flag=(-it)
fi

docker compose --project-directory "${project_dir}" -f "${compose_file}" \
  exec "${tty_flag[@]}" "${service}" \
  bash -lc "cd '${bench_dir}' && bench \"\$@\"" bash "$@"

