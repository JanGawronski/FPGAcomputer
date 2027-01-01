library ieee;
use ieee.std_logic_1164.all;

-- Replaces the vendor reset release IP.
entity agilex_reset_release is
  port (
    ninit_done : out std_logic
    );
end entity agilex_reset_release;

architecture sim of agilex_reset_release is
begin
  ninit_done <= '1', '0' after 200 ns;
end architecture sim;
