#!/bin/sh
# Ubuntu 24.04 restricts user namespaces. Allow only the sandbox helper
# to create them on disposable GitHub runners. Keep WebKit sandboxing on.
set -eu
test "${GITHUB_ACTIONS:-}" = true
if test "$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null || true)" = 1; then
  sudo apparmor_parser -r <<'PROFILE'
abi <abi/4.0>,
include <tunables/global>
profile nimi-ci-bwrap /usr/bin/bwrap flags=(unconfined) {
  userns,
}
PROFILE
fi
