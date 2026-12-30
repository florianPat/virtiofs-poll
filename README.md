# virtiofs with request polling

The `virtiofs` module of Ubuntu's 7.0 kernel (`fs/fuse/virtio_fs.c` and the FUSE headers it needs, tag
`Ubuntu-7.0.0-56.56` of the resolute kernel tree, GPL-2.0), plus a `poll_us` parameter: after a
synchronous request is queued, the sender busy-waits up to `poll_us` microseconds for the reply and ends
it itself, so the reply needs no interrupt, workqueue run and wakeup. FLUSH and WRITEs up to `poll_write_max`
bytes (64 KiB) are polled too; READ, larger WRITEs, FSYNC, lock waits and background requests are not.

The FUSE core is built into the Ubuntu kernel, so this only changes the transport module; the headers must
match the running kernel exactly.

Install in the guest with DKMS (needs `dkms` and `linux-headers-$(uname -r)`), then reboot or reload
`virtiofs`:

    sudo mkdir -p /usr/src/virtiofs-poll-1
    sudo cp -r Kbuild Makefile dkms.conf prepare-source.sh *.c *.h krunfs patches /usr/src/virtiofs-poll-1/
    sudo dkms install virtiofs-poll/1
    echo 'options virtiofs poll_us=50' | sudo tee /etc/modprobe.d/virtiofs-poll.conf

## krunfs

`krunfs/` is a patched copy of the whole FUSE file system for this mount, so that it asks the Mac less often. It
replaces the `virtiofs` module; the `fuse` built into the kernel stays untouched for everything else. The build takes
it where it can and otherwise the transport above alone.

`/sys/module/virtiofs/parameters/fast` is a bit mask, default 2015; 0 is the unchanged behaviour:

| Bit | Saves | Note |
|---|---|---|
| 1 | GETATTR of the directory before a create | a chmod or chown on the Mac still counts |
| 2 | LOOKUP before CREATE | |
| 4 | GETXATTR before the first write to a new file | |
| 8 | LOOKUP for mkdir of a directory that is known to exist | a name the Mac just deleted is noticed after about 20 ms |
| 16 | LOOKUP of missing names in a directory this guest made | names that may differ only in case still go to the Mac |
| 64 | waking the host for FORGET | sent with the next request, or after 4 ms |
| 128 | reading everything again after the Mac lost file events | names are looked up again; pages and listings stay if mtime, ctime and size are the same |
| 256 | READ of a file up to 32 KiB that is not cached | its contents come with the reply to OPEN; needs a libkrun that knows the flag |
| 512 | waking the host for RELEASE of a file opened for reading | sent with the next request, or after 4 ms, at most 4 at a time |
| 1024 | READDIR after the last entry of a directory | needs a libkrun that marks the last entry |


Independent of the mask, every user sees all files as their own and counts as their owner, as on Docker Desktop. The
host already answers with the uid that asks, but the guest caches the answer and would show it to everyone else.

### Kernel updates

DKMS builds the module for every kernel apt installs. The private FUSE headers must match that kernel, so
`prepare-source.sh` fetches its `fs/fuse` files from Ubuntu's kernel git (tag `Ubuntu-<version>`) and
applies `patches/virtiofs-poll.patch`. If the kernel is not a 7.0 Ubuntu kernel, the download fails or the
patch does not apply, the build fails and the stock `virtiofs` module is used after the reboot: the share
still works, but without polling, and without `/dev/virtiofs-notify` the notify agent cannot connect, so
libkrun keeps the short cache timeouts. If only `patches/krunfs.patch` does not apply or compile, the module is built
without krunfs. Nothing pins the kernel.

After changing the sources, regenerate the patch against the import:

    git diff 77929e5 HEAD -- virtio_fs.c fuse_i.h fuse_dev_i.h args.h > patches/virtiofs-poll.patch
    git diff --relative=krunfs 32df7a8 -- krunfs > patches/krunfs.patch

A change to `virtio_fs.c` has to be made in `krunfs/virtio_fs.c` too.

`/sys/module/virtiofs/parameters/poll_us` can be changed at run time.

## /dev/virtiofs-notify

virtio-fs in Linux has no queue for messages from the device, so the host cannot send FUSE
notifications. The module adds a misc device: set the mount tag with ioctl `_IOW('v', 1, char[36])`,
then write one complete FUSE notification (`fuse_out_header` with `unique` 0, `INVAL_INODE`,
`INVAL_ENTRY`, `DELETE` or `INC_EPOCH`) per write. It is handed to the mount's FUSE connection through the exported
`fuse_dev_operations.write_iter`, so fuse core stays untouched. `../notify-agent` forwards libkrun's
notifications from vsock port 1030 to this device.

Code 1000 is not FUSE: libkrun's report of a host change, which the module raises as inotify events, so
watchers in the guest (inotifywait, node's `fs.watch`, chokidar) see edits on the host. After the header:
`u64 parent`, `u64 child` (node ids, child 0 if the guest does not know it), `u32 mask` (`FS_MODIFY`,
`FS_ATTRIB`, `FS_CREATE`, `FS_DELETE`, optionally `FS_ISDIR`), `u32 namelen`, then the name and a NUL; any
other length, mask or a name with `/`, `.` or `..` fails with `EINVAL`. The events go to the parent
directory with the name, MODIFY and ATTRIB also to the child (looked up by name if the guest has not
cached it). A parent the guest has not cached has no watch, and the message does nothing. The child the
preceding `INVAL_ENTRY` dropped from that name gets ATTRIB when the event names another inode, as a local
unlink or rename over it would raise.

Events are only as complete as FSEvents: a host rename arrives as DELETE of the old name and CREATE of the
new one (no MOVED_FROM/MOVED_TO pair), several changes of a file within 20 ms arrive as one, and when
FSEvents drops events (a flood on the host) libkrun drops every cache but raises no events, so a watcher
misses those changes until the next one. Changes made in the guest raise their events locally and are not
echoed by the host.

A write takes its own reference on the FUSE connection while a lock keeps the mount's `fuse_dev` alive, and
sends through a private `fuse_dev`, so it cannot race with an unmount; without a mount it fails with
`ENODEV`. `tests/notify-unmount-stress.sh` hammers writes (INVAL_INODE, INVAL_ENTRY, code 1000) while
unmounting and mounting the share in a loop (boot with `slub_debug=FZPU`). `tests/poll-flip-stress.sh` flips
`poll_us` while stat, write and read loops run on the share.
