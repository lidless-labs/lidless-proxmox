#!/usr/bin/env bash
# tools/adguard/install.sh - runs INSIDE the freshly created LXC.
#
# Self-contained by contract: deploy-one.sh pushes only this file and
# verify.sh into the container, so this script defines its own small helpers
# rather than sourcing the repo libs. It is idempotent and does the FIRST-RUN
# CONFIG (admin user, DNS, web, upstream) so the tool is usable when it exits,
# not left sitting on the interactive :3000 setup wizard.
set -euo pipefail

: "${LL_STATE_DIR:=/var/lib/lidless}"
: "${LL_SECRETS_DIR:=${LL_STATE_DIR}/secrets}"
: "${LL_TOOL:=adguard}"

readonly VER="v0.107.80"                # pinned; keep in sync with manifest.jsonc
readonly SHA256_AMD64="28593bc761d71469abdbc6f39ca42cbed763ec92b63082c729177b037ed51d18"
readonly SHA256_ARM64="d5e17d0d724418ddef8b7723ed8ade7eef4e621ec5b0e43a341859cca71a3d8f"
readonly SOURCE_REPOSITORY="https://github.com/AdguardTeam/AdGuardHome"
readonly RELEASE_URL="https://github.com/AdguardTeam/AdGuardHome/releases/tag/v0.107.80"
readonly CAPTURE_DATE="2026-11-03"
INSTALL_DIR="/opt/AdGuardHome"
BIN="${INSTALL_DIR}/AdGuardHome"
CFG="${INSTALL_DIR}/AdGuardHome.yaml"
tmp=""
installed_version=""

cleanup_tmp() {
  [[ -z "${tmp}" ]] || rm -rf -- "${tmp}"
}
trap cleanup_tmp EXIT

# --- minimal self-contained helpers (mirror lib/*.sh, no dependency on them) ---
state_file() { printf '%s/state/%s.json\n' "${LL_STATE_DIR}" "${LL_TOOL}"; }
state_set() {
  local key="$1" value="$2" f jqv tmp
  f="$(state_file)"; mkdir -p "$(dirname "${f}")"; chmod 700 "$(dirname "${f}")" 2>/dev/null || true
  [[ -f "${f}" ]] || { echo '{}' > "${f}"; chmod 600 "${f}"; }
  if printf '%s' "${value}" | jq -e . >/dev/null 2>&1; then jqv="${value}"; else jqv="$(printf '%s' "${value}" | jq -R '.')"; fi
  tmp="$(mktemp)"; jq --argjson v "${jqv}" "setpath(\"${key}\"|split(\".\"); \$v)" "${f}" > "${tmp}"; mv "${tmp}" "${f}"; chmod 600 "${f}"
}
store_secret() {
  local name="$1" value="$2"
  ( umask 0077; mkdir -p "${LL_SECRETS_DIR}"; chmod 700 "${LL_SECRETS_DIR}" 2>/dev/null || true
    printf '%s' "${value}" > "${LL_SECRETS_DIR}/${name}.txt"; chmod 600 "${LL_SECRETS_DIR}/${name}.txt" )
}
gen_password() { LC_ALL=C tr -dc 'A-Za-z0-9_+=.-' </dev/urandom 2>/dev/null | head -c "${1:-24}"; }

write_failed() {
  local message="$1"
  state_set status failed
  state_set error "${message}"
  echo "[adguard] FAILED: ${message}" >&2
  exit 1
}

trap 'write_failed "installer aborted on line $LINENO"' ERR

export DEBIAN_FRONTEND=noninteractive

echo "[adguard] installing dependencies"
apt-get update -qq
# jq: state json. dnsutils: dig, used by verify.sh. apache2-utils: htpasswd bcrypt.
apt-get install -y -qq jq curl ca-certificates tar dnsutils apache2-utils >/dev/null

require_adguard_pin() {
  [[ -n "${VER}" ]] || write_failed "missing AdGuard Home version pin"
  [[ -n "${SHA256_AMD64}" ]] || write_failed "missing AdGuard Home amd64 SHA-256 pin"
  [[ -n "${SHA256_ARM64}" ]] || write_failed "missing AdGuard Home arm64 SHA-256 pin"
  [[ -n "${SOURCE_REPOSITORY}" ]] || write_failed "missing AdGuard Home source repository metadata"
  [[ -n "${RELEASE_URL}" ]] || write_failed "missing AdGuard Home release URL metadata"
  [[ -n "${CAPTURE_DATE}" ]] || write_failed "missing AdGuard Home capture date metadata"
  [[ "${SHA256_AMD64}" =~ ^[0-9a-f]{64}$ ]] || write_failed "invalid AdGuard Home amd64 SHA-256 pin"
  [[ "${SHA256_ARM64}" =~ ^[0-9a-f]{64}$ ]] || write_failed "invalid AdGuard Home arm64 SHA-256 pin"
}

