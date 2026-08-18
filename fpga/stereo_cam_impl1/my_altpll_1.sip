set_global_assignment -entity "my_altpll_1" -library "lib_my_altpll_1" -name IP_TOOL_NAME "altera_pll"
set_global_assignment -entity "my_altpll_1" -library "lib_my_altpll_1" -name IP_TOOL_VERSION "25.1"
set_global_assignment -entity "my_altpll_1" -library "lib_my_altpll_1" -name IP_TOOL_ENV "mwpim"
set_global_assignment -library "lib_my_altpll_1" -name SPD_FILE [file join $::quartus(sip_path) "my_altpll_1.spd"]

set_global_assignment -library "lib_my_altpll_1" -name MISC_FILE [file join $::quartus(sip_path) "my_altpll_1_sim/my_altpll_1.vho"]
