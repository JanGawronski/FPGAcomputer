library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

-- SDHC card in SPI mode 0. Supports only the commands used by sdcard.vhd.
-- Images are text files with one 32-bit hexadecimal word per line.
-- With G_FAULTY_START the card doesn't answer each command of the initialization
-- the first time and answers it incorrectly the second time.
entity sd_card_model is
  generic (
    G_SECTOR_COUNT : positive := 65;
    G_FAULTY_START : boolean  := false;
    G_IMAGE_IN     : string;
    G_IMAGE_OUT    : string
    );
  port (
    SCLK : in  std_logic;
    CS   : in  std_logic;
    MOSI : in  std_logic;
    MISO : out std_logic := '1';
    DUMP : in  std_logic
    );
end entity sd_card_model;

architecture sim of sd_card_model is
  constant C_WORDS_PER_SECTOR : positive := 128;
  constant C_BUSY_BYTES       : positive := 20;
  constant C_ACMD41_ATTEMPTS  : positive := 3;

  type t_received is array (0 to 63) of natural; -- how many times each command was received
  type t_memory is array (0 to G_SECTOR_COUNT * C_WORDS_PER_SECTOR - 1) of std_logic_vector(31 downto 0);
begin

  process
    file image           : text;
    variable image_line  : line;
    variable memory      : t_memory := (others => (others => '0'));
    variable word        : std_logic_vector(31 downto 0);
    variable command     : std_logic_vector(47 downto 0);
    variable index       : natural;
    variable argument    : natural;
    variable is_idle     : boolean := true;
    variable is_app      : boolean := false;
    variable acmd41_left : natural := C_ACMD41_ATTEMPTS;
    variable received    : t_received := (others => 0);
    variable is_faulty   : boolean;

    variable bits : natural := 0; -- clock pulses since CS went low

    procedure save_image is
    begin
      file_open(image, G_IMAGE_OUT, write_mode);
      for i in memory'range loop
        hwrite(image_line, memory(i));
        writeline(image, image_line);
      end loop;
      file_close(image);
    end procedure;

    procedure next_edge is
    begin
      wait on SCLK, DUMP;
      if rising_edge(SCLK) then
        bits := bits + 1 when CS = '0' else 0;
      end if;
      if rising_edge(DUMP) then
        save_image;
      end if;
    end procedure;

    -- The card keeps MISO high while it listens.
    procedure receive_bit(variable value : out std_logic) is
    begin
      loop
        next_edge;
        if falling_edge(SCLK) then
          MISO <= '1';
        end if;
        exit when rising_edge(SCLK);
      end loop;
      value := MOSI;
    end procedure;

    procedure send_byte(value : std_logic_vector(7 downto 0)) is
    begin
      for i in 7 downto 0 loop
        loop
          next_edge;
          exit when falling_edge(SCLK);
        end loop;
        MISO <= value(i);
      end loop;
    end procedure;

    procedure receive_start_bit is
      variable value : std_logic;
    begin
      loop
        receive_bit(value);
        exit when value = '0' and CS = '0';
      end loop;
    end procedure;

    procedure send_r1 is
    begin
      if is_idle then
        send_byte(x"01");
      else
        send_byte(x"00");
      end if;
    end procedure;
  begin
    file_open(image, G_IMAGE_IN, read_mode);
    for i in memory'range loop
      exit when endfile(image);
      readline(image, image_line);
      hread(image_line, word);
      memory(i) := word;
    end loop;
    file_close(image);

    loop
      command := (others => '0');
      receive_start_bit;
      for i in 46 downto 0 loop
        receive_bit(command(i));
      end loop;
      index    := to_integer(unsigned(command(45 downto 40)));
      argument := to_integer(unsigned(command(38 downto 8)));

      received(index) := received(index) + 1;
      is_faulty := G_FAULTY_START and received(index) <= 2 and
                   (index = 0 or index = 8 or index = 55 or index = 41 or index = 58);
      if is_faulty then
        if received(index) = 2 then
          send_byte(x"05");
        end if;
        is_app := index = 55;
        next;
      end if;

      send_byte(x"FF");
      case index is
        when 0 =>
          is_idle     := true;
          acmd41_left := C_ACMD41_ATTEMPTS;
          send_r1;

        when 8 =>
          send_r1;
          send_byte(x"00");
          send_byte(x"00");
          send_byte(x"01");
          send_byte(x"AA");

        when 55 =>
          send_r1;

        when 41 =>
          assert is_app report "ACMD41 without CMD55" severity failure;
          acmd41_left := acmd41_left - 1;
          is_idle     := acmd41_left /= 0;
          send_r1;

        when 58 =>
          send_r1;
          send_byte(x"C0");
          send_byte(x"FF");
          send_byte(x"80");
          send_byte(x"00");

        when 17 =>
          assert argument < G_SECTOR_COUNT report "CMD17 outside the card" severity failure;
          send_r1;
          send_byte(x"FF");
          send_byte(x"FF");
          send_byte(x"FE");
          for i in 0 to C_WORDS_PER_SECTOR - 1 loop
            word := memory(argument * C_WORDS_PER_SECTOR + i);
            send_byte(word(31 downto 24));
            send_byte(word(23 downto 16));
            send_byte(word(15 downto 8));
            send_byte(word(7 downto 0));
          end loop;
          send_byte(x"12");
          send_byte(x"34");

        when 24 =>
          assert argument < G_SECTOR_COUNT report "CMD24 outside the card" severity failure;
          send_r1;
          send_byte(x"FF");
          receive_start_bit;
          assert bits mod 8 = 0 report "the data token is not aligned to a byte" severity failure;
          for i in 0 to C_WORDS_PER_SECTOR - 1 loop
            for bit_index in 31 downto 0 loop
              receive_bit(word(bit_index));
            end loop;
            memory(argument * C_WORDS_PER_SECTOR + i) := word;
          end loop;
          for i in 0 to 15 loop
            receive_bit(word(0));
          end loop;
          send_byte(x"E5");
          for i in 1 to C_BUSY_BYTES loop
            send_byte(x"00");
          end loop;

        when others =>
          report "unsupported command " & integer'image(index) severity failure;
      end case;
      is_app := index = 55;
    end loop;
  end process;
end architecture sim;
