#!/bin/sh
# Usage (as root, in the guest, cwd outside the share): notify-unmount-stress.sh <mountpoint> [seconds] [writers]
# Writes INVAL_INODE, INVAL_ENTRY and fsnotify (code 1000) messages to /dev/virtiofs-notify from several
# processes while the virtiofs mount at <mountpoint> is unmounted and mounted again in a loop, so writes
# race with the teardown of the FUSE connection. Stop everything that uses the share first. Boot with
# slub_debug=FZPU so a use of freed memory oopses or shows up as "Poison overwritten" in dmesg; the
# script fails on any such line.
set -eu
mp=$1 secs=${2:-600} writers=${3:-4}
tag=$(awk -v mp="$mp" '$2 == mp && $3 == "virtiofs" {print $1}' /proc/mounts)
[ -n "$tag" ] || { echo "no virtiofs mount at $mp" >&2; exit 2; }
cd /
dmesg -C

writer() {
	python3 - "$tag" "$secs" <<'PY'
import errno, fcntl, os, struct, sys, time
tag, secs = sys.argv[1].encode(), float(sys.argv[2])
fd = os.open("/dev/virtiofs-notify", os.O_WRONLY)
fcntl.ioctl(fd, 0x40247601, tag.ljust(36, b"\0"))
# fuse_out_header (len, code, unique 0) + body; INVAL_INODE of the root (off -1: attributes only),
# INVAL_ENTRY and a MODIFY event for a name in the root that does not exist, which takes a FUSE lookup
name = b"stress-missing\0"
msgs = [struct.pack("<IiQ", 40, 2, 0) + struct.pack("<Qqq", 1, -1, 0),
        struct.pack("<IiQ", 32 + len(name), 3, 0) + struct.pack("<QII", 1, len(name) - 1, 0) + name,
        struct.pack("<IiQ", 40 + len(name), 1000, 0) + struct.pack("<QQII", 1, 0, 2, len(name) - 1) + name]
ok = gone = n = 0
end = time.monotonic() + secs
while time.monotonic() < end:
    n += 1
    try:
        os.write(fd, msgs[n % len(msgs)])
        ok += 1
    except OSError as e:
        if e.errno not in (errno.ENODEV, errno.ENOENT):
            raise
        gone += 1
print(f"writer: {ok} delivered, {gone} without a mount")
PY
}

i=0
while [ "$i" -lt "$writers" ]; do writer & i=$((i + 1)); done

end=$(( $(date +%s) + secs ))
cycles=0 busy=0
while [ "$(date +%s)" -lt "$end" ]; do
	if umount "$mp" 2>/dev/null; then
		mount -t virtiofs "$tag" "$mp"
		cycles=$((cycles + 1))
	else
		busy=$((busy + 1))
		sleep 0.1
	fi
done
wait
grep -qs " $mp virtiofs " /proc/mounts || mount -t virtiofs "$tag" "$mp"
echo "unmount/mount cycles: $cycles, busy: $busy"
if dmesg | grep -E 'BUG|Oops|Poison|KFENCE|general protection|use-after-free|WARNING'; then
	echo FAIL
	exit 1
fi
echo PASS
