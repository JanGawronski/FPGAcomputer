# Create Clock
create_clock -period "50MHz" [get_ports CLOCK0_50]
#create_clock -period "50MHz" [get_ports CLOCK1_50]
#create_clock -period "50MHz" [get_ports CLOCK2_50]
#create_clock -period "50MHz" [get_ports CLOCK3_50]

# Set Clock Uncertainty
derive_clock_uncertainty

# This is the first stage of a two-flop synchronizer. Its input crosses from
# the 50 MHz domain, so only the source-to-first-stage path is exempt.
# The first-to-second-stage path remains timed by the pixel clock.
set_false_path -from [get_clocks {CLOCK0_50}] -to [get_registers {*|clear_meta}]

# UART RX is asynchronous to CLOCK0_50. Only the paths into the first
# synchronizer stages are exempt; rx_meta to rx_sync remains timed.
set_false_path -from [get_ports {FPGA_UART_RX}] -to [get_registers {keyboard|rx_meta}]

# KEY[0] is used only as an asynchronous reset request.
set_false_path -from [get_ports {KEY[0]}]

# The HDMI transmitter (TFP410) reads a pixel on the rising edge of its clock,
# which is the inverted pixel clock. The pixel has to be stable for 1.2 ns
# before this edge and for 1.3 ns after it. Both limits are 0.2 ns longer, because
# the lengths of the traces on the board are not known.
create_generated_clock -name hdmi_tx_clk -invert \
  -source [get_pins {u_pll|iopll_0|tennm_ph2_iopll|out_clk[0]}] [get_ports {HDMI_TX_CLK_p}]
set hdmi_tx_pixel [get_ports {HDMI_TX_D[*] HDMI_TX_DE HDMI_TX_HS HDMI_TX_VS}]
set_output_delay -clock hdmi_tx_clk -max 1.4 $hdmi_tx_pixel
set_output_delay -clock hdmi_tx_clk -min -1.5 $hdmi_tx_pixel

# The selection of the terminal or the test picture comes from the 50 MHz domain.
# It changes only when the picture is switched.
set_false_path -from [get_clocks {CLOCK0_50}] -to [get_registers {hdmi_out_*}]

# SD card, default speed: at most 25 MHz, which is half of the system clock.
# The clock comes from a register and goes from there to the pin.
create_generated_clock -name sd_clk_register -divide_by 2 -source [get_ports {CLOCK0_50}] [get_registers {sdcard|SD_CLK}]
create_generated_clock -name sd_clk -source [get_registers -no_duplicates {sdcard|SD_CLK}] [get_ports {SD_CLK}]

# The card reads its inputs on the rising edge of SD_CLK. They have to be stable
# for 5 ns before and after it. The controller changes them only on the falling edge,
# so they are held for one more system clock cycle.
set sd_outputs [get_ports {SD_CMD SD_DATA[3]}]
set_output_delay -clock sd_clk -max 5 $sd_outputs
set_output_delay -clock sd_clk -min -5 $sd_outputs
set_multicycle_path -hold -start -from [get_clocks {CLOCK0_50}] -to $sd_outputs 1

# The card changes its output 0 to 14 ns after the falling edge of SD_CLK. The
# controller reads it at the next falling edge, two system clock cycles later.
set_input_delay -clock sd_clk -clock_fall -max 14 [get_ports {SD_DATA[0]}]
set_input_delay -clock sd_clk -clock_fall -min 0 [get_ports {SD_DATA[0]}]
set_multicycle_path -setup -end -from [get_ports {SD_DATA[0]}] 2
set_multicycle_path -hold -end -from [get_ports {SD_DATA[0]}] 1

# Slow or static signals that no other chip reads with a clock from the FPGA.
set_false_path -to [get_ports {FPGA_UART_TX LED[*] HDMI_ISEL}]

# Negative half of the differential HDMI clock, added by Quartus.
set_false_path -to [get_ports {HDMI_TX_CLK_p(n)}]

# I2C lines change at 400 kHz and are read only after they have been stable
# for half of an I2C clock period.
set_false_path -to [get_ports {HDMI_I2C_SCL HDMI_I2C_SDA}]
set_false_path -from [get_ports {HDMI_I2C_SCL HDMI_I2C_SDA}]

# Reset synchronizers assert asynchronously but release through clocked stages.
# Exempt only their asynchronous control pins; stage-to-stage paths stay timed.
foreach reset_sync_instance {u_reset_50 u_reset_pixel} {
  set reset_sync_aclr_pins [get_pins -compatibility_mode -nocase -nowarn "*${reset_sync_instance}|*|aclr"]
  set reset_sync_clrn_pins [get_pins -compatibility_mode -nocase -nowarn "*${reset_sync_instance}|*|clrn"]

  if {[get_collection_size $reset_sync_aclr_pins] > 0} {
    set_false_path -to $reset_sync_aclr_pins
  }

  if {[get_collection_size $reset_sync_clrn_pins] > 0} {
    set_false_path -to $reset_sync_clrn_pins
  }

  if {[get_collection_size $reset_sync_aclr_pins] == 0 &&
      [get_collection_size $reset_sync_clrn_pins] == 0} {
    post_message -type critical_warning "No asynchronous-control pins matched for $reset_sync_instance"
  }
}
