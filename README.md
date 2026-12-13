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
