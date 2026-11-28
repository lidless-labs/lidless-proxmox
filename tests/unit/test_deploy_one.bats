#!/usr/bin/env bats
# deploy-one.sh sourced with LL_TEST_MODE=1 so main() does not run.
load helpers/load.bash

# Run deploy-one in a contained sub-shell (its `set -e` stays out of bats).
run_deploy() {
  run env LL_TEST_MODE=1 \
    LL_STATE_DIR="${LL_STATE_DIR}" LL_SECRETS_DIR="${LL_SECRETS_DIR}" LL_LOG_FILE="${LL_LOG_FILE}" \
    PATH="${REPO_ROOT}/tests/unit/fixtures/bin:${PATH}" \
    bash -c "source '${REPO_ROOT}/lib/deploy-one.sh'; $*"
}

@test "read_manifest resolves fields from the real adguard manifest" {
  run_deploy 'read_manifest adguard .name'
  assert_success
  assert_output "adguard"
}

@test "read_manifest reads a preset resource value" {
  run_deploy 'read_manifest adguard ".presets.\"standard\".ram_mb"'
  assert_success
  assert_output "1024"
}

@test "resolve_template returns an installed matching volid" {
  MOCK_PVEAM_LIST="local:vztmpl/debian-12-standard_12.7-1_amd64.tar.zst" \
    run_deploy 'MOCK_PVEAM_LIST="local:vztmpl/debian-12-standard_12.7-1_amd64.tar.zst" resolve_template debian-12-standard'
  assert_success
  assert_output --partial "debian-12-standard"
}

@test "deploy_one dry-run plans without creating a container" {
  export MOCK_PVEAM_LIST="local:vztmpl/debian-12-standard_12.7-1_amd64.tar.zst"
  export MOCK_PCT_CALLS_LOG="${BATS_TEST_TMPDIR}/pct.log"
  : > "${MOCK_PCT_CALLS_LOG}"
  run env LL_TEST_MODE=1 LL_DRY_RUN=1 LL_PRESET=standard \
    LL_STATE_DIR="${LL_STATE_DIR}" LL_SECRETS_DIR="${LL_SECRETS_DIR}" LL_LOG_FILE="${LL_LOG_FILE}" \
    MOCK_PVEAM_LIST="${MOCK_PVEAM_LIST}" MOCK_PCT_CALLS_LOG="${MOCK_PCT_CALLS_LOG}" \
    PATH="${REPO_ROOT}/tests/unit/fixtures/bin:${PATH}" \
    bash -c "source '${REPO_ROOT}/lib/deploy-one.sh'; deploy_one adguard"
  assert_success
  assert_output --partial "[dry-run]"
  # No container should have been created.
  run grep -c "pct create" "${MOCK_PCT_CALLS_LOG}"
  assert_output "0"
}

@test "deploy_one rejects an unknown tool" {
  run_deploy 'deploy_one totally-not-a-tool'
  assert_failure
}

@test "deploy_one rejects scratch before pct calls, including dry-run" {
  export MOCK_PCT_CALLS_LOG="${BATS_TEST_TMPDIR}/pct-scratch.log"
  export MOCK_QM_CALLS_LOG="${BATS_TEST_TMPDIR}/qm-scratch.log"
  export MOCK_PVEAM_LIST="local:vztmpl/debian-12-standard_12.7-1_amd64.tar.zst"
  : > "${MOCK_PCT_CALLS_LOG}"
  : > "${MOCK_QM_CALLS_LOG}"
  run env LL_TEST_MODE=1 LL_DRY_RUN=0 \
    LL_STATE_DIR="${LL_STATE_DIR}" LL_SECRETS_DIR="${LL_SECRETS_DIR}" LL_LOG_FILE="${LL_LOG_FILE}" \
    MOCK_PVEAM_LIST="${MOCK_PVEAM_LIST}" MOCK_PCT_CALLS_LOG="${MOCK_PCT_CALLS_LOG}" \
    MOCK_QM_CALLS_LOG="${MOCK_QM_CALLS_LOG}" \
    PATH="${REPO_ROOT}/tests/unit/fixtures/bin:${PATH}" \
    bash -c "source '${REPO_ROOT}/lib/deploy-one.sh'; deploy_one scratch"
  assert_failure 2
  assert_output --partial "install.sh"
  assert_output --partial "from a checkout, run bash tools/scratch/scratch.sh"
  [[ ! -s "${MOCK_PCT_CALLS_LOG}" ]]
  [[ ! -s "${MOCK_QM_CALLS_LOG}" ]]

  : > "${MOCK_PCT_CALLS_LOG}"
  : > "${MOCK_QM_CALLS_LOG}"
  run env LL_TEST_MODE=1 LL_DRY_RUN=1 \
    LL_STATE_DIR="${LL_STATE_DIR}" LL_SECRETS_DIR="${LL_SECRETS_DIR}" LL_LOG_FILE="${LL_LOG_FILE}" \
    MOCK_PVEAM_LIST="${MOCK_PVEAM_LIST}" MOCK_PCT_CALLS_LOG="${MOCK_PCT_CALLS_LOG}" \
    MOCK_QM_CALLS_LOG="${MOCK_QM_CALLS_LOG}" \
    PATH="${REPO_ROOT}/tests/unit/fixtures/bin:${PATH}" \
    bash -c "source '${REPO_ROOT}/lib/deploy-one.sh'; deploy_one scratch"
  assert_failure 2
  assert_output --partial "install.sh"
  [[ ! -s "${MOCK_PCT_CALLS_LOG}" ]]
  [[ ! -s "${MOCK_QM_CALLS_LOG}" ]]
}

