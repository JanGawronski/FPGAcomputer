library ieee;
use ieee.std_logic_1164.all;

entity ram_arbiter is
  generic (
    G_CLIENTS    : positive;
    G_ADDR_WIDTH : positive;
    G_DATA_WIDTH : positive
    );
  port (
    CLOCK : in std_logic;
    RESET : in std_logic;

    C_REQ_VALID : in  std_logic_vector(G_CLIENTS - 1 downto 0);
    C_REQ_READY : out std_logic_vector(G_CLIENTS - 1 downto 0);
    C_REQ_WRITE : in  std_logic_vector(G_CLIENTS - 1 downto 0);
    C_REQ_ADDR  : in  std_logic_vector(G_CLIENTS * G_ADDR_WIDTH - 1 downto 0);
    C_REQ_WDATA : in  std_logic_vector(G_CLIENTS * G_DATA_WIDTH - 1 downto 0);

    C_RSP_VALID : out std_logic_vector(G_CLIENTS - 1 downto 0);
    C_RSP_READY : in  std_logic_vector(G_CLIENTS - 1 downto 0);
    C_RSP_RDATA : out std_logic_vector(G_CLIENTS * G_DATA_WIDTH - 1 downto 0);

    RAM_REQ_VALID : out std_logic;
    RAM_REQ_READY : in  std_logic;
    RAM_REQ_WRITE : out std_logic;
    RAM_REQ_ADDR  : out std_logic_vector(G_ADDR_WIDTH - 1 downto 0);
    RAM_REQ_WDATA : out std_logic_vector(G_DATA_WIDTH - 1 downto 0);

    RAM_RSP_VALID : in  std_logic;
    RAM_RSP_READY : out std_logic;
    RAM_RSP_RDATA : in  std_logic_vector(G_DATA_WIDTH - 1 downto 0)
  );
end entity;

architecture rtl of ram_arbiter is
  type state_t is (
    idle,
    send_request,
    receive_response
    );
  signal state : state_t := idle;

  signal owner : natural range 0 to G_CLIENTS - 1 := 0;
begin

  process(all)
  begin
    C_REQ_READY   <= (others => '0');
    C_RSP_VALID   <= (others => '0');
    C_RSP_RDATA   <= (others => '0');
    RAM_REQ_ADDR  <= (others => '0');
    RAM_REQ_WDATA <= (others => '0');    

    case state is
      when idle =>  
        RAM_REQ_VALID <= '0';
        RAM_REQ_WRITE <= '0';
        RAM_RSP_READY <= '0';
      when send_request | receive_response =>
        RAM_REQ_VALID      <= C_REQ_VALID(owner);
        C_REQ_READY(owner) <= RAM_REQ_READY;
        RAM_REQ_WRITE      <= C_REQ_WRITE(owner);
        RAM_REQ_ADDR       <= C_REQ_ADDR((owner + 1) * G_ADDR_WIDTH - 1 downto owner * G_ADDR_WIDTH);
        RAM_REQ_WDATA      <= C_REQ_WDATA((owner + 1) * G_DATA_WIDTH - 1 downto owner * G_DATA_WIDTH);
        
        C_RSP_VALID(owner) <= RAM_RSP_VALID;
        RAM_RSP_READY      <= C_RSP_READY(owner);
        C_RSP_RDATA((owner + 1) * G_DATA_WIDTH - 1 downto owner * G_DATA_WIDTH) <= RAM_RSP_RDATA;
    end case;
  end process;

  process(CLOCK, RESET)
    variable v_client : natural range 0 to G_CLIENTS - 1;
  begin
    if RESET then
      state <= idle;
      owner <= 0;
    elsif rising_edge(CLOCK) then
      case state is
        when idle =>
          for i in 1 to G_CLIENTS loop
            v_client := (owner + i) mod G_CLIENTS;
            if C_REQ_VALID(v_client) then
              owner <= v_client;
              state <= send_request;
              exit;
            end if;
          end loop;

        when send_request =>
          if C_REQ_VALID(owner) and RAM_REQ_READY then
            state <= receive_response;
          end if;
          
        when receive_response =>
          if C_RSP_READY(owner) and RAM_RSP_VALID then
            state <= idle;
          end if;
      end case;
    end if;
  end process;

end architecture;
