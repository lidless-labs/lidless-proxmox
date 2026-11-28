#!/usr/bin/env bats

load helpers/load.bash

@test "README lists variables with defaults in deploy-one and bootstrap" {
  for script in lib/deploy-one.sh bootstrap.sh; do
    while IFS= read -r variable; do
      [[ -n "${variable}" ]] || continue
      grep -Fq "| \`${variable}\` |" "${REPO_ROOT}/README.md" || {
        printf 'README.md is missing %s from %s\n' "${variable}" "${script}" >&2
        return 1
      }
    done < <(sed -nE \
      -e 's/^[[:space:]]*:[[:space:]]*"\$\{(LL_[A-Z_]+):=.*/\1/p' \
      -e 's/.*\$\{(LL_[A-Z_]+):-[^}]*\}.*/\1/p' \
      "${REPO_ROOT}/${script}" | grep -v '^LL_TEST_MODE$')
  done
}
