# Dung project mo phong AXI VIP cho conv3x3_ip va chay testbench (Vivado 2022.2).
# Khong dung toi conv3x3_system, khong tong hop, khong can kit.
#
# Mo Vivado, roi go vao Tcl Console:
#     source {<thu muc repo>/sim/run_axi_vip.tcl}

set here [file dirname [file normalize [info script]]]
set repo [file normalize [file join $here .. ip_repo conv3x3_ip]]
if {![file exists [file join $repo component.xml]]} {
    error "Khong thay IP tai $repo. Hay giu nguyen cau truc thu muc cua repo."
}
# Chi tu dong lai project vip cua lan chay truoc, khong dong project khac cua ban
if {[llength [get_projects -quiet]] > 0} {
    if {[get_property NAME [current_project]] ne "vip"} {
        error "Dang mo project khac. Hay luu va dong no (File > Project > Close) roi chay lai."
    }
    catch {close_sim -force -quiet}
    close_project
}

# 1. Project va kho IP
create_project vip [file join $here build vip] -part xc7z010clg400-1 -force
set_property target_language Verilog [current_project]
set_property ip_repo_paths [list $repo] [current_project]
update_ip_catalog

# 2. Block design: AXI VIP (master) noi thang vao conv3x3_ip
create_bd_design design_1
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_vip:1.1 axi_vip_0
set_property -dict [list \
    CONFIG.INTERFACE_MODE {MASTER} \
    CONFIG.PROTOCOL {AXI4LITE} \
    CONFIG.ADDR_WIDTH {32} \
    CONFIG.DATA_WIDTH {32}] [get_bd_cells axi_vip_0]
create_bd_cell -type ip -vlnv xilinx.com:user:conv3x3_ip:1.0 conv3x3_ip_0
set_property CONFIG.LANES {4} [get_bd_cells conv3x3_ip_0]

create_bd_port -dir I -type clk -freq_hz 100000000 aclk_0
create_bd_port -dir I -type rst aresetn_0
set_property CONFIG.POLARITY ACTIVE_LOW [get_bd_ports aresetn_0]
connect_bd_net [get_bd_ports aclk_0] [get_bd_pins axi_vip_0/aclk] [get_bd_pins conv3x3_ip_0/s_axi_aclk]
connect_bd_net [get_bd_ports aresetn_0] [get_bd_pins axi_vip_0/aresetn] [get_bd_pins conv3x3_ip_0/s_axi_aresetn]
connect_bd_intf_net [get_bd_intf_pins axi_vip_0/M_AXI] [get_bd_intf_pins conv3x3_ip_0/S_AXI]

# 3. Dia chi giong tren kit
assign_bd_address -offset 0x40000000 -range 4K \
    -target_address_space [get_bd_addr_spaces axi_vip_0/Master_AXI] \
    [get_bd_addr_segs conv3x3_ip_0/S_AXI/reg0]
regenerate_bd_layout
validate_bd_design
save_bd_design

# 4. HDL wrapper
set bd [get_files design_1.bd]
generate_target all $bd
add_files -norecurse [make_wrapper -files $bd -top]
set_property top design_1_wrapper [current_fileset]

# 5. Testbench
add_files -fileset sim_1 -norecurse [list \
    [file join $here .. tb digit_vectors_pkg.sv] \
    [file join $here .. tb conv3x3_vip_tb.sv]]
set_property top conv3x3_vip_tb [get_filesets sim_1]
set_property top_lib xil_defaultlib [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

# 6. Mo phong, them cac tin hieu AXI va trang thai loi vao cua so song
set_property -name {xsim.simulate.runtime} -value {0ns} -objects [get_filesets sim_1]
launch_simulation
set ip /conv3x3_vip_tb/DUT/design_1_i/conv3x3_ip_0
foreach s {awaddr awvalid awready wdata wstrb wvalid wready bresp bvalid bready
           araddr arvalid arready rdata rresp rvalid rready} {
    catch {add_wave -radix hex $ip/s_axi_$s}
}
foreach s {start busy done cycles} { catch {add_wave $ip/inst/impl/$s} }
run all
puts "Xong. Xem dong PASS/FAIL o tren va cua so song."
