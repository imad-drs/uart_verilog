# build_hw.tcl : builds the Zynq hardware of the gesture project, start to finish, in batch mode.
#   vivado -mode batch -notrace -source build_hw.tcl
# or, in the Vivado Tcl console:  source {<repo>/shapes/scripts/build_hw.tcl}
# Creates vivado\p5_gesture (next to gesture_zybo), runs the testbench, builds the block design
# (Zynq PS + mlp_accel), the bitstream, and exports vivado\p5_gesture\system_wrapper.xsa.
set here     [file dirname [file normalize [info script]]]
set root     [file dirname $here]                                   ;# ...\gesture_zybo
set name     p5_gesture
set proj_dir [file normalize [file join $root .. vivado $name]]

# Digilent board files are in the user's XHub board store
if {[info exists ::env(APPDATA)]} {
    set store [file join $::env(APPDATA) Xilinx Vivado [version -short] xhub board_store xilinx_board_store]
    if {[file exists $store]} { set_param board.repoPaths [list $store] }
}

# works from the Vivado Tcl console too (source build_hw.tcl): the open project is closed first, not changed
if {[llength [get_projects -quiet]]} { close_project }
create_project $name $proj_dir -part xc7z010clg400-1 -force
set bp [lindex [lsort [get_board_parts -quiet digilentinc.com:zybo:part0:*]] end]
if {$bp eq ""} { error "Zybo board files not found (UART project step I0). Install them and run again." }
set_property board_part $bp [current_project]
puts "Board part: $bp"

add_files -norecurse [list [file join $root rtl mlp_accel.v]]
add_files -fileset constrs_1 -norecurse [list [file join $root constraints gesture.xdc]]
add_files -fileset sim_1 -norecurse [list [file join $root sim tb_mlp_accel.v]]
set_property top tb_mlp_accel [get_filesets sim_1]
set_property top_lib xil_defaultlib [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

# ---------------- 1. testbench ----------------
puts "\n=== STEP 1/4: testbench"
set_property -name {xsim.simulate.runtime} -value {all} -objects [get_filesets sim_1]
launch_simulation -simset sim_1 -mode behavioral
close_sim -quiet
set log [file join $proj_dir $name.sim sim_1 behav xsim simulate.log]
set f [open $log]; set txt [read $f]; close $f
puts $txt
if {![string match "*PASS*" $txt]} { error "Testbench did not print PASS, see $log" }

# ---------------- 2. block design ----------------
puts "\n=== STEP 2/4: block design"
create_bd_design system
set ps_vlnv [lindex [lsort [get_ipdefs -all xilinx.com:ip:processing_system7:*]] end]
set ps [create_bd_cell -type ip -vlnv $ps_vlnv processing_system7_0]
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
    -config {make_external "FIXED_IO, DDR" apply_board_preset "1" Master "Disable" Slave "Disable"} $ps
set_property -dict [list \
    CONFIG.PCW_UART0_PERIPHERAL_ENABLE {1} \
    CONFIG.PCW_UART0_UART0_IO {EMIO} \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {100} \
    CONFIG.PCW_USE_M_AXI_GP0 {1}] $ps

create_bd_cell -type module -reference mlp_accel mlp_accel_0
apply_bd_automation -rule xilinx.com:bd_rule:axi4 \
    -config {Clk_master {Auto} Clk_slave {Auto} Clk_xbar {Auto} Master {/processing_system7_0/M_AXI_GP0} Slave {/mlp_accel_0/s_axi} ddr_seg {Auto} intc_ip {New AXI Interconnect} master_apm {0}} \
    [get_bd_intf_pins mlp_accel_0/s_axi]

# external ports with fixed names (they must match gesture.xdc: UART_0_txd, UART_0_rxd, led[3:0])
create_bd_intf_port -mode Master -vlnv xilinx.com:interface:uart_rtl:1.0 UART_0
connect_bd_intf_net [get_bd_intf_pins processing_system7_0/UART_0] [get_bd_intf_ports UART_0]
create_bd_port -dir O -from 3 -to 0 led
connect_bd_net [get_bd_pins mlp_accel_0/led] [get_bd_ports led]

assign_bd_address
foreach seg [get_bd_addr_segs -of_objects [get_bd_addr_spaces processing_system7_0/Data]] {
    if {[string match "*mlp_accel*" $seg]} {
        set_property range 64K $seg
        set_property offset 0x43C00000 $seg
    }
    puts "Address: $seg  offset [get_property OFFSET $seg]  range [get_property RANGE $seg]"
}
validate_bd_design
save_bd_design
add_files -norecurse [list [make_wrapper -files [get_files system.bd] -top]]
set_property top system_wrapper [get_filesets sources_1]
update_compile_order -fileset sources_1

# ---------------- 3. bitstream ----------------
puts "\n=== STEP 3/4: synthesis, implementation, bitstream (about 15 to 30 min)"
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {
    error "Implementation failed: see [file join $proj_dir $name.runs impl_1 runme.log]"
}
open_run impl_1
report_timing_summary -file [file join $proj_dir timing_summary.rpt]
report_utilization    -file [file join $proj_dir utilization.rpt]
set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
puts "WNS (setup slack) = $wns ns  (must be positive)"
puts [report_utilization -return_string]

# ---------------- 4. export for Vitis ----------------
puts "\n=== STEP 4/4: export hardware"
set xsa [file join $proj_dir system_wrapper.xsa]
write_hw_platform -fixed -include_bit -force -file $xsa
puts "\nDONE. XSA: $xsa"
puts "Bitstream: [file join $proj_dir $name.runs impl_1 system_wrapper.bit]"
