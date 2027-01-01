library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

-- A monitor connected to the terminal or to the test picture. It checks every
-- pixel clock cycle of one frame and saves the visible pixels.
entity video_tb is
  generic (
    G_TERMINAL : boolean;
    G_OUTPUT   : string
    );
end entity video_tb;

architecture sim of video_tb is
  -- 1920x1080 at 60 Hz from CTA-861, counted from the start of the sync pulses.
  constant C_COLUMNS     : positive := 2200;
  constant C_LINES       : positive := 1125;
  constant C_HSYNC       : positive := 44;
  constant C_VSYNC       : positive := 5;
  constant C_FIRST_X     : positive := 44 + 148;
  constant C_FIRST_Y     : positive := 5 + 36;

  signal clock       : std_logic := '0';
  signal pixel_clock : std_logic := '0';
  signal reset       : std_logic := '1';

  signal hs, vs, de, tx_clock : std_logic;
  signal data : std_logic_vector(23 downto 0);
begin
  clock       <= not clock after 10 ns;
  pixel_clock <= not pixel_clock after 3.367 ns;
  reset       <= '0' after 100 ns;
  tx_clock    <= not pixel_clock; -- the same as in system_top

  g_dut : if G_TERMINAL generate
    dut : entity work.terminal
      port map (
        CLOCK       => clock,
        PIXEL_CLK   => pixel_clock,
        RESET_50    => reset,
        RESET_PIXEL => reset,
        HDMI_TX_HS  => hs,
        HDMI_TX_VS  => vs,
        HDMI_TX_D   => data,
        HDMI_TX_DE  => de,
        INPUT_CHAR  => x"00",
        READY       => open
        );
  else generate
    dut : entity work.hdmi_test
      port map (
        PIXEL_CLK   => pixel_clock,
        RESET_PIXEL => reset,
        HDMI_TX_HS  => hs,
        HDMI_TX_VS  => vs,
        HDMI_TX_D   => data,
        HDMI_TX_DE  => de
        );
  end generate;

  monitor : process
    type t_file is file of character;
    file output : t_file;

    function to_std_logic(value : boolean) return std_logic is
    begin
      if value then
        return '1';
      end if;
      return '0';
    end function;

    procedure check(name : string; actual : std_logic; expected : boolean; x, y : natural) is
    begin
      assert actual = to_std_logic(expected)
        report name & " is " & std_logic'image(actual) & " in column " & integer'image(x) &
               " of line " & integer'image(y)
        severity failure;
    end procedure;
  begin
    file_open(output, G_OUTPUT, write_mode);
    wait until reset = '0';
    -- The transmitter reads the inputs on the rising edge of its clock.
    loop
      wait until rising_edge(tx_clock);
      exit when vs = '1';
    end loop;

    for y in 0 to C_LINES - 1 loop
      for x in 0 to C_COLUMNS - 1 loop
        check("HS", hs, x < C_HSYNC, x, y);
        check("VS", vs, y < C_VSYNC, x, y);
        check("DE", de, x >= C_FIRST_X and x < C_FIRST_X + 1920 and
                        y >= C_FIRST_Y and y < C_FIRST_Y + 1080, x, y);
        if de = '1' and not G_TERMINAL then
          for i in 2 downto 0 loop
            write(output, character'val(to_integer(unsigned(data(8 * i + 7 downto 8 * i)))));
          end loop;
        end if;
        wait until rising_edge(tx_clock);
      end loop;
    end loop;
    check("VS of the next frame", vs, true, 0, 0);

    file_close(output);
    report "frame finished";
    finish;
  end process;
end architecture sim;
