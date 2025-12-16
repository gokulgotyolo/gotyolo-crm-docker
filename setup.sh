#!/usr/bin/env bash
set -euo pipefail

project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
env_file="${ENV_FILE:-${project_dir}/.env}"
compose_file="${COMPOSE_FILE:-${project_dir}/compose.yaml}"
service="${FRAPPE_SERVICE:-frappe}"

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  cat <<EOF
Sets up a live dev bench in Docker and installs a custom app.

Usage:
  ${0}

Common:
  ./bench.sh --site ${site_name} console

Overrides:
  Edit ${env_file} or export env vars like APP_REPO, SITE_NAME, etc.
EOF
  exit 0
fi

if [[ -f "${env_file}" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "${env_file}"
  set +a
fi

bench_name="${BENCH_NAME:-frappe-bench}"
site_name="${SITE_NAME:-dev.localhost}"
admin_password="${ADMIN_PASSWORD:-admin}"
frappe_branch="${FRAPPE_BRANCH:-version-15}"
app_repo="${APP_REPO:-https://github.com/gotyolo/gotyolo_crm.git}"
app_name="${APP_NAME:-crm}"
db_root_password="${DB_ROOT_PASSWORD:-123}"
dev_dir="${DEV_DIR:-development}"

apps_json_path="/tmp/apps-gotyolo.json"
dev_root="/workspace/${dev_dir}"
bench_dir="${dev_root}/${bench_name}"
site_dir="${bench_dir}/sites/${site_name}"

docker compose --project-directory "${project_dir}" -f "${compose_file}" up -d --remove-orphans --force-recreate

docker compose --project-directory "${project_dir}" -f "${compose_file}" exec -T -u root "${service}" bash -lc "
  set -euo pipefail
  mkdir -p '${dev_root}'
  chown frappe:frappe '${dev_root}'
  if [[ -d '${bench_dir}' ]]; then
    chown -R frappe:frappe '${bench_dir}'
  fi
"

docker compose --project-directory "${project_dir}" -f "${compose_file}" exec -T "${service}" bash -lc "cat > '${apps_json_path}' <<JSON
[
  {\"url\": \"${app_repo}\"}
]
JSON"

docker compose --project-directory "${project_dir}" -f "${compose_file}" exec -T "${service}" bash -lc "
  set -euo pipefail
  mkdir -p '${dev_root}'
  cd '${dev_root}'
  repo_guess=\"\$(basename '${app_repo}' .git)\"
  db_name=\"site_\$(echo '${site_name}' | tr '.-' '__' | tr -cd '[:alnum:]_')\"
  db_name=\"\${db_name:0:64}\"
  force_flag=''
  if bench new-site --help 2>/dev/null | grep -q -- '--force'; then
    force_flag='--force'
  fi

  sql_client=''
  if command -v mariadb >/dev/null 2>&1; then
    sql_client='mariadb'
  elif command -v mysql >/dev/null 2>&1; then
    sql_client='mysql'
  fi
  drop_db_if_exists() {
    if [[ -n \"\${sql_client}\" ]]; then
      \"\${sql_client}\" -h mariadb -uroot -p'${db_root_password}' -e \"DROP DATABASE IF EXISTS \${db_name};\" >/dev/null 2>&1 || true
    fi
  }

  if [[ ! -d '${bench_dir}' ]]; then
    if [[ -f ./installer.py ]]; then
      ./installer.py \
        --apps-json '${apps_json_path}' \
        --bench-name '${bench_name}' \
        --site-name '${site_name}' \
        --frappe-branch '${frappe_branch}' \
        --admin-password '${admin_password}'
    else
      bench init --skip-redis-config-generation --frappe-branch '${frappe_branch}' '${bench_name}'
      cd '${bench_dir}'
      bench set-config -g db_host mariadb
      bench set-config -g redis_cache redis://redis-cache:6379
      bench set-config -g redis_queue redis://redis-queue:6379
      bench set-config -g redis_socketio redis://redis-queue:6379
      bench set-config -gp developer_mode 1
      bench get-app '${app_repo}'
      drop_db_if_exists
      bench new-site \
        --db-root-username=root \
        --db-host=mariadb \
        --db-type=mariadb \
        --mariadb-user-host-login-scope=% \
        --db-root-password='${db_root_password}' \
        --db-name \"\${db_name}\" \
        \${force_flag} \
        --admin-password='${admin_password}' \
        --install-app='${app_name}' \
        '${site_name}'
    fi
  else
    cd '${bench_dir}'
    bench set-config -g db_host mariadb
    bench set-config -g redis_cache redis://redis-cache:6379
    bench set-config -g redis_queue redis://redis-queue:6379
    bench set-config -g redis_socketio redis://redis-queue:6379
    bench set-config -gp developer_mode 1

    if [[ ! -d \"apps/${app_name}\" && ! -d \"apps/\${repo_guess}\" ]]; then
      bench get-app '${app_repo}'
    fi

    if [[ ! -d '${site_dir}' ]]; then
      drop_db_if_exists
      bench new-site \
        --db-root-username=root \
        --db-host=mariadb \
        --db-type=mariadb \
        --mariadb-user-host-login-scope=% \
        --db-root-password='${db_root_password}' \
        --db-name \"\${db_name}\" \
        \${force_flag} \
        --admin-password='${admin_password}' \
        '${site_name}'
    fi
  fi

  cd '${bench_dir}'
  if ! bench --site '${site_name}' list-apps 2>/dev/null | grep -qx '${app_name}'; then
    if ! bench --site '${site_name}' install-app '${app_name}'; then
      bench --site '${site_name}' install-app \"\${repo_guess}\"
    fi
  fi
"

echo "Ready:"
echo "- Shell: docker compose --project-directory '${project_dir}' -f '${compose_file}' exec ${service} bash"
echo "- Start dev: docker compose --project-directory '${project_dir}' -f '${compose_file}' exec ${service} bash -lc 'cd ${bench_dir} && bench start'"
echo "- App code (host): ${WORKSPACE_MOUNT:-..}/${dev_dir}/${bench_name}/apps/"
