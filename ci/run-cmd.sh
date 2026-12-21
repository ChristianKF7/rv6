#!/usr/bin/env bash
# Boot rv6 in QEMU on a fresh file system image, wait for the shell prompt,
# type one command, and print the console output until the command reports
# a result (or the kernel panics) or the timeout expires.
#
#   ci/run-cmd.sh "usertests killzero" [timeout-seconds]
#
# Extra make variables (e.g. RUST_MODE=release, FS=lfs) are taken from the
# environment variable MAKEARGS. Exits 0 only if "ALL TESTS PASSED" is seen.
set -uo pipefail

cmd="$1"
timeout="${2:-300}"

# Rebuild user programs and fs.img without USERTEST, so init starts a shell.
rm -f user/*.o user/_* fs.img kernel/kernel
make ${MAKEARGS:-} kernel/kernel fs.img >/dev/null 2>&1 || {
  echo "build failed" >&2
  exit 2
}

coproc QEMU { exec timeout "$timeout" make ${MAKEARGS:-} qemu 2>&1; }
sent=0
status=1
while IFS= read -r -t "$timeout" line <&"${QEMU[0]}"; do
  printf '%s\n' "$line"
  # The "$ " prompt has no newline, so key off init's message instead.
  if [[ $sent -eq 0 && $line == *'init: starting sh'* ]]; then
    sleep 1
    printf '%s\n' "$cmd" >&"${QEMU[1]}"
    sent=1
  fi
  case "$line" in
    *'ALL TESTS PASSED'*) status=0; break ;;
    *'SOME TESTS FAILED'*|*panic*) status=1; break ;;
  esac
done
# Give the console a moment to drain, then stop QEMU.
sleep 1
pkill -f qemu-system 2>/dev/null
exit $status
