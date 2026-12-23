#!/bin/zsh
# Builds and runs every unit test, printing only problems and the summary.
cd "${0:A:h}/.." || exit 1
log=$(mktemp)
swift test > $log 2>&1; code=$?
if (( code )); then
  sed $'s/\e\\[[0-9;]*m//g' $log | grep -E 'error:|✘|recorded an issue|fatal|Crash' | cut -c1-300 | sort -u | head -30
fi
sed $'s/\e\\[[0-9;]*m//g' $log | grep -E 'Test run with|warning: .*(unused|deprecated|never)' | sort -u
rm -f $log; exit $code
