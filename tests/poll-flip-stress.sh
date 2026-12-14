#!/bin/sh
# Usage (as root, in the guest): poll-flip-stress.sh <dir on the share> [seconds]
# Flips poll_us between 0, 50 and 5000 every 0.2 s while stat, small-write and large-read loops run on
# the share, so senders switch between polling and interrupts mid-request. Fails on a loop error, a hung
# task or any new kernel log line.
set -eu
dir=$1 secs=${2:-30}
param=/sys/module/virtiofs/parameters/poll_us
old=$(cat "$param")
work=$dir/poll-flip-$$
mkdir -p "$work"
dd if=/dev/urandom of="$work/big" bs=1M count=64 status=none
sum=$(md5sum <"$work/big")
dmesg -C
end=$(( $(date +%s) + secs ))
trap 'echo "$old" >"$param"; rm -rf "$work"' EXIT

stats() { while [ "$(date +%s)" -lt "$end" ]; do stat "$work" "$work/big" >/dev/null; done; }
writes() {
	i=0
	while [ "$(date +%s)" -lt "$end" ]; do
		echo "$i" >"$work/w$1"
		[ "$(cat "$work/w$1")" = "$i" ] || { echo "write $1: read back wrong" >&2; exit 1; }
		i=$((i + 1))
	done
	echo "writer $1: $i writes"
}
reads() {
	n=0
	while [ "$(date +%s)" -lt "$end" ]; do
		echo 3 >/proc/sys/vm/drop_caches
		[ "$(md5sum <"$work/big")" = "$sum" ] || { echo "large read: wrong content" >&2; exit 1; }
		n=$((n + 1))
	done
	echo "reader: $n reads of 64 MiB"
}

stats & p1=$!
stats & p2=$!
writes 1 & p3=$!
writes 2 & p4=$!
reads & p5=$!
flips=0
while [ "$(date +%s)" -lt "$end" ]; do
	for v in 0 50 5000; do echo "$v" >"$param"; sleep 0.2; flips=$((flips + 1)); done
done
fail=0
for p in $p1 $p2 $p3 $p4 $p5; do wait "$p" || fail=1; done
echo "poll_us flips: $flips"
if dmesg | grep -v "drop_caches: "; then fail=1; fi
[ "$fail" = 0 ] && echo PASS || { echo FAIL; exit 1; }
