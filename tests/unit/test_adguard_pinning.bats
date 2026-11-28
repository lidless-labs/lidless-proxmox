#!/usr/bin/env bats
# AdGuard Home release pin and fail-closed archive verification tests.
load helpers/load.bash

write_mock_binary() {
  local path="$1" version="$2"
  cat > "${path}" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "--version" ]]; then
  printf '%s\\n' "AdGuard Home, version ${version}"
  exit 0
fi
exit 0
EOF
  chmod +x "${path}"
}

create_archive() {
  local version="$1" archive_path="$2"
  local archive_dir="${BATS_TEST_TMPDIR}/archive-${version}"
  mkdir -p "${archive_dir}/AdGuardHome"
  write_mock_binary "${archive_dir}/AdGuardHome/AdGuardHome" "${version}"
  tar -czf "${archive_path}" -C "${archive_dir}" AdGuardHome
}

install_mock() {
  local version="$1"
  mkdir -p "${INSTALL_DIR}"
  write_mock_binary "${INSTALL_DIR}/AdGuardHome" "${version}"
}

setup() {
  export TEST_BIN="${BATS_TEST_TMPDIR}/bin"
  export LL_STATE_DIR="${BATS_TEST_TMPDIR}/var/lib/lidless"
  export LL_SECRETS_DIR="${LL_STATE_DIR}/secrets"
  export LL_TOOL="adguard"
  export TMPDIR="${BATS_TEST_TMPDIR}/tmp"
  export ADGUARD_EXTRACT_ROOT="${BATS_TEST_TMPDIR}/opt"
  export INSTALL_DIR="${ADGUARD_EXTRACT_ROOT}/AdGuardHome"
  export MOCK_ADGUARD_TARBALL="${BATS_TEST_TMPDIR}/AdGuardHome.tar.gz"
  export MOCK_CURL_LOG="${BATS_TEST_TMPDIR}/curl.log"
  export MOCK_TAR_LOG="${BATS_TEST_TMPDIR}/tar.log"
  export MOCK_SHA_LOG="${BATS_TEST_TMPDIR}/sha256sum.log"
  export MOCK_SHA_INPUT="${BATS_TEST_TMPDIR}/sha256sum.input"
  export MOCK_EVENTS="${BATS_TEST_TMPDIR}/events.log"
  export MOCK_SYSTEMCTL_LOG="${BATS_TEST_TMPDIR}/systemctl.log"
  export MOCK_SHA_MODE="real"
  export MOCK_ADGUARD_ARCH="amd64"

  mkdir -p "${TEST_BIN}" "${LL_STATE_DIR}/state" "${LL_SECRETS_DIR}" \
    "${TMPDIR}" "${ADGUARD_EXTRACT_ROOT}"
  printf 'test-admin-password' > "${LL_SECRETS_DIR}/adguard-admin.txt"
  create_archive "v0.107.80" "${MOCK_ADGUARD_TARBALL}"

  cat > "${TEST_BIN}/apt-get" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  cat > "${TEST_BIN}/dpkg" <<'EOF'
#!/usr/bin/env bash
[[ "${1:-}" == "--print-architecture" ]] || exit 1
printf '%s\n' "${MOCK_ADGUARD_ARCH}"
EOF
  cat > "${TEST_BIN}/curl" <<'EOF'
#!/usr/bin/env bash
out=""
url=""
while (($#)); do
  case "$1" in
    -o)
      out="$2"
      shift 2
      ;;
    -*) shift ;;
    *)
      url="$1"
      shift
      ;;
  esac
done
printf '%s\n' "${url}" >> "${MOCK_CURL_LOG}"
printf '%s\n' curl >> "${MOCK_EVENTS}"
cp "${MOCK_ADGUARD_TARBALL}" "${out}"
EOF
  cat > "${TEST_BIN}/sha256sum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' sha256sum >> "${MOCK_EVENTS}"
printf '%s\n' "$*" >> "${MOCK_SHA_LOG}"
if [[ "${MOCK_SHA_MODE}" == "accept-pin" && "${1:-}" == "-c" ]]; then
  line="$(cat)"
  printf '%s\n' "${line}" > "${MOCK_SHA_INPUT}"
  digest="${line%% *}"
  file="${line#*  }"
  [[ "${digest}" == "${MOCK_EXPECTED_SHA256}" && -s "${file}" ]]
  exit $?
