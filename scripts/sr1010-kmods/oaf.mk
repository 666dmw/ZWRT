# The archive mixes LF, CRLF and legacy encodings. Only rewrite the module's
# ASCII API names after extraction. Do not edit the userspace filter.
define SR1010/PrepareOAF
	sed -i -E 's/^(cJSON \*cJSON_Create(Null|True|False|Array|Object))\(\)/\1(void)/' $(PKG_BUILD_DIR)/oaf/src/cJSON.c
	grep -q '^#include <linux/netfilter.h>' $(PKG_BUILD_DIR)/oaf/src/af_client.c
	sed -i '/^#include <linux\/netfilter.h>/a#include <linux/netfilter_ipv4.h>' $(PKG_BUILD_DIR)/oaf/src/af_client.c
	grep -q '^#define AF_UTILS_H' $(PKG_BUILD_DIR)/oaf/src/af_utils.h
	sed -i '/^#define AF_UTILS_H/r $(TOPDIR)/scripts/sr1010-kmods/oaf-copy.h' $(PKG_BUILD_DIR)/oaf/src/af_utils.h
	sed -i -e 's/\bstrncpy(/oaf_copy_field(/g' \
		-e 's/\bfrom_timer(/timer_container_of(/g' \
		-e 's/\bdel_timer_sync(/timer_delete_sync(/g' \
		$(PKG_BUILD_DIR)/oaf/src/*.c
endef
Hooks/Prepare/Post += SR1010/PrepareOAF
