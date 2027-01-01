library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use std.textio.all;

-- Runs the whole computer: types shell commands over UART, records everything
-- sent back and saves the final SD card image. sim/test_system.py builds the
-- card images, starts this testbench and checks the results.
entity system_tb is
  generic (
    G_COMMANDS   : string; -- separated by ';'
    G_IMAGE_IN   : string;
    G_IMAGE_OUT  : string;
    G_UART_OUT   : string;
    G_REPORT_OUT : string;
    G_TIMEOUT_MS : positive := 40; -- for one command
    G_FAULTY_CARD : boolean := false -- wrong and missing answers during the start of the card
    );
end entity system_tb;

architecture sim of system_tb is
  constant C_CLOCK_PERIOD : time := 20 ns;
  constant C_BIT_PERIOD   : time := 434 * C_CLOCK_PERIOD;
  constant C_QUIET_CYCLES : positive := 6000;
  constant C_TIMEOUT      : positive := G_TIMEOUT_MS * 50_000;

  signal clock   : std_logic := '0';
  signal key     : std_logic_vector(1 downto 0) := "11";
  signal uart_rx : std_logic := '1';
  signal uart_tx : std_logic;
  signal led     : std_logic_vector(3 downto 0);
  signal sd_clk  : std_logic;
  signal sd_cmd  : std_logic;
  signal sd_data : std_logic_vector(3 downto 0);
  signal dump    : std_logic := '0';

  signal hdmi_i2c_scl, hdmi_i2c_sda, ddc_i2c_scl, ddc_i2c_sda : std_logic := 'H';

  signal quiet_counter  : natural := 0;
  signal cycle_counter  : natural := 0;
  signal start_cycle    : natural := 0;
  signal program_cycles : natural := 0;
  signal program_count  : natural := 0;
  signal cpu_result     : std_logic_vector(31 downto 0) := (others => '0');

  -- system_top only reads SD_DATA(0). In simulation an undriven inout port
  -- contributes 'U', which would hide the value sent by the card.
  function undriven_to_z(value : std_logic) return std_logic is
  begin
    if value = 'U' then
      return 'Z';
    end if;
    return value;
  end function;
