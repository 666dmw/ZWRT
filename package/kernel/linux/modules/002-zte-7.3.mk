# SPDX-License-Identifier: GPL-2.0-only
# Loaded before sound.mk expands the KernelPackage board/subtarget hooks.
# SND_COMPRESS_OFFLOAD is a hidden tristate selected by capable audio
# drivers. The base sound package should only ship a loadable snd-compress
# when the resolved kernel configuration actually requests a module.
ifeq ($(KERNEL_PATCHVER),7.3)
ifneq ($(CONFIG_SND_COMPRESS_OFFLOAD),m)
define KernelPackage/sound-core/zte/zx279133
  FILES:=$(filter-out %/snd-compress.ko,$(SOUNDCORE_FILES))
  AUTOLOAD:=$(call AutoLoad,30,$(filter-out snd-compress,$(SOUNDCORE_LOAD)))
endef
endif
endif
