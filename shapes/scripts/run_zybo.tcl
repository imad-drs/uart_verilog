# run_zybo.tcl : programs the Zybo (bitstream + ARM program) over JTAG and starts it.
#   xsdb run_zybo.tcl <bitstream.bit> <ps7_init.tcl> <gesture_app.elf>
# Zybo: JP5 on JTAG, USB in PROG/UART, power on. Open the serial port (115200) before running to see the output.
lassign $argv bit init elf
foreach f [list $bit $init $elf] { if {![file exists $f]} { error "file not found: $f" } }
connect
puts [targets]
targets -set -nocase -filter {name =~ "APU*"}
rst -system
after 2000
targets -set -nocase -filter {name =~ "xc7z0*"}
fpga -file $bit
targets -set -nocase -filter {name =~ "APU*"}
configparams force-mem-access 1
source $init
ps7_init
ps7_post_config
targets -set -nocase -filter {name =~ "*A9*#0"}
dow $elf
configparams force-mem-access 0
con
puts "Running. Output is on the Zybo serial port at 115200."
after 500
disconnect
