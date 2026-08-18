set_global_assignment -entity "my_altpll_2" -library "lib_my_altpll_2" -name IP_TOOL_NAME "altera_pll"
set_global_assignment -entity "my_altpll_2" -library "lib_my_altpll_2" -name IP_TOOL_VERSION "25.1"
set_global_assignment -entity "my_altpll_2" -library "lib_my_altpll_2" -name IP_TOOL_ENV "mwpim"
set_global_assignment -library "lib_my_altpll_2" -name SPD_FILE [file join $::quartus(sip_path) "my_altpll_2.spd"]

set_global_assignment -library "lib_my_altpll_2" -name MISC_FILE [file join $::quartus(sip_path) "my_altpll_2_sim/my_altpll_2.vho"]
