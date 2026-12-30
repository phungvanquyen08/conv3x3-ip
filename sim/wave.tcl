# Source in the simulator Tcl Console while simulation is open.
# Missing optimized-out internal nets are reported and skipped.
if {[llength [get_objects -quiet /tb_core/clk]]} {
    set core /tb_core/dut
    set top /tb_core
    set ports {clk resetn start pixel_ready pixel_valid pixel_addr pixel wr_valid wr_ready wr_addr wr_data busy done cycles}
} else {
    set core /tb_ip/dut/core_i
    set top /tb_ip
    set ports {clk rst aw av ay wd ws wv wy bv br bp ar rv ry rd rvalid rr rp}
}
foreach p $ports {
    set obj [get_objects -quiet $top/$p]
    if {[llength $obj]} {add_wave $obj}
}
foreach p {feeding advance pixel_fire pixel_addr taps window_valid window_pos
           channels[0].lane_i/mac_valid channels[0].lane_i/acc
           channels[0].lane_i/quant_valid channels[0].lane_i/quant_value
           wr_valid wr_addr wr_data cycles busy done} {
    set obj [get_objects -quiet $core/$p]
    if {[llength $obj]} {add_wave $obj} else {puts "Not visible: $core/$p"}
}
