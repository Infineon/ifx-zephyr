/*
 * SPDX-FileCopyrightText: Copyright (c) 2026 Infineon Technologies AG,
 * SPDX-FileCopyrightText: or an affiliate of Infineon Technologies AG. All rights reserved.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

#include <stdint.h>
#include <zephyr/devicetree.h>

/*
 * MCUboot (bootutil/ramload.h) calls this per image when
 * CONFIG_MULTIPLE_EXECUTABLE_RAM_REGIONS is set, to bound each image's RAM
 * load address. The two RAM-loaded images land in different SRAM windows and
 * security domains: image 0 is the TF-M SPE in the secure CM33 code window
 * (m33s_code), image 1 is the Non-Secure application in the non-secure CM33
 * code window (m33_code). Addresses/sizes come from the board memory map.
 */
int boot_get_image_exec_ram_info(uint32_t image_id, uint32_t *exec_ram_start,
				 uint32_t *exec_ram_size)
{
	switch (image_id) {
	case 0:
		*exec_ram_start = DT_REG_ADDR(DT_NODELABEL(m33s_code));
		*exec_ram_size = DT_REG_SIZE(DT_NODELABEL(m33s_code));
		return 0;
	case 1:
		*exec_ram_start = DT_REG_ADDR(DT_NODELABEL(m33_code));
		*exec_ram_size = DT_REG_SIZE(DT_NODELABEL(m33_code));
		return 0;
	default:
		return -1;
	}
}
