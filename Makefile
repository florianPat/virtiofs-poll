KDIR ?= /lib/modules/$(shell uname -r)/build

# Without krunfs, or if it does not compile for this kernel, the polling transport alone.
all:
	{ [ -d krunfs ] && $(MAKE) -C $(KDIR) M=$(CURDIR)/krunfs modules && cp krunfs/virtiofs.ko virtiofs.ko; } || \
	  $(MAKE) -C $(KDIR) M=$(CURDIR) modules

install: all
	install -D -m 0644 virtiofs.ko /lib/modules/$(shell uname -r)/updates/virtiofs.ko
	depmod -a

clean:
	$(MAKE) -C $(KDIR) M=$(CURDIR) clean
	[ ! -d krunfs ] || $(MAKE) -C $(KDIR) M=$(CURDIR)/krunfs clean
