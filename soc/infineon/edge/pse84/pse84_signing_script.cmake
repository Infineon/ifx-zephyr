# SPDX-FileCopyrightText: <text>Copyright (c) 2026 Infineon Technologies AG,
# or an affiliate of Infineon Technologies AG. All rights reserved.</text>
#
# SPDX-License-Identifier: Apache-2.0

# PSE84 TF-M + MCUboot deferred signing script, invoked via the SIGNING_SCRIPT
# property set in pse84_signing.cmake. Zephyr includes it after the main build
# and after the stock MCUboot signing flow, the only point at which the signed
# SPE (image 0, handed over via global properties) can be merged with the
# signed NSPE (image 1). In RAM-load mode the NSPE is first re-signed for its
# SRAM window.

# Stock MCUboot signing produces the signed NSPE at zephyr.signed.hex.
include(${ZEPHYR_BASE}/cmake/mcuboot.cmake)
include(${CMAKE_CURRENT_LIST_DIR}/pse84_metadata.cmake)

if(CONFIG_BUILD_WITH_TFM)
  # NSPE image to merge: re-signed into its SRAM window for RAM-load, otherwise
  # the stock signed hex as-is. The run window is the NS app's zephyr,sram node
  # (sram_ramload_ns, which replaces the deleted m33_code node in the overlay).
  if(CONFIG_MCUBOOT_BOOTLOADER_MODE_RAM_LOAD)
    set(pse84_nspe_hex ${CMAKE_BINARY_DIR}/zephyr/ramload_nspe.hex)
    pse84_sign_ramload(${CMAKE_BINARY_DIR}/zephyr/zephyr.hex
                       ${pse84_nspe_hex} m33_xip sram_ramload_ns)
  else()
    set(pse84_nspe_hex ${CMAKE_BINARY_DIR}/zephyr/zephyr.signed.hex)
  endif()

  # Merge the signed SPE (image 0) with the signed NSPE (image 1) and flash that
  # instead of the bare NSPE. The SPE hex and merged-output path are handed over
  # from the SoC CMakeLists via global properties.
  get_property(pse84_spe_hex GLOBAL PROPERTY pse84_tfm_s_merge_hex_file)
  get_property(pse84_merged_hex GLOBAL PROPERTY pse84_merged_hex_file)
  if(pse84_merged_hex)
    set_property(GLOBAL APPEND PROPERTY extra_post_build_commands
      COMMAND ${PYTHON_EXECUTABLE} ${ZEPHYR_BASE}/scripts/build/mergehex.py
        -o ${pse84_merged_hex} ${pse84_spe_hex} ${pse84_nspe_hex}
    )
    set_property(GLOBAL APPEND PROPERTY extra_post_build_byproducts ${pse84_merged_hex})
    set_target_properties(runners_yaml_props_target PROPERTIES hex_file ${pse84_merged_hex})
  endif()
endif()
