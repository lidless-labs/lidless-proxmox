#!/usr/bin/env bats
# AdGuard Home release pin and fail-closed archive verification tests.
load helpers/load.bash

setup() {
  export TEST_BIN="${BATS_TEST_TMPDIR}/bin"
  export LL_STATE_DIR="${BATS_TEST_TMPDIR}/var/lib/lidless"
  export LL_SECRETS_DIR="${LL_STATE_DIR}/secrets"
  export LL_TOOL="adguard"
  export TMPDIR="${BATS_TEST_TMPDIR}/tmp"
  export MOCK_ADGUARD_TARBALL="${BATS_TEST_TMPDIR}/AdGuardHome_linux_amd64.tar.gz"
  export MOCK_TAR_LOG="${BATS_TEST_TMPDIR}/tar.log"
  export MOCK_CURL_LOG="${BATS_TEST_TMPDIR}/curl.log"

  mkdir -p "${TEST_BIN}" "${LL_STATE_DIR}/state" "${LL_SECRETS_DIR}" "${TMPDIR}"
  mkdir -p "${BATS_TEST_TMPDIR}/archive/AdGuardHome"
  printf 'fixture binary\n' > "${BATS_TEST_TMPDIR}/archive/AdGuardHome/AdGuardHome"
  tar -czf "${MOCK_ADGUARD_TARBALL}" -C "${BATS_TEST_TMPDIR}/archive" AdGuardHome
  # Appending data changes the archive digest without invoking extraction.
  printf 'tampered\n' >> "${MOCK_ADGUARD_TARBALL}"

  cat > "${TEST_BIN}/apt-get" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  cat > "${TEST_BIN}/dpkg" <<'EOF'
#!/usr/bin/env bash
[[ "${1:-}" == "--print-architecture" ]] || exit 1
printf '%s\n' "${MOCK_ADGUARD_ARCH:-amd64}"
EOF
  cat > "${TEST_BIN}/curl" <<'EOF'
#!/usr/bin/env bash
out=""
while (($#)); do
  case "$1" in
    -o)
      out="$2"
      shift 2
      ;;
    -*) shift ;;
    *) shift ;;
  esac
done
printf '%s\n' called >> "${MOCK_CURL_LOG}"
cp "${MOCK_ADGUARD_TARBALL}" "${out}"
EOF
  cat > "${TEST_BIN}/tar" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${MOCK_TAR_LOG}"
EOF
  chmod +x "${TEST_BIN}"/*
  export PATH="${TEST_BIN}:${PATH}"

  SCRIPT_UNDER_TEST="${BATS_TEST_TMPDIR}/install-under-test.sh"
  cp "${REPO_ROOT}/tools/adguard/install.sh" "${SCRIPT_UNDER_TEST}"
  sed -i \
    -e "s|INSTALL_DIR=\"/opt/AdGuardHome\"|INSTALL_DIR=\"${BATS_TEST_TMPDIR}/opt/AdGuardHome\"|" \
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
    MOCK_TAR_LOG="${MOCK_TAR_LOG}" \
    MOCK_CURL_LOG="${MOCK_CURL_LOG}" \
    MOCK_ADGUARD_ARCH="${MOCK_ADGUARD_ARCH:-amd64}" \
    bash "${SCRIPT_UNDER_TEST}"
}

@test "AdGuard manifest pins match install.sh and have SHA-256 values for supported architectures" {
  manifest="$(sed '/^[[:space:]]*\/\//d' "${REPO_ROOT}/tools/adguard/manifest.jsonc")"
  manifest_version="$(printf '%s\n' "${manifest}" | jq -r '.pinned.adguard_version')"
  manifest_amd64="$(printf '%s\n' "${manifest}" | jq -r '.pinned.adguard_sha256_amd64')"
  manifest_arm64="$(printf '%s\n' "${manifest}" | jq -r '.pinned.adguard_sha256_arm64')"
  script_version="$(sed -n 's/^VER="\([^"]*\)".*/\1/p' "${REPO_ROOT}/tools/adguard/install.sh")"
  script_amd64="$(sed -n 's/^readonly SHA256_AMD64="\([^"]*\)"/\1/p' "${REPO_ROOT}/tools/adguard/install.sh")"
  script_arm64="$(sed -n 's/^readonly SHA256_ARM64="\([^"]*\)"/\1/p' "${REPO_ROOT}/tools/adguard/install.sh")"

  [[ "${manifest_version}" == "${script_version}" ]]
  [[ "${manifest_amd64}" == "${script_amd64}" ]]
  [[ "${manifest_arm64}" == "${script_arm64}" ]]
  [[ "${manifest_version}" == "v0.107.80" ]]
  [[ "${manifest_amd64}" =~ ^[0-9a-f]{64}$ ]]
  [[ "${manifest_arm64}" =~ ^[0-9a-f]{64}$ ]]
}

@test "AdGuard install refuses a tampered archive before extraction" {
  run_adguard_install
  assert_failure
  assert_output --partial "checksum mismatch for AdGuardHome_linux_amd64.tar.gz; refusing to extract"
  [[ -s "${MOCK_CURL_LOG}" ]]
  [[ ! -e "${MOCK_TAR_LOG}" ]]
  [[ ! -e "${BATS_TEST_TMPDIR}/opt/AdGuardHome/AdGuardHome" ]]
  [[ -z "$(find "${BATS_TEST_TMPDIR}/opt" -type f -print -quit 2>/dev/null)" ]]
}

@test "AdGuard install rejects an unknown architecture before downloading" {
  export MOCK_ADGUARD_ARCH="riscv64"
  run_adguard_install
  assert_failure
  assert_output --partial "unsupported arch: riscv64"
  [[ ! -e "${MOCK_CURL_LOG}" ]]
  [[ ! -e "${MOCK_TAR_LOG}" ]]
}
