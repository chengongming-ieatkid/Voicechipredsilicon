# ============================================================================
# File    : scripts/create_project.tcl
# Chuc nang: Tao project Vivado (GUI) cho Basys 3, tro thang vao file trong repo.
# Chay    : vivado -mode batch -source scripts/create_project.tcl
#           (tuy chon: -tclargs <thu_muc_project>)
# Ghi chu : Khong ghi de; neu project da ton tai thi bao loi va dung.
# ============================================================================

set script_dir [file dirname [file normalize [info script]]]
set root_dir   [file normalize [file join $script_dir ..]]
set proj_name  "VoiceBridge"
set proj_dir   [file normalize [file join $root_dir .. VoiceBridge_vivado]]
if {[llength $argv] > 0} { set proj_dir [file normalize [lindex $argv 0]] }

create_project $proj_name $proj_dir -part xc7a35tcpg236-1
set_property target_language Verilog [current_project]

add_files -norecurse [lsort [glob [file join $root_dir rtl *.v]]]
add_files -fileset constrs_1 -norecurse [file join $root_dir constr basys3.xdc]
set_property top top [current_fileset]

# 5 testbench: doi top cua sim_1 de chay testbench khac
add_files -fileset sim_1 -norecurse [lsort [glob [file join $root_dir tb *.v]]]
set_property top tb_uart [get_filesets sim_1]
set_property -name {xsim.simulate.runtime} -value {all} -objects [get_filesets sim_1]

update_compile_order -fileset sources_1
update_compile_order -fileset sim_1
puts "INFO: Da tao project: $proj_dir/$proj_name.xpr"
