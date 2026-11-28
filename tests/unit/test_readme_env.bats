#!/usr/bin/env bats

load helpers/load.bash

readme_default() {
  awk -F'|' -v variable="\`$1\`" '
    {
      name = $2
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", name)
      if (name == variable) {
        value = $3
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
        gsub(/`/, "", value)
        print value
        exit
      }
    }
  ' "${REPO_ROOT}/README.md"
}

expected_default() {
  case "$1" in
    LL_PRESET) printf '%s' 'standard' ;;
    LL_BRIDGE) printf '%s' 'vmbr0' ;;
    LL_STORAGE) printf '%s' 'local-lvm' ;;
    LL_TEMPLATE_STORAGE) printf '%s' 'local' ;;
    LL_IP_MODE) printf '%s' 'dhcp' ;;
    LL_STATE_DIR) printf '%s' '/var/lib/lidless' ;;
    LL_SECRETS_DIR) printf '%s' '${LL_STATE_DIR}/secrets' ;;
    LL_LOG_FILE) printf '%s' '/var/log/lidless-install.log' ;;
    LL_SMOKE) printf '%s' '0' ;;
    LL_FORCE) printf '%s' '0' ;;
    LL_DRY_RUN) printf '%s' '0' ;;
    LL_INCLUDE_SECRETS_JSON) printf '%s' '0' ;;
    LL_VMID_START) printf '%s' '200 (9000 when LL_SMOKE=1)' ;;
    LL_HOSTNAME) printf '%s' 'll-<tool> (ll-smoke-<tool> when LL_SMOKE=1)' ;;
    LL_JSON_OUT) printf '%s' '/root/lidless-<tool>.json' ;; # content-guard: allow infrastructure/root-path
    LL_VERSION) printf '%s' 'v0.1.0' ;;
    LL_REPO) printf '%s' 'lidless-labs/lidless-proxmox' ;;
    LL_REAPER_LOG) printf '%s' '/var/log/lidless-smoke-reaper.log' ;;
    LL_REAPER_MAX_AGE_MIN) printf '%s' '90' ;;
    LL_REAPER_BAND_LO) printf '%s' '9000' ;;
    LL_REAPER_BAND_HI) printf '%s' '9099' ;;
    LL_REAPER_CONF_DIR) printf '%s' '/etc/pve/lxc' ;;
    *) return 1 ;;
  esac
}

read_user_env_names() {
  local references
  references="$(grep -hoE '\$\{?LL_[A-Z0-9_]+' \
    "${REPO_ROOT}/bootstrap.sh" \
    "${REPO_ROOT}"/lib/*.sh \
    "${REPO_ROOT}"/tools/*.sh \
    "${REPO_ROOT}"/tools/*/*.sh)" || return 1
  [[ -n "${references}" ]] || return 1
  printf '%s\n' "${references}" \
    | sed -E 's/^\$\{?//' \
    | grep -vE '^(LL_LIB_DIR|LL_REPO_ROOT|LL_TOOLS_DIR|LL_TOOL|LL_NON_INTERACTIVE|_LL_EUID|LL_TEST_)' \
    | sort -u
}

@test "README lists every user-facing LL variable referenced by scripts" {
  local variable names
  names="$(read_user_env_names)" || return 1
  [[ -n "${names}" ]] || return 1
  while IFS= read -r variable; do
    [[ -n "${variable}" ]] || continue
    grep -Fq "| \`${variable}\` |" "${REPO_ROOT}/README.md" || {
      printf 'README.md is missing %s\n' "${variable}" >&2
      return 1
    }
  done <<< "${names}"
}

@test "README defaults match the reviewed environment defaults" {
  local variable expected actual names
  names="$(read_user_env_names)" || return 1
  [[ -n "${names}" ]] || return 1
  while IFS= read -r variable; do
    [[ -n "${variable}" ]] || continue
    if ! expected="$(expected_default "${variable}")"; then
      printf 'No expected-default fixture for %s\n' "${variable}" >&2
      return 1
    fi
    actual="$(readme_default "${variable}")"
    [[ "${actual}" == "${expected}" ]] || {
      printf 'README.md default for %s is %s, expected %s\n' "${variable}" "${actual}" "${expected}" >&2
      return 1
    }
  done <<< "${names}"
}