read_installed_version() {
  local version_output

  if ! version_output="$("${BIN}" --version 2>&1)"; then
    write_failed "unable to read installed AdGuard Home version"
  fi
  if [[ "${version_output}" =~ ^AdGuard\ Home,\ version\ ([^,[:space:]]+) ]]; then
    installed_version="${BASH_REMATCH[1]}"
  else
    write_failed "unrecognized AdGuard Home --version output: ${version_output}"
  fi
}

download_adguard_archive() {
  local arch aghpkg expected_sha

  require_adguard_pin
  command -v sha256sum >/dev/null 2>&1 || write_failed "sha256sum is required to verify AdGuard Home"

  arch="$(dpkg --print-architecture)"
  case "${arch}" in
    amd64)
      aghpkg="AdGuardHome_linux_amd64.tar.gz"
      expected_sha="${SHA256_AMD64}"
      ;;
    arm64)
      aghpkg="AdGuardHome_linux_arm64.tar.gz"
      expected_sha="${SHA256_ARM64}"
      ;;
    *) write_failed "unsupported arch: ${arch}" ;;
  esac

  tmp="$(mktemp -d "${TMPDIR:-/tmp}/adguard-install.XXXXXXXXXX")"
  if ! curl -fsSL "https://github.com/AdguardTeam/AdGuardHome/releases/download/${VER}/${aghpkg}" -o "${tmp}/agh.tar.gz"; then
    write_failed "failed to download AdGuard Home ${VER} for ${arch}"
  fi
  if ! printf '%s  %s\n' "${expected_sha}" "${tmp}/agh.tar.gz" | sha256sum -c >/dev/null; then
    write_failed "checksum mismatch for ${aghpkg}; refusing to extract"
  fi
  # Stop a running older release only once the new archive is verified, so a
  # failed download or checksum leaves the existing service running.
  if [[ -n "${upgrade_from}" ]]; then
    systemctl stop AdGuardHome >/dev/null 2>&1 || write_failed "failed to stop AdGuard Home before upgrade"
  fi
  if ! tar -xzf "${tmp}/agh.tar.gz" -C /opt; then
    write_failed "failed to extract verified AdGuard Home archive ${aghpkg}"
  fi
  cleanup_tmp
  tmp=""
}

upgrade_from=""

# 1. Keep the installed binary in sync with the pinned config schema. An older
# release must be stopped before its files are replaced in place.
if [[ -x "${BIN}" ]]; then
  read_installed_version
fi

if [[ "${installed_version}" != "${VER}" ]]; then
  if [[ -n "${installed_version}" ]]; then
    echo "[adguard] upgrading AdGuard Home ${installed_version} to ${VER}"
    upgrade_from="${installed_version}"
  else
    echo "[adguard] installing AdGuard Home ${VER}"
  fi
  download_adguard_archive
fi

if [[ ! -x "${BIN}" ]]; then
  write_failed "AdGuard Home binary is missing after install or upgrade"
fi
read_installed_version
if [[ "${installed_version}" != "${VER}" ]]; then
  write_failed "installed AdGuard Home version ${installed_version} does not match pinned version ${VER}"
fi

# 2. First-run config. Written directly so the interactive :3000 wizard is
#    never needed. Regenerate the admin password only if we have not already
#    stored one (idempotent re-runs keep the same creds).
if [[ -f "${LL_SECRETS_DIR}/${LL_TOOL}-admin.txt" ]]; then
  pw="$(cat "${LL_SECRETS_DIR}/${LL_TOOL}-admin.txt")"
else
  pw="$(gen_password 20)"
  store_secret "${LL_TOOL}-admin" "${pw}"   # persisted 0600 BEFORE first use
fi
# bcrypt hash via htpasswd; empty username field, strip the "user:" separator.
hash="$(htpasswd -bnBC 10 "" "${pw}" | tr -d ':\n')"

echo "[adguard] writing ${CFG}"
cat > "${CFG}" <<YAML
http:
  address: 0.0.0.0:80
users:
  - name: admin
    password: "${hash}"
dns:
  bind_hosts:
    - 0.0.0.0
  port: 53
  upstream_dns:
    - https://dns.quad9.net/dns-query
  bootstrap_dns:
    - 9.9.9.9
filtering:
  protection_enabled: true
  filtering_enabled: true
# Matches AdGuard Home v0.107.80 (internal/configmigrate/configmigrate.go).
schema_version: 34
YAML
chmod 600 "${CFG}"

# 3. Service up (idempotent; -s install is a no-op if already a service).
echo "[adguard] installing + starting service"
if ! systemctl list-unit-files 2>/dev/null | grep -q '^AdGuardHome'; then
  "${BIN}" -s install >/dev/null 2>&1 || true
fi
systemctl enable --now AdGuardHome >/dev/null 2>&1 || systemctl restart AdGuardHome

# 4. State - status "deployed" only after config succeeded.
ip="$(hostname -I | awk '{print $1}')"
state_set adguard_url "http://${ip}/"
state_set adguard_admin_user "admin"
state_set status "deployed"
echo "[adguard] done: http://${ip}/  (user: admin)"
