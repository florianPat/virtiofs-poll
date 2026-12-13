# virtiofs with request polling

The `virtiofs` module of Ubuntu's 7.0 kernel (`fs/fuse/virtio_fs.c` and the FUSE headers it needs, tag
`Ubuntu-7.0.0-44.44` of the resolute kernel tree, GPL-2.0), plus a `poll_us` parameter: after a
synchronous request is queued, the sender busy-waits up to `poll_us` microseconds for the reply and ends
it itself, so the reply needs no interrupt, workqueue run and wakeup. Data transfers (READ, WRITE, FSYNC,
...) and background requests are not polled.

The FUSE core is built into the Ubuntu kernel, so this only changes the transport module; the headers must
match the running kernel exactly.

Build and install in the guest (needs `linux-headers-$(uname -r)`), then reboot or reload `virtiofs`:

    make && sudo make install
    echo 'options virtiofs poll_us=50' | sudo tee /etc/modprobe.d/virtiofs-poll.conf

`/sys/module/virtiofs/parameters/poll_us` can be changed at run time.

## /dev/virtiofs-notify

virtio-fs in Linux has no queue for messages from the device, so the host cannot send FUSE
notifications. The module adds a misc device: set the mount tag with ioctl `_IOW('v', 1, char[36])`,
then write one complete FUSE notification (`fuse_out_header` with `unique` 0, `INVAL_INODE`,
`INVAL_ENTRY` or `DELETE`) per write. It is handed to the mount's FUSE connection through the exported
`fuse_dev_operations.write_iter`, so fuse core stays untouched. `../notify-agent` forwards libkrun's
notifications from vsock port 1030 to this device.

A write takes its own reference on the FUSE connection while a lock keeps the mount's `fuse_dev` alive, and
sends through a private `fuse_dev`, so it cannot race with an unmount; without a mount it fails with
`ENODEV`. `tests/notify-unmount-stress.sh` hammers writes while unmounting and mounting the share in a loop
(boot with `slub_debug=FZPU`).
