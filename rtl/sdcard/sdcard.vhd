library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sdcard is
  generic (
    G_CLOCK_HZ        : positive
    );
  port (
    CLOCK  : in  std_logic;
    RESET  : in  std_logic;
    ENABLE : in  std_logic;
    
    SD_CLK     : out std_logic;
    SD_CMD     : out std_logic; -- MOSI
    SD_DATA0   : in  std_logic; -- MISO
    SD_DATA3   : out std_logic; -- CS
    CHAR       : out std_logic_vector(7 downto 0)
    );
end entity sdcard;

architecture rtl of sdcard is
begin
  process (CLOCK, RESET)
  begin
    if RESET = '1' then
    elsif rising_edge(CLOCK) then
      if ENABLE = '0' then
      else
    end if;
  end if;
end process;
end architecture rtl;
