library ieee;
use ieee.std_logic_1164.all;

-- Replaces the vendor IOPLL. The pixel clock is not generated, because the
-- system testbench checks UART output and SD card contents, not the picture.
entity pll is
  port (
    refclk   : in  std_logic;
    locked   : out std_logic;
    rst      : in  std_logic;
    outclk_0 : out std_logic
    );
end entity pll;

architecture sim of pll is
begin
  outclk_0 <= '0';

  process (refclk, rst)
  begin
    if rst = '1' then
      locked <= '0';
    elsif rising_edge(refclk) then
      locked <= '1';
    end if;
  end process;
end architecture sim;
