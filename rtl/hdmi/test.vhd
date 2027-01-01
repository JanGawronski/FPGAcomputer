library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity hdmi_test is
  port(
    PIXEL_CLK   : in std_logic;
    RESET_PIXEL : in std_logic;

    HDMI_TX_HS : out std_logic;
    HDMI_TX_VS : out std_logic;
    HDMI_TX_D  : out std_logic_vector(23 downto 0); -- red, green, blue
    HDMI_TX_DE : out std_logic
  );
end entity hdmi_test;

architecture rtl of hdmi_test is
  constant C_H_VISIBLE    : positive := 1920;
  constant C_H_SYNC_START : positive := C_H_VISIBLE + 88;
  constant C_H_SYNC_END   : positive := C_H_SYNC_START + 44;
  constant C_H_TOTAL      : positive := C_H_SYNC_END + 148;

  constant C_V_VISIBLE    : positive := 1080;
  constant C_V_SYNC_START : positive := C_V_VISIBLE + 4;
  constant C_V_SYNC_END   : positive := C_V_SYNC_START + 5;
  constant C_V_TOTAL      : positive := C_V_SYNC_END + 36;

  constant C_BAR_COUNT   : positive := 8;
  constant C_BAR_WIDTH   : positive := C_H_VISIBLE / C_BAR_COUNT;
  constant C_PART_HEIGHT : positive := C_V_VISIBLE / 3;

  subtype t_colour is std_logic_vector(23 downto 0);
  subtype t_x is natural range 0 to C_H_TOTAL - 1;
  subtype t_y is natural range 0 to C_V_TOTAL - 1;

  signal x : t_x := 0;
  signal y : t_y := 0;

  function colour_bar(x : t_x) return t_colour is
    variable bar : unsigned(2 downto 0) := (others => '0');
  begin
    for i in 1 to C_BAR_COUNT - 1 loop
      if x >= i * C_BAR_WIDTH then
        bar := to_unsigned(i, bar'length);
      end if;
    end loop;
    return (23 downto 16 => not bar(1), 15 downto 8 => not bar(2), 7 downto 0 => not bar(0));
  end function;

  function picture(x : t_x; y : t_y) return t_colour is
    constant C_COLUMN : unsigned(10 downto 0) := to_unsigned(x, 11);
    constant C_LEVEL  : std_logic_vector(7 downto 0) := std_logic_vector(C_COLUMN(10 downto 3));
  begin
    if x = 0 or x = C_H_VISIBLE - 1 or y = 0 or y = C_V_VISIBLE - 1 then
      return (23 downto 0 => '1');
    elsif y < C_PART_HEIGHT then
      return colour_bar(x);
    elsif y < 2 * C_PART_HEIGHT then
      return C_LEVEL & C_LEVEL & C_LEVEL;
    elsif (x + y) mod 2 = 0 then
      return (23 downto 0 => '1');
    else
      return (23 downto 0 => '0');
    end if;
  end function;
begin
  process (PIXEL_CLK, RESET_PIXEL)
  begin
    if RESET_PIXEL then
      x <= 0;
      y <= 0;
      HDMI_TX_HS <= '0';
      HDMI_TX_VS <= '0';
      HDMI_TX_DE <= '0';
      HDMI_TX_D  <= (others => '0');
    elsif rising_edge(PIXEL_CLK) then
      if x < C_H_TOTAL - 1 then
        x <= x + 1;
      else
        x <= 0;
        y <= y + 1 when y < C_V_TOTAL - 1 else 0;
      end if;

      if x = C_H_SYNC_START then
        HDMI_TX_HS <= '1';
        if y = C_V_SYNC_START - 1 then
          HDMI_TX_VS <= '1';
        elsif y = C_V_SYNC_END - 1 then
          HDMI_TX_VS <= '0';
        end if;
      elsif x = C_H_SYNC_END then
        HDMI_TX_HS <= '0';
      end if;

      if x < C_H_VISIBLE and y < C_V_VISIBLE then
        HDMI_TX_DE <= '1';
        HDMI_TX_D  <= picture(x, y);
      else
        HDMI_TX_DE <= '0';
        HDMI_TX_D  <= (others => '0');
      end if;
    end if;
  end process;
end architecture rtl;
