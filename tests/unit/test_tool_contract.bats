#!/usr/bin/env bats
# Contract checks for every installable tool and its manifest.
load helpers/load.bash

contract_failure() {
  printf 'tool contract failed: %s: %s: %s\n' "$1" "$2" "$3" >&2
  return 1
}

escape_ere() {
  printf '%s\n' "$1" | sed 's/[][(){}.^$*+?|\\]/\\&/g'
}

script_sources_repo_lib() {
  local script="$1"
  local normalized
  normalized="$(sed ':join; /\\$/ { N; s/\\\n//; b join; }' "${script}" | sed '/^[[:space:]]*#/d')"
  grep -Eq '^([^#]*[[:space:];|&])?([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]+[[:space:]]+)*(builtin[[:space:]]+)?(source|\.)[[:space:]]+[^;|&]*(lib/|\$\{?[A-Za-z_][A-Za-z0-9_]*LIB[A-Za-z0-9_]*\}?)' <<<"${normalized}"
}

@test "lib source detection catches direct, variable, builtin, env-prefixed, and continued sources" {
  local fixture_dir="${BATS_TEST_TMPDIR}/source-fixtures"
  mkdir -p "${fixture_dir}"

  cat >"${fixture_dir}/direct.sh" <<'EOF'
source "${REPO_ROOT}/lib/helper.sh"
EOF
  cat >"${fixture_dir}/lib-variable.sh" <<'EOF'
source "${LL_LIB_DIR}/x.sh"
EOF
  cat >"${fixture_dir}/builtin.sh" <<'EOF'
builtin source "${LL_LIB_DIR}/helper.sh"
EOF
  cat >"${fixture_dir}/dot.sh" <<'EOF'
. "${LL_LIB_DIR}/x.sh"
EOF
  cat >"${fixture_dir}/env-prefixed.sh" <<'EOF'
LL_LIB_DIR=/repo/lib source "${LL_LIB_DIR}/helper.sh"
EOF
  cat >"${fixture_dir}/continued.sh" <<'EOF'
source \
  "${LL_LIB_DIR}/helper.sh"
EOF

  for fixture in "${fixture_dir}"/*.sh; do
    if ! script_sources_repo_lib "${fixture}"; then
      contract_failure "source-fixture" "${fixture##*/}" "lib source was not detected"
      return 1
    fi
  done
}

@test "every tool manifest and its scripts satisfy the tool contract" {
  local tools_dir="${REPO_ROOT}/tools"
  local manifest tool manifest_json install_script verify_script pin_key pin_value escaped_pin pin_pattern normalized_script
  local preset key
  local -a manifests tool_dirs

  shopt -s nullglob
  manifests=("${tools_dir}"/*/manifest.jsonc)
  tool_dirs=("${tools_dir}"/*/)
  (( ${#manifests[@]} > 0 )) || {
    contract_failure "tools" "manifest.jsonc" "no tool manifests found"
    return 1
  }

  # scratch is an intentional manifest-only example, not an installable tool.
  local -a no_install_allowlist=(scratch)

  for manifest in "${manifests[@]}"; do
    tool="$(basename "$(dirname "${manifest}")")"
    install_script="${tools_dir}/${tool}/install.sh"
    verify_script="${tools_dir}/${tool}/verify.sh"

    if [[ ! -f "${install_script}" ]]; then
      if [[ " ${no_install_allowlist[*]} " == *" ${tool} "* ]]; then
        continue
      fi
      contract_failure "${tool}" "install.sh" "missing; tool is not in the no-install allowlist"
      return 1
    fi

    [[ -f "${verify_script}" ]] || {
      contract_failure "${tool}" "verify.sh" "missing"
      return 1
    }
    [[ -x "${install_script}" ]] || {
      contract_failure "${tool}" "install.sh" "must be executable"
      return 1
    }
    [[ -x "${verify_script}" ]] || {
      contract_failure "${tool}" "verify.sh" "must be executable"
      return 1
    }

    manifest_json="$(sed 's://.*$::g' "${manifest}" | jq -c .)" || {
      contract_failure "${tool}" "manifest.jsonc" "must parse as JSON after stripping // comments"
      return 1
    }

    [[ "$(jq -r '.name // empty' <<<"${manifest_json}")" == "${tool}" ]] || {
      contract_failure "${tool}" ".name" "must equal the tool directory name"
      return 1
    }

    for preset in minimal standard; do
      for key in ram_mb disk_gb cores; do
        if ! jq -e --arg preset "${preset}" --arg key "${key}" \
          '.presets[$preset][$key] | type == "number" and floor == . and . > 0' \
          <<<"${manifest_json}" >/dev/null; then
          contract_failure "${tool}" ".presets.${preset}.${key}" "must be a positive integer"
          return 1
        fi
      done
    done

    if ! jq -e '.ports | type == "array" and all(.[]; type == "number" and floor == . and . >= 1 and . <= 65535)' \
      <<<"${manifest_json}" >/dev/null; then
      contract_failure "${tool}" ".ports" "must be an array of integers from 1 through 65535"
      return 1
    fi

    if ! jq -e '.template_pattern | type == "string" and length > 0' \
      <<<"${manifest_json}" >/dev/null; then
      contract_failure "${tool}" ".template_pattern" "must be a non-empty string"
      return 1
    fi

    while IFS=$'\t' read -r pin_key pin_value; do
      [[ -n "${pin_key}" ]] || continue
      pin_value="${pin_value#v}"
      escaped_pin="$(escape_ere "${pin_value}")"
      pin_pattern="^([^#]*[[:space:];|&])?[A-Za-z_][A-Za-z0-9_]*=[\"']?v?${escaped_pin}[\"']?([[:space:];|&]|$|#)"
      if ! normalized_script="$(sed ':join; /\\$/ { N; s/\\\n//; b join; }' "${install_script}" | sed '/^[[:space:]]*#/d')" \
        || ! grep -Eq "${pin_pattern}" <<<"${normalized_script}"; then
        contract_failure "${tool}" ".pinned.${pin_key}" "value '${pin_value}' does not appear in install.sh"
        return 1
      fi
    done < <(jq -r '(.pinned // {}) | to_entries[] | select(.key | test("_version$")) | [.key, (.value | tostring)] | @tsv' <<<"${manifest_json}")

    for key in install.sh verify.sh; do
      if script_sources_repo_lib "${tools_dir}/${tool}/${key}"; then
        contract_failure "${tool}" "${key}" "must not source files from lib/"
        return 1
      fi
    done
  done

  # Catch tool directories that have not added a manifest, including new tools
  # that would otherwise evade the manifest-driven loop above.
  for tool_dir in "${tool_dirs[@]}"; do
    tool="$(basename "${tool_dir%/}")"
    [[ -f "${tools_dir}/${tool}/manifest.jsonc" ]] || {
      contract_failure "${tool}" "manifest.jsonc" "missing"
      return 1
    }
  done
}