begin

  clock <= not clock after C_CLOCK_PERIOD / 2;

  dut : entity work.system_top
    port map (
      CLOCK0_50     => clock,
      CLOCK1_50     => clock,
      CLOCK2_50     => clock,
      CLOCK3_50     => clock,
      KEY           => key,
      FPGA_UART_TX  => uart_tx,
      FPGA_UART_RX  => uart_rx,
      SW            => "00",
      LED           => led,
      DRAM_DQ       => open,
      SD_CLK        => sd_clk,
      undriven_to_z(SD_DATA(0)) => undriven_to_z(sd_data(0)),
      SD_DATA(1)    => sd_data(1),
      SD_DATA(2)    => sd_data(2),
      SD_DATA(3)    => sd_data(3),
      SD_CMD        => sd_cmd,
      HDMI_I2C_SCL  => hdmi_i2c_scl,
      HDMI_I2C_SDA  => hdmi_i2c_sda,
      DDC_I2C_SCL   => ddc_i2c_scl,
      DDC_I2C_SDA   => ddc_i2c_sda,
      NET_RX_CLK    => '0',
      NET_RX_DATA   => "0000",
      NET_RX_CTRL   => '0',
      NET_MDIO      => open,
      GPIO_D        => open,
      TMD0_D        => open,
      TMD1_D        => open
      );

  card : entity work.sd_card_model
    generic map (
      G_FAULTY_START => G_FAULTY_CARD,
      G_IMAGE_IN     => G_IMAGE_IN,
      G_IMAGE_OUT    => G_IMAGE_OUT
      )
    port map (
      SCLK => sd_clk,
      CS   => sd_data(3),
      MOSI => sd_cmd,
      MISO => sd_data(0),
      DUMP => dump
      );

  process
    type t_character_file is file of character;
    file output   : t_character_file;
    variable data : std_logic_vector(7 downto 0);
  begin
    file_open(output, G_UART_OUT, write_mode);
    loop
      wait until falling_edge(uart_tx);
      wait for C_BIT_PERIOD / 2;
      for i in 0 to 7 loop
        wait for C_BIT_PERIOD;
        data(i) := uart_tx;
      end loop;
      wait for C_BIT_PERIOD;
      assert uart_tx = '1' report "missing UART stop bit" severity failure;
      write(output, character'val(to_integer(unsigned(data))));
      flush(output);
    end loop;
  end process;

  -- Open-drain lines with pull-up resistors. The HDMI transmitter acknowledges every byte.
  hdmi_i2c_scl <= 'H';
  hdmi_i2c_sda <= 'H';

  process (hdmi_i2c_scl, hdmi_i2c_sda)
    variable bits : natural range 0 to 9 := 0;
  begin
    if falling_edge(hdmi_i2c_sda) and to_x01(hdmi_i2c_scl) = '1' then -- start condition
      bits := 0;
    elsif rising_edge(hdmi_i2c_scl) then
      bits := bits + 1;
    elsif falling_edge(hdmi_i2c_scl) then
      hdmi_i2c_sda <= '0' when bits = 8 else 'Z';
      bits := 0 when bits = 9;
    end if;
  end process;

  -- The computer is ready for the next command when the CPU, the file system,
  -- the SD card and the UART have all been idle for a while.
  process (clock)
    alias cpu_valid is <<signal .system_tb.dut.cpu_rsp_valid : std_logic>>;
    alias cpu_data is <<signal .system_tb.dut.cpu_rsp_data : std_logic_vector(31 downto 0)>>;
    alias filesystem_valid is <<signal .system_tb.dut.filesystem_rsp_valid : std_logic>>;
    variable v_cpu_was_valid : std_logic := '0';
  begin
    if rising_edge(clock) then
      cycle_counter <= cycle_counter + 1;

      if cpu_valid = '1' and filesystem_valid = '1' and sd_data(3) = '1' and uart_tx = '1' and uart_rx = '1' then
        quiet_counter <= quiet_counter + 1;
      else
        quiet_counter <= 0;
      end if;

      if v_cpu_was_valid = '1' and cpu_valid = '0' then
        start_cycle <= cycle_counter;
      elsif v_cpu_was_valid = '0' and cpu_valid = '1' then
        program_cycles <= cycle_counter - start_cycle;
        program_count  <= program_count + 1;
        cpu_result     <= cpu_data;
      end if;
      v_cpu_was_valid := cpu_valid;
    end if;
  end process;

  process
    file report_file     : text;
    variable report_line : line;
    variable timed_out   : boolean := false;

    procedure send(value : character) is
      variable data : std_logic_vector(7 downto 0);
    begin
      data := std_logic_vector(to_unsigned(character'pos(value), 8));
      uart_rx <= '0';
      wait for C_BIT_PERIOD;
      for i in 0 to 7 loop
        uart_rx <= data(i);
        wait for C_BIT_PERIOD;
      end loop;
      uart_rx <= '1';
      wait for C_BIT_PERIOD;
    end procedure;

    procedure wait_until_ready is
    begin
      for i in 1 to C_TIMEOUT loop
        wait until rising_edge(clock);
        if quiet_counter >= C_QUIET_CYCLES then
          return;
        end if;
      end loop;
      timed_out := true;
    end procedure;

    -- Reports the HALT result and the number of clock cycles of the program.
    procedure finish_command is
      variable old_count : natural;
    begin
      old_count := program_count;
      send(CR);
      wait_until_ready;
      if timed_out then
        write(report_line, string'("timeout"));
      elsif program_count = old_count then
        write(report_line, string'("none"));
      else
        hwrite(report_line, cpu_result);
        write(report_line, ' ');
        write(report_line, program_cycles);
      end if;
      writeline(report_file, report_line);
    end procedure;
  begin
    file_open(report_file, G_REPORT_OUT, write_mode);
    wait_until_ready;
    if timed_out then
      write(report_line, string'("start timeout"));
      writeline(report_file, report_line);
    end if;

    for i in G_COMMANDS'range loop
      exit when timed_out;
      if G_COMMANDS(i) = ';' then
        finish_command;
      else
        send(G_COMMANDS(i));
      end if;
    end loop;
    if not timed_out then
      finish_command;
    end if;

    -- The transmitter is configured, and the monitor shows the terminal or the test picture.
    assert led = "1001" or led = "0101" report "Wrong state of the LEDs: " & to_string(led) severity failure;

    -- The report ends with the state of the LEDs.
    write(report_line, to_string(led));
    writeline(report_file, report_line);
    file_close(report_file);
    dump <= '1';
    wait for C_CLOCK_PERIOD;
    finish;
  end process;
end architecture sim;