fi
exec /usr/bin/sha256sum "$@"
EOF
  cat > "${TEST_BIN}/tar" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' tar >> "${MOCK_EVENTS}"
printf '%s\n' "$*" >> "${MOCK_TAR_LOG}"
exec /usr/bin/tar "$@"
EOF
  cat > "${TEST_BIN}/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${MOCK_SYSTEMCTL_LOG}"
case "${1:-}" in
  list-unit-files) printf 'AdGuardHome.service enabled\n' ;;
  stop|enable|restart) exit 0 ;;
  *) exit 0 ;;
esac
EOF
  cat > "${TEST_BIN}/htpasswd" <<'EOF'
#!/usr/bin/env bash
printf 'admin:mock-bcrypt-hash\n'
EOF
  cat > "${TEST_BIN}/hostname" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-I" ]]; then
  printf '192.0.2.10 \n'
else
  printf 'adguard-test\n'
fi
EOF
  chmod +x "${TEST_BIN}"/*
  export PATH="${TEST_BIN}:${PATH}"

  SCRIPT_UNDER_TEST="${BATS_TEST_TMPDIR}/install-under-test.sh"
  cp "${REPO_ROOT}/tools/adguard/install.sh" "${SCRIPT_UNDER_TEST}"
  sed -i \
    -e "s|INSTALL_DIR=\"/opt/AdGuardHome\"|INSTALL_DIR=\"${INSTALL_DIR}\"|" \
    -e "s|tar -xzf \"\${tmp}/agh.tar.gz\" -C /opt|tar -xzf \"\${tmp}/agh.tar.gz\" -C \"${ADGUARD_EXTRACT_ROOT}\"|" \
    "${SCRIPT_UNDER_TEST}"
  chmod +x "${SCRIPT_UNDER_TEST}"
  export SCRIPT_UNDER_TEST
}

run_adguard_install() {
  run env \
    PATH="${TEST_BIN}:${PATH#${TEST_BIN}:}" \
    LL_STATE_DIR="${LL_STATE_DIR}" \
    LL_SECRETS_DIR="${LL_SECRETS_DIR}" \
    LL_TOOL="${LL_TOOL}" \
    TMPDIR="${TMPDIR}" \
    MOCK_ADGUARD_TARBALL="${MOCK_ADGUARD_TARBALL}" \
    MOCK_CURL_LOG="${MOCK_CURL_LOG}" \
    MOCK_TAR_LOG="${MOCK_TAR_LOG}" \
    MOCK_SHA_LOG="${MOCK_SHA_LOG}" \
    MOCK_SHA_INPUT="${MOCK_SHA_INPUT}" \
    MOCK_EVENTS="${MOCK_EVENTS}" \
    MOCK_SYSTEMCTL_LOG="${MOCK_SYSTEMCTL_LOG}" \
    MOCK_SHA_MODE="${MOCK_SHA_MODE}" \
    MOCK_EXPECTED_SHA256="${MOCK_EXPECTED_SHA256:-}" \
    MOCK_ADGUARD_ARCH="${MOCK_ADGUARD_ARCH}" \
    ADGUARD_EXTRACT_ROOT="${ADGUARD_EXTRACT_ROOT}" \
    bash "${SCRIPT_UNDER_TEST}"
}

assert_failed_state() {
  local state_file="${LL_STATE_DIR}/state/adguard.json"
  [[ "$(jq -r '.status' "${state_file}")" == "failed" ]]
  [[ -n "$(jq -r '.error' "${state_file}")" ]]
}

@test "AdGuard manifest pins and provenance match readonly installer constants" {
  manifest="$(sed '/^[[:space:]]*\/\//d' "${REPO_ROOT}/tools/adguard/manifest.jsonc")"
  manifest_version="$(printf '%s\n' "${manifest}" | jq -r '.pinned.adguard_version')"
  manifest_amd64="$(printf '%s\n' "${manifest}" | jq -r '.pinned.adguard_sha256_amd64')"
  manifest_arm64="$(printf '%s\n' "${manifest}" | jq -r '.pinned.adguard_sha256_arm64')"
  manifest_source="$(printf '%s\n' "${manifest}" | jq -r '.pinned.adguard_source_repository')"
  manifest_release="$(printf '%s\n' "${manifest}" | jq -r '.pinned.adguard_release_url')"
  manifest_date="$(printf '%s\n' "${manifest}" | jq -r '.pinned.adguard_capture_date')"
  script_version="$(sed -n 's/^readonly VER="\([^"]*\)".*/\1/p' "${REPO_ROOT}/tools/adguard/install.sh")"
  script_amd64="$(sed -n 's/^readonly SHA256_AMD64="\([^"]*\)"/\1/p' "${REPO_ROOT}/tools/adguard/install.sh")"
  script_arm64="$(sed -n 's/^readonly SHA256_ARM64="\([^"]*\)"/\1/p' "${REPO_ROOT}/tools/adguard/install.sh")"
  script_source="$(sed -n 's/^readonly SOURCE_REPOSITORY="\([^"]*\)"/\1/p' "${REPO_ROOT}/tools/adguard/install.sh")"
  script_release="$(sed -n 's/^readonly RELEASE_URL="\([^"]*\)"/\1/p' "${REPO_ROOT}/tools/adguard/install.sh")"
  script_date="$(sed -n 's/^readonly CAPTURE_DATE="\([^"]*\)"/\1/p' "${REPO_ROOT}/tools/adguard/install.sh")"

  [[ "${manifest_version}" == "${script_version}" ]]
  [[ "${manifest_amd64}" == "${script_amd64}" ]]
  [[ "${manifest_arm64}" == "${script_arm64}" ]]
  [[ "${manifest_source}" == "${script_source}" ]]
  [[ "${manifest_release}" == "${script_release}" ]]
  [[ "${manifest_date}" == "${script_date}" ]]
  [[ "${manifest_version}" == "v0.107.80" ]]
  [[ "${manifest_amd64}" =~ ^[0-9a-f]{64}$ ]]
  [[ "${manifest_arm64}" =~ ^[0-9a-f]{64}$ ]]
}

@test "AdGuard install refuses a tampered archive before extraction and cleans its temp directory" {
  printf 'tampered\n' >> "${MOCK_ADGUARD_TARBALL}"
  run_adguard_install
  assert_failure
  assert_output --partial "checksum mismatch for AdGuardHome_linux_amd64.tar.gz; refusing to extract"
  assert_failed_state
  [[ -s "${MOCK_CURL_LOG}" ]]
  [[ ! -e "${MOCK_TAR_LOG}" ]]
  [[ -z "$(find "${ADGUARD_EXTRACT_ROOT}" -type f -print -quit)" ]]
  [[ -z "$(find "${TMPDIR}" -mindepth 1 -print -quit)" ]]
}

@test "AdGuard install marks state failed for an unsupported architecture" {
  export MOCK_ADGUARD_ARCH="riscv64"
  run_adguard_install
  assert_failure
  assert_output --partial "unsupported arch: riscv64"
  assert_failed_state
  [[ ! -e "${MOCK_CURL_LOG}" ]]
  [[ ! -e "${MOCK_TAR_LOG}" ]]
}

@test "AdGuard install uses the arm64 asset and arm64 digest pin" {
  export MOCK_SHA_MODE="accept-pin"
  export MOCK_EXPECTED_SHA256="d5e17d0d724418ddef8b7723ed8ade7eef4e621ec5b0e43a341859cca71a3d8f"
  export MOCK_ADGUARD_ARCH="arm64"
  run_adguard_install
  assert_success
  assert_output --partial "done: http://192.0.2.10/"
  grep -Fq '/AdGuardHome_linux_arm64.tar.gz' "${MOCK_CURL_LOG}"
  grep -Fq "${MOCK_EXPECTED_SHA256}  " "${MOCK_SHA_INPUT}"
  grep -Fxq sha256sum "${MOCK_EVENTS}"
  grep -Fxq tar "${MOCK_EVENTS}"
  [[ "$(jq -r '.status' "${LL_STATE_DIR}/state/adguard.json")" == "deployed" ]]
}

@test "AdGuard install verifies a valid amd64 archive before extraction" {
  export MOCK_SHA_MODE="accept-pin"
  export MOCK_EXPECTED_SHA256="28593bc761d71469abdbc6f39ca42cbed763ec92b63082c729177b037ed51d18"
  run_adguard_install
  assert_success
  assert_output --partial "done: http://192.0.2.10/"
  grep -Fq '/AdGuardHome_linux_amd64.tar.gz' "${MOCK_CURL_LOG}"
  grep -Fq "${MOCK_EXPECTED_SHA256}  " "${MOCK_SHA_INPUT}"
  checksum_line="$(grep -nFx sha256sum "${MOCK_EVENTS}" | cut -d: -f1)"
  extract_line="$(grep -nFx tar "${MOCK_EVENTS}" | cut -d: -f1)"
  [[ "${checksum_line}" -lt "${extract_line}" ]]
  [[ -x "${INSTALL_DIR}/AdGuardHome" ]]
  [[ "$(grep '^schema_version:' "${INSTALL_DIR}/AdGuardHome.yaml")" == "schema_version: 34" ]]
  [[ "$(jq -r '.status' "${LL_STATE_DIR}/state/adguard.json")" == "deployed" ]]
}

@test "AdGuard re-run stops and upgrades an older installed version before writing the pinned schema" {
  install_mock "v0.107.52"
  export MOCK_SHA_MODE="accept-pin"
  export MOCK_EXPECTED_SHA256="28593bc761d71469abdbc6f39ca42cbed763ec92b63082c729177b037ed51d18"
  run_adguard_install
  assert_success
  assert_output --partial "upgrading AdGuard Home v0.107.52 to v0.107.80"
  grep -Fxq 'stop AdGuardHome' "${MOCK_SYSTEMCTL_LOG}"
  [[ -x "${INSTALL_DIR}/AdGuardHome" ]]
  [[ "$("${INSTALL_DIR}/AdGuardHome" --version)" == "AdGuard Home, version v0.107.80" ]]
  [[ "$(grep '^schema_version:' "${INSTALL_DIR}/AdGuardHome.yaml")" == "schema_version: 34" ]]
  [[ "$(jq -r '.status' "${LL_STATE_DIR}/state/adguard.json")" == "deployed" ]]
}

@test "AdGuard upgrade leaves the running older release alone when the archive fails verification" {
  install_mock "v0.107.52"
  printf 'old-config\n' > "${INSTALL_DIR}/AdGuardHome.yaml"
  printf 'tampered\n' >> "${MOCK_ADGUARD_TARBALL}"
  run_adguard_install
  assert_failure
  assert_output --partial "checksum mismatch"
  assert_failed_state
  [[ ! -e "${MOCK_TAR_LOG}" ]]
  [[ ! -e "${MOCK_SYSTEMCTL_LOG}" ]] || run grep -Fxq 'stop AdGuardHome' "${MOCK_SYSTEMCTL_LOG}"
  [[ ! -e "${MOCK_SYSTEMCTL_LOG}" ]] || assert_failure
  [[ "$("${INSTALL_DIR}/AdGuardHome" --version)" == "AdGuard Home, version v0.107.52" ]]
  [[ "$(cat "${INSTALL_DIR}/AdGuardHome.yaml")" == "old-config" ]]
}

@test "AdGuard re-run on the pinned version skips download and keeps schema version 34" {
  install_mock "v0.107.80"
  run_adguard_install
  assert_success
  [[ ! -e "${MOCK_CURL_LOG}" ]]
  [[ ! -e "${MOCK_TAR_LOG}" ]]
  [[ "$("${INSTALL_DIR}/AdGuardHome" --version)" == "AdGuard Home, version v0.107.80" ]]
  [[ "$(grep '^schema_version:' "${INSTALL_DIR}/AdGuardHome.yaml")" == "schema_version: 34" ]]
  [[ "$(jq -r '.status' "${LL_STATE_DIR}/state/adguard.json")" == "deployed" ]]
}

@test "AdGuard install fails without writing the pinned schema if the extracted binary is still old" {
  install_mock "v0.107.52"
  create_archive "v0.107.52" "${MOCK_ADGUARD_TARBALL}"
  export MOCK_SHA_MODE="accept-pin"
  export MOCK_EXPECTED_SHA256="28593bc761d71469abdbc6f39ca42cbed763ec92b63082c729177b037ed51d18"
  run_adguard_install
  assert_failure
  assert_output --partial "installed AdGuard Home version v0.107.52 does not match pinned version v0.107.80"
  assert_failed_state
  [[ ! -e "${INSTALL_DIR}/AdGuardHome.yaml" ]]
}
