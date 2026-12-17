# SPDX-License-Identifier: GPL-2.0-only
# Load before other.mk and usb.mk expand their KernelPackage definitions.
# The board/subtarget hooks are provided by include/kernel.mk.
ifeq ($(KERNEL_PATCHVER),7.3)

# Without the older OpenWrt modularization patch, DMA_SHARED_BUFFER is
# boolean. Keep the dependency package, but only omit the module when the
# effective kernel config confirms that DMA-BUF is built in.
ifeq ($(CONFIG_DMA_SHARED_BUFFER),y)
define KernelPackage/dma-buf/zte/zx279133
  FILES:=
  AUTOLOAD:=
endef
endif

define KernelPackage/eeprom-at24/zte/zx279133
  FILES:=$(LINUX_DIR)/drivers/nvmem/at24.ko
endef

define KernelPackage/eeprom-at25/zte/zx279133
  FILES:=$(LINUX_DIR)/drivers/nvmem/at25.ko
endef

# USB_CDNS_SUPPORT gates the controller family. Linux 7.3 combines the
# old common and USB3 objects in cdns.ko under CONFIG_USB_CDNS3.
define KernelPackage/usb-cdns/zte/zx279133
  FILES:=
  AUTOLOAD:=
endef

define KernelPackage/usb-cdns3/zte/zx279133
  FILES:=$(LINUX_DIR)/drivers/usb/cdns3/cdns.ko
  AUTOLOAD:=$(call AutoLoad,54,cdns,1)
endef

endif
