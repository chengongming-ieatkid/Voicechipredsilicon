# ============================================================================
# File    : scripts/build_test_v3.tcl
# Chuc nang: Build ban TEST V3 (VAD_V2=1: loc on, VAD tu bam nen, cho im 800 ms).
#            Khong ghi de voicebridge_full.bit; bao cao nam trong build/test_v3.
# Chay    : source scripts/build_test_v3.tcl  (trong Vivado Tcl Shell)
# ============================================================================

set script_dir [file dirname [file normalize [info script]]]
set root_dir   [file normalize [file join $script_dir ..]]
set build_dir  [file join $root_dir build test_v3]
file mkdir $build_dir

set part_name "xc7a35tcpg236-1"
set top_name  "top"

# Doc toan bo 26 file RTL Verilog-2001 (khong dung IP)
set rtl_files [list \
    [file join $root_dir rtl sync_2ff.v] \
    [file join $root_dir rtl debounce.v] \
    [file join $root_dir rtl uart_rx.v] \
    [file join $root_dir rtl uart_tx.v] \
    [file join $root_dir rtl crc8.v] \
    [file join $root_dir rtl frame_rx.v] \
    [file join $root_dir rtl frame_tx.v] \
    [file join $root_dir rtl i2c_master.v] \
    [file join $root_dir rtl lcd1602.v] \
    [file join $root_dir rtl seg7.v] \
    [file join $root_dir rtl i2s_clkgen.v] \
    [file join $root_dir rtl i2s_rx.v] \
    [file join $root_dir rtl i2s_tx.v] \
    [file join $root_dir rtl dc_blocker.v] \
    [file join $root_dir rtl gain_sat.v] \
    [file join $root_dir rtl sine_gen.v] \
    [file join $root_dir rtl pcm_fifo.v] \
    [file join $root_dir rtl spk_player.v] \
    [file join $root_dir rtl vu_meter.v] \
    [file join $root_dir rtl energy_vad.v] \
    [file join $root_dir rtl hp_filter.v] \
    [file join $root_dir rtl adaptive_vad.v] \
    [file join $root_dir rtl mic_ring_uplink.v] \
    [file join $root_dir rtl audio_subsystem.v] \
    [file join $root_dir rtl proto_handler.v] \
    [file join $root_dir rtl top.v] \
]

read_verilog $rtl_files
read_xdc [file join $root_dir constr basys3.xdc]

# Tong hop
synth_design -top $top_name -part $part_name -generic VAD_V2=1
write_checkpoint -force [file join $build_dir post_synth.dcp]
report_utilization -file [file join $build_dir util_synth.rpt]

# Toi uu, dat linh kien va di day
opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force [file join $build_dir post_route.dcp]

# Xuat bao cao timing, utilization va DRC
report_timing_summary -delay_type max -report_unconstrained -check_timing_verbose \
    -max_paths 10 -file [file join $build_dir timing_summary.rpt]
report_utilization -file [file join $build_dir util_route.rpt]
report_drc -file [file join $build_dir drc.rpt]

# Kiem tra bat buoc WNS >= 0 o 100 MHz
set worst_path [get_timing_paths -max_paths 1 -setup]
if {[llength $worst_path] > 0} {
    set wns [get_property SLACK $worst_path]
    puts "INFO: WNS = $wns ns"
    if {$wns < 0.0} {
        puts "ERROR: Timing khong dat (WNS < 0). Xem $build_dir/timing_summary.rpt"
        exit 1
    }
} else {
    puts "WARNING: Khong tim thay duong setup timing nao."
}

# Tao bitstream hoan chinh toan du an
write_bitstream -force [file join $root_dir build voicebridge_test_v3.bit]
puts "INFO: Hoan tat bitstream: $root_dir/build/voicebridge_test_v3.bit"
