# The DDR wrapper holds the address and data stable across its handshake.
set_false_path -to [get_cells -hier -regexp {^u_ram/in_s1_reg\[[0-9]+\]$}]
set_false_path -to [get_cells -hier -regexp {^u_ram/rst_s1_reg$}]
set_false_path -from [get_cells -hier -regexp {^u_ram/ram_dq_o_reg\[[0-9]+\]$}]
set_false_path -to [get_cells -hier -filter {NAME =~ */ack_1_reg}]
set_false_path -to [get_cells -hier -regexp {^ready_reg\[0\]$}]
set_false_path -from [get_ports uart_rx] -to [get_cells -hier -filter {NAME =~ */rx_1_reg}]