@test "require_tool_files rejects a fixture tool missing verify.sh" {
  local fixture_tools="${BATS_TEST_TMPDIR}/tools"
  mkdir -p "${fixture_tools}/incomplete"
  touch "${fixture_tools}/incomplete/manifest.jsonc" "${fixture_tools}/incomplete/install.sh"
  run env LL_TEST_MODE=1 LL_TEST_TOOLS_DIR="${fixture_tools}" \
    LL_STATE_DIR="${LL_STATE_DIR}" LL_SECRETS_DIR="${LL_SECRETS_DIR}" LL_LOG_FILE="${LL_LOG_FILE}" \
    PATH="${REPO_ROOT}/tests/unit/fixtures/bin:${PATH}" \
    bash -c "source '${REPO_ROOT}/lib/deploy-one.sh'; deploy_one incomplete"
  assert_failure 2
  assert_output --partial "verify.sh"
}

@test "require_tool_files accepts adguard" {
  run_deploy 'require_tool_files adguard'
  assert_success
}

@test "an exported LL_TOOLS_DIR is ignored outside test mode" {
  run env -u LL_TEST_MODE -u LL_TEST_TOOLS_DIR LL_TOOLS_DIR="${BATS_TEST_TMPDIR}/untrusted-tools" \
    bash -c "source '${REPO_ROOT}/lib/deploy-one.sh'; [[ \"\${LL_TOOLS_DIR}\" == \"\${LL_REPO_ROOT}/tools\" ]]"
  assert_success
}

@test "deploy_one rejects invalid tool names" {
  for tool in ../x a/b ..; do
    run_deploy "deploy_one '${tool}'"
    assert_failure 2
    assert_output --partial "invalid tool name"
  done
}

@test "deploy_one validates files before skipping an already deployed tool" {
  local fixture_tools="${BATS_TEST_TMPDIR}/deployed-tools"
  local fixture_state="${BATS_TEST_TMPDIR}/deployed-state"
  mkdir -p "${fixture_tools}/partial" "${fixture_state}/state"
  cp "${REPO_ROOT}/tools/adguard/manifest.jsonc" "${fixture_tools}/partial/manifest.jsonc"
  cp "${REPO_ROOT}/tools/adguard/verify.sh" "${fixture_tools}/partial/verify.sh"
  printf '{"status":"deployed"}\n' > "${fixture_state}/state/partial.json"
  run env LL_TEST_MODE=1 LL_TEST_TOOLS_DIR="${fixture_tools}" \
    LL_STATE_DIR="${fixture_state}" LL_SECRETS_DIR="${fixture_state}/secrets" LL_LOG_FILE="${LL_LOG_FILE}" \
    PATH="${REPO_ROOT}/tests/unit/fixtures/bin:${PATH}" \
    bash -c "source '${REPO_ROOT}/lib/deploy-one.sh'; deploy_one partial"
  assert_failure 2
  assert_output --partial "install.sh"
}

@test "a directly executed deploy-one refuses to run in test mode" {
  run env LL_TEST_MODE=1 LL_TEST_TOOLS_DIR="${BATS_TEST_TMPDIR}/tools" bash "${REPO_ROOT}/lib/deploy-one.sh" adguard
  assert_failure 2
  assert_output --partial "LL_TEST_MODE is set"
}

@test "main rejects an invalid tool name before any host checks" {
  run bash -c "source '${REPO_ROOT}/lib/deploy-one.sh'; check_root() { echo CHECKED; }; main ../escape"
  assert_failure 2
  refute_output --partial "CHECKED"
  assert_output --partial "invalid tool name"
}
