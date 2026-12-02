# The PowerShell entry point creates a temporary directory and supplies the
# two local Gowin support files as environment variables.
proc read_source {path} {
    set file [open $path r]
    fconfigure $file -encoding utf-8
    set source [read $file]
    close $file
    return $source
}

proc write_source {path source} {
    set file [open $path w]
    fconfigure $file -encoding utf-8
    puts -nonewline $file $source
    close $file
}

if {[catch {
    set repo [file dirname [file normalize [info script]]]
    set enable_ddr3 [expr {[info exists ::env(ACG525_DDR3_ADAPTER)] && $::env(ACG525_DDR3_ADAPTER) ne ""}]
    create_project -name acg525 -dir [pwd] -pn GW5A-LV25UG324C2/I1 -device_version A

    set top_source [file join $repo top.v]
    set pins [file join $repo acg525_v2.cst]
    set timing [file join $repo acg525_v2.sdc]
    if {$enable_ddr3} {
        # Generate the 1:4 native interface locally. One x16 BL8 burst is one
        # 128-bit user beat, with a 50 MHz user clock at 200 MHz memory clock.
        create_ipc -name ddr3 -module_name DDR3_Memory_Interface_Top \
            -language Verilog -file_name ddr3_memory_interface
        set_property -dict {
            CONFIG.User_Interface Controller CONFIG.AXI4_Interface false
            CONFIG.Memory_Type Components CONFIG.Memory_Clock 200 CONFIG.CLK_Ratio 1:4
            CONFIG.Dq_Width 16 CONFIG.Dram_Width 16 CONFIG.Rank_Address 1
            CONFIG.Bank_Address 3 CONFIG.Row_Address 14 CONFIG.Column_Address 10
            CONFIG.Burst_Mode 8 CONFIG.CAS_Latency 5 CONFIG.CW_Latency 5
            CONFIG.User_Refresh false CONFIG.tRP_Period 15000 CONFIG.tRCD_Period 15000
            CONFIG.tRFC_Period 160000 CONFIG.tREFI_Period 7800000
        } [get_ips DDR3_Memory_Interface_Top]
        generate_target [get_ips DDR3_Memory_Interface_Top]

        # Gowin uses one active constraint file of each type. Merge the board
        # and memory constraints in the temporary project.
        write_source acg525.cst "[read_source $pins]\n[read_source [file join $repo acg525_ddr3.cst]]"
        write_source acg525.sdc "[read_source $timing]\n[read_source [file join $repo acg525_ddr3.sdc]]"
        set pins [file normalize acg525.cst]
        set timing [file normalize acg525.sdc]
        write_source top_ddr3.v "`define ACG525_DDR3\n[read_source $top_source]"
        set top_source [file normalize top_ddr3.v]
        add_file $::env(ACG525_DDR3_ADAPTER)
        add_file [file join $repo ddr3_demo.v]
        add_file [file join $repo ddr3_self_test.v]
    }

    add_file $top_source
    foreach source {
        seven_segment.v led_sweep.v buttons.v oled_display.v rtc_clock.v
        rtc_pcf8563.v rtc_uart.v hdmi_pattern.v hdmi_demo.sv
        ethernet_demo.v ethernet_phy.v ethernet_echo.v
    } {
        add_file [file join $repo $source]
    }
    foreach source [glob -directory [file join $repo third_party hdmi] *.sv] {
        add_file $source
    }
    add_file $::env(ACG525_PLL_INIT_SOURCE)
    add_file $pins
    add_file $timing
    set_option -top_module top -output_base_name acg525_clock -verilog_std sysv2017
    set_option -use_cpu_as_gpio 1 -use_sspi_as_gpio 1
    run all
} err]} {
    puts stderr $err
    exit 1
}
exit
