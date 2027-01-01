library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity on_chip_ram is
  generic (
    G_ADDR_WIDTH : positive;
    G_DATA_WIDTH : positive
    );
  port (
    CLOCK     : in  std_logic;
    RESET     : in  std_logic;

    RAM_REQ_VALID : in  std_logic;
    RAM_REQ_READY : out std_logic;
    RAM_REQ_WRITE : in  std_logic;
    RAM_REQ_ADDR  : in  std_logic_vector(G_ADDR_WIDTH - 1 downto 0);
    RAM_REQ_WDATA : in  std_logic_vector(G_DATA_WIDTH - 1 downto 0);

    RAM_RSP_VALID : out std_logic;
    RAM_RSP_READY : in  std_logic;
    RAM_RSP_RDATA : out std_logic_vector(G_DATA_WIDTH - 1 downto 0)
    );
end entity on_chip_ram;

architecture rtl of on_chip_ram is
  type ram_t is array (0 to 2 ** G_ADDR_WIDTH - 1) of std_logic_vector(G_DATA_WIDTH - 1 downto 0);
  signal ram_mem : ram_t;

  attribute ramstyle : string;
  attribute ramstyle of ram_mem : signal is "M20K";

  type state_t is (
    idle,
    send_response
    );
  signal state : state_t := idle;

  signal ram_en    : std_logic;
  signal ram_we    : std_logic;
  signal ram_addr  : natural range 0 to 2 ** G_ADDR_WIDTH - 1;
  signal ram_rdata : std_logic_vector(G_DATA_WIDTH - 1 downto 0) := (others => '0');
  signal rsp_zero  : std_logic := '1';
begin

  RAM_REQ_READY <= '1' when RESET = '0' and state = idle else '0';
  RAM_RSP_VALID <= '1' when RESET = '0' and state = send_response else '0';
  RAM_RSP_RDATA <= (others => '0') when rsp_zero else ram_rdata;

  ram_en   <= '1' when RESET = '0' and state = idle and RAM_REQ_VALID = '1' else '0';
  ram_we   <= RAM_REQ_WRITE;
  ram_addr <= to_integer(unsigned(RAM_REQ_ADDR));

  process (CLOCK)
  begin
    if rising_edge(CLOCK) then
      if ram_en then
        if ram_we then
          ram_mem(ram_addr) <= RAM_REQ_WDATA;
        end if;
        ram_rdata <= ram_mem(ram_addr);
      end if;
    end if;
  end process;

  process (CLOCK, RESET)
  begin
    if RESET then
      state    <= idle;
      rsp_zero <= '1';
    elsif rising_edge(CLOCK) then
      case state is
        when idle =>
          if RAM_REQ_VALID then
            rsp_zero <= RAM_REQ_WRITE;
            state <= send_response;
          end if;

        when send_response =>
          if RAM_RSP_READY then
            state <= idle;
          end if;
      end case;
    end if;
  end process;

end architecture rtl;
