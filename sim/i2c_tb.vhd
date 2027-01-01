library ieee;
use ieee.std_logic_1164.all;
use std.env.all;

-- Checks the module that configures the HDMI transmitter. A model of the
-- transmitter receives the bytes, and in some scenarios it doesn't answer at
-- first or holds the bus. The transmitter has to be configured in all of them.
entity i2c_tb is
end entity i2c_tb;

architecture sim of i2c_tb is
  type t_bytes is array (natural range <>) of std_logic_vector(7 downto 0);
  constant C_EXPECTED : t_bytes(0 to 2) := (x"78", x"08", x"BF");

  type t_scenario is record
    failures    : natural; -- number of transfers in which the transmitter doesn't acknowledge a byte
    missing_ack : natural; -- this byte
    hold_clock  : natural; -- number of the falling clock edge after which the transmitter holds the clock low
    hold_time   : time;
    scl_stuck   : time;    -- line held low from the beginning
    sda_stuck   : time;
    is_error    : boolean; -- ERROR has to be set before the transfer succeeds
  end record;

  type t_scenarios is array (natural range <>) of t_scenario;
  constant C_SCENARIOS : t_scenarios := (
    (0,   0, 0,  0 us,  0 ms, 0 ms, false), -- correct transfer
    (0,   0, 5,  20 us, 0 ms, 0 ms, false), -- clock held for a moment in a data bit
    (0,   0, 18, 20 us, 0 ms, 0 ms, false), -- and in an acknowledge bit
    (1,   0, 0,  0 us,  0 ms, 0 ms, true),  -- the address isn't acknowledged once
    (100, 0, 0,  0 us,  0 ms, 0 ms, true),  -- or many times
    (2,   1, 0,  0 us,  0 ms, 0 ms, true),
    (2,   2, 0,  0 us,  0 ms, 0 ms, true),
    (0,   0, 4,  5 ms,  0 ms, 0 ms, true),  -- clock held for a long time in a data bit
    (0,   0, 9,  5 ms,  0 ms, 0 ms, true),  -- in an acknowledge bit
    (0,   0, 28, 5 ms,  0 ms, 0 ms, true),  -- before the stop condition
    (0,   0, 0,  0 us,  5 ms, 0 ms, true),
    (0,   0, 0,  0 us,  0 ms, 5 ms, true)
    );

  signal clock : std_logic := '0';
  signal reset : std_logic := '1';

  signal scl, sda           : std_logic;
  signal scl_oe, sda_oe     : std_logic;
  signal ready, error       : std_logic;
  signal model_scl, model_sda : std_logic := '0'; -- '1' = the model drives the line low
  signal scl_stuck, sda_stuck : std_logic := '0';

  signal scenario  : natural range C_SCENARIOS'range := 0;
  signal received  : t_bytes(0 to 2);
  signal clocks    : natural := 0; -- in the current transfer
  signal starts    : natural := 0;
  signal stops     : natural := 0;
  signal was_error : boolean := false;
begin
  clock <= not clock after 10 ns;

  -- Open-drain lines with pull-up resistors.
  scl <= 'H';
  sda <= 'H';
  scl <= '0' when scl_oe or model_scl or scl_stuck else 'Z';
  sda <= '0' when sda_oe or model_sda or sda_stuck else 'Z';

  dut : entity work.hdmi_i2c
    generic map (G_CLOCK_HZ => 50_000_000)
    port map (
      CLOCK      => clock,
      RESET      => reset,
      I2C_SCL_I  => scl,
      I2C_SDA_I  => sda,
      I2C_SCL_OE => scl_oe,
      I2C_SDA_OE => sda_oe,
      READY      => ready,
      ERROR      => error
      );

  transmitter : process (scl, sda, reset)
    variable v_falls   : natural;
    variable v_rise    : time;
    variable v_is_busy : boolean; -- between the start and the stop condition
  begin
    if reset then
      clocks    <= 0;
      starts    <= 0;
      stops     <= 0;
      received  <= (others => (others => '0'));
      model_scl <= '0';
      model_sda <= '0';
      v_falls   := 0;
      v_rise    := 0 ns;
      v_is_busy := false;
    elsif rising_edge(scl) then
      assert v_rise = 0 ns or now - v_rise >= 2.5 us report "The clock is faster than 400 kHz" severity failure;
      v_rise := now;
      clocks <= clocks + 1;
      if clocks < 27 and clocks mod 9 < 8 then
        received(clocks / 9)(7 - clocks mod 9) <= to_x01(sda);
      end if;
    elsif falling_edge(scl) then
      v_falls := v_falls + 1;
      assert v_falls = 1 or now - v_rise >= 0.6 us report "The clock pulse is too short" severity failure;
      -- After the eighth bit the transmitter acknowledges the byte.
      model_sda <= '1' after 100 ns when clocks mod 9 = 8 and
                   not (clocks / 9 = C_SCENARIOS(scenario).missing_ack and starts <= C_SCENARIOS(scenario).failures)
                   else '0' after 100 ns;
      if v_falls = C_SCENARIOS(scenario).hold_clock then
        model_scl <= '1', '0' after C_SCENARIOS(scenario).hold_time;
      end if;
    elsif sda'event and to_x01(scl) = '1' then
      if to_x01(sda) = '0' then
        assert not v_is_busy report "Data changed during a clock pulse" severity failure;
        v_is_busy := true;
        clocks <= 0;
        starts <= starts + 1;
      elsif v_is_busy then
        assert clocks mod 9 = 1 report "Stop condition inside a byte" severity failure;
        v_is_busy := false;
        stops <= stops + 1;
      end if;
    end if;
  end process;

  process (reset, error)
  begin
    was_error <= false when reset else true when error;
  end process;

  process
    procedure check(condition : boolean; message : string) is
    begin
      assert condition report message & " in scenario " & to_string(scenario) severity failure;
    end procedure;
  begin
    for i in C_SCENARIOS'range loop
      reset     <= '1';
      scenario  <= i;
      scl_stuck <= '1', '0' after C_SCENARIOS(i).scl_stuck + 10 ns;
      sda_stuck <= '1', '0' after C_SCENARIOS(i).sda_stuck + 10 ns;
      wait for 95 ns;
      reset <= '0';
      wait until ready = '1' for 10 ms;
      check(ready = '1' and error = '0', "The transmitter is not configured");
      check(was_error = C_SCENARIOS(i).is_error, "Wrong error signal");
      check(received = C_EXPECTED and clocks = 28, "Wrong bytes");

      -- The transfer isn't repeated after it has succeeded.
      wait for 100 us;
      check(ready = '1' and error = '0', "The result has changed");
      check(scl_oe = '0' and sda_oe = '0', "The bus is not released");
      check(starts = C_SCENARIOS(i).failures + 1 and stops = starts, "Wrong number of transfers");
    end loop;
    report "All scenarios passed";
    finish;
  end process;
end architecture sim;
