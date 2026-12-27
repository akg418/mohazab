#!/bin/sh
# Run every package's tests in parallel. Missing toolchains are reported, not hidden.
cd "$(dirname "$0")/.." || exit 1
out=$(mktemp -d); trap 'rm -r "$out"' EXIT
run() { name=$1; tool=$2; shift 2
  command -v "$tool" >/dev/null || { echo "skipped: no $tool" >"$out/$name.log"; echo skip >"$out/$name"; return; }
  if sh -c "$*" >"$out/$name.log" 2>&1; then echo ok; else echo FAIL; fi >"$out/$name"; }
run data python3 "python3 scripts/build.py --check" &
run js node "cd packages/js && node --test" &
run python python3 "cd packages/python && python3 -m unittest discover -s tests" &
run go go "cd packages/go && go vet ./... && go test ./..." &
run php php "php packages/php/tests/run.php" &
run dart dart "cd packages/dart && dart test" &
wait; code=0
for n in data js python go php dart; do s=$(cat "$out/$n"); echo "$n: $s"; [ "$s" = ok ] || tail -25 "$out/$n.log"; [ "$s" = FAIL ] && code=1; done
exit $code
