#!/bin/sh
# Usage: prepare-source.sh <kernel release>, run by DKMS in a copy of this directory before the build.
# The module carries private FUSE headers that must match the kernel exactly, so for any kernel other
# than the one the sources were imported from, fetch that kernel's virtiofs sources from Ubuntu's git
# and apply patches/virtiofs-poll.patch. A kernel this cannot handle fails the build, and the stock
# virtiofs module stays in use (no polling, no notifications, libkrun keeps short cache timeouts).
set -eu
IMPORTED=7.0.0-44.44
FILES="virtio_fs.c fuse_i.h fuse_dev_i.h args.h"
version=$(dpkg-query -W -f '${Version}' "linux-image-$1")
version=${version%%~*}
[ "$version" = "$IMPORTED" ] && [ -z "${FORCE_FETCH:-}" ] && exit 0
case $version in
  # shortcut: only the 7.0 kernels of Ubuntu 26.04 (also noble's HWE kernel); add trees as needed.
  7.0.0-*) tree=resolute ;;
  *) echo "virtiofs-poll: no source tree known for kernel $1 ($version)" >&2; exit 1 ;;
esac
fetch() { # <file> <destination>
  curl -fsS -o "$2" \
    "https://git.launchpad.net/~ubuntu-kernel/ubuntu/+source/linux/+git/$tree/plain/fs/fuse/$1?h=Ubuntu-$version"
}
for f in $FILES; do fetch "$f" "$f"; done
patch -p1 --forward < patches/virtiofs-poll.patch

krunfs() {
  for f in krunfs/*.c krunfs/*.h; do
    f=${f#krunfs/}
    case " $FILES " in
      *" $f "*) cp "$f" krunfs/ ;;
      *) fetch "$f" "krunfs/$f" ;;
    esac || return 1
  done
  patch -d krunfs -p1 --forward < patches/krunfs.patch
}
krunfs || { echo "virtiofs-poll: krunfs does not fit kernel $1, building without it" >&2; rm -rf krunfs; }
