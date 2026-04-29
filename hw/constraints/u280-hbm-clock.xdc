# Local top-level constraints for U280 HBM reference clock ports.
set_property PACKAGE_PIN BJ44 [get_ports {hbm_clk_clk_n[0]}]
set_property PACKAGE_PIN BJ43 [get_ports {hbm_clk_clk_p[0]}]
set_property IOSTANDARD LVDS [get_ports {hbm_clk_clk_n[0]}]
set_property IOSTANDARD LVDS [get_ports {hbm_clk_clk_p[0]}]
create_clock -period 10.000 -name hbm_clk_clk_p [get_ports {hbm_clk_clk_p[0]}]
