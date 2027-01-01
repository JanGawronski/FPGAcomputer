library ieee;
use ieee.std_logic_1164.all;

-- Lets several clients use one file system. Every client has its own ready flag
-- and its own copy of the last result, so a client never sees a result of another one.
entity filesystem_arbiter is
  generic (
    G_CLIENTS        : positive;
    G_RAM_ADDR_WIDTH : positive;
    G_DATA_WIDTH     : positive
    );
  port (
    CLOCK : in std_logic;
    RESET : in std_logic;

    C_REQ_VALID : in  std_logic_vector(G_CLIENTS - 1 downto 0);
    C_REQ_DATA  : in  std_logic_vector(G_CLIENTS * G_RAM_ADDR_WIDTH - 1 downto 0);
    C_RSP_VALID : out std_logic_vector(G_CLIENTS - 1 downto 0);
    C_RSP_DATA  : out std_logic_vector(G_CLIENTS * G_DATA_WIDTH - 1 downto 0);

    FILESYSTEM_REQ_VALID : out std_logic;
    FILESYSTEM_REQ_DATA  : out std_logic_vector(G_RAM_ADDR_WIDTH - 1 downto 0);
    FILESYSTEM_RSP_VALID : in  std_logic;
    FILESYSTEM_RSP_DATA  : in  std_logic_vector(G_DATA_WIDTH - 1 downto 0)
  );
end entity;

architecture rtl of filesystem_arbiter is
  type state_t is (
    prepare,
    idle,
    send_request,
    receive_response
    );
  signal state : state_t := prepare;

  signal owner : natural range 0 to G_CLIENTS - 1 := 0;
begin

  process(CLOCK, RESET)
    variable v_client : natural range 0 to G_CLIENTS - 1;
  begin
    if RESET then
      state <= prepare;
      owner <= 0;
      C_RSP_VALID <= (others => '0');
      C_RSP_DATA  <= (others => '0');
      FILESYSTEM_REQ_VALID <= '0';
      FILESYSTEM_REQ_DATA  <= (others => '0');
    elsif rising_edge(CLOCK) then
      case state is
        when prepare =>
          if FILESYSTEM_RSP_VALID then
            C_RSP_VALID <= (others => '1');
            state <= idle;
          end if;

        when idle =>
          for i in 1 to G_CLIENTS loop
            v_client := (owner + i) mod G_CLIENTS;
            if C_REQ_VALID(v_client) then
              owner <= v_client;
              FILESYSTEM_REQ_VALID <= '1';
              FILESYSTEM_REQ_DATA  <= C_REQ_DATA((v_client + 1) * G_RAM_ADDR_WIDTH - 1 downto v_client * G_RAM_ADDR_WIDTH);
              state <= send_request;
              exit;
            end if;
          end loop;

        when send_request =>
          if not FILESYSTEM_RSP_VALID then
            FILESYSTEM_REQ_VALID <= '0';
            C_RSP_VALID(owner)   <= '0';
            state <= receive_response;
          end if;

        when receive_response =>
          if FILESYSTEM_RSP_VALID and not C_REQ_VALID(owner) then
            C_RSP_VALID(owner) <= '1';
            C_RSP_DATA((owner + 1) * G_DATA_WIDTH - 1 downto owner * G_DATA_WIDTH) <= FILESYSTEM_RSP_DATA;
            state <= idle;
          end if;
      end case;
    end if;
  end process;

end architecture;
