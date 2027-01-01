library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library pll;

entity system_top is
  port (
    -- CLOCK
    CLOCK0_50  : in    std_logic;
    CLOCK1_50  : in    std_logic;
    CLOCK2_50  : in    std_logic;
    CLOCK3_50  : in    std_logic;

    -- KEY (low-active)
    KEY        : in    std_logic_vector(1 downto 0);

    -- FPGA UART
    FPGA_UART_TX : out  std_logic;
    FPGA_UART_RX : in   std_logic;

    -- SW
    SW         : in     std_logic_vector(1 downto 0);

    -- LED (low-active)
    LED        : out    std_logic_vector(3 downto 0);

    -- SDRAM
    DRAM_CLK   : out    std_logic;
    DRAM_CKE   : out    std_logic;
    DRAM_ADDR  : out    std_logic_vector(12 downto 0);
    DRAM_BA    : out    std_logic_vector(1 downto 0);
    DRAM_DQ    : inout  std_logic_vector(31 downto 0);
    DRAM_CS_n  : out    std_logic;
    DRAM_WE_n  : out    std_logic;
    DRAM_CAS_n : out    std_logic;
    DRAM_RAS_n : out    std_logic;
    DRAM_DQM   : out    std_logic_vector(3 downto 0);

    -- SD
    SD_CLK     : out    std_logic;
    SD_DATA    : inout  std_logic_vector(3 downto 0);
    SD_CMD     : inout  std_logic;

    -- HDMI
    HDMI_I2C_SCL  : inout std_logic;
    HDMI_I2C_SDA  : inout std_logic;
    HDMI_TX_HS    : out   std_logic;
    HDMI_TX_VS    : out   std_logic;
    HDMI_TX_D     : out   std_logic_vector(23 downto 0);
    HDMI_TX_DE    : out   std_logic;
    HDMI_TX_CLK_p : out   std_logic;
    HDMI_ISEL     : out   std_logic;
    HDMI_PD_n     : out   std_logic;
    DDC_I2C_SCL   : inout std_logic;
    DDC_I2C_SDA   : inout std_logic;

    -- NET
    NET_TX_CLK   : out   std_logic;
    NET_TX_DATA  : out   std_logic_vector(3 downto 0);
    NET_TX_CTRL  : out   std_logic;
    NET_RX_CLK   : in    std_logic;
    NET_RX_DATA  : in    std_logic_vector(3 downto 0);
    NET_RX_CTRL  : in    std_logic;
    NET_MDC      : out   std_logic;
    NET_MDIO     : inout std_logic;
    NET_RESET_n  : out   std_logic;

    -- GPIO
    GPIO_D       : inout std_logic_vector(35 downto 0);

    -- TMD0
    TMD0_D       : inout std_logic_vector(7 downto 0);

    -- TMD1
    TMD1_D       : inout std_logic_vector(7 downto 0)
    );
end entity system_top;

architecture rtl of system_top is
  component agilex_reset_release is
    port (
      ninit_done : out std_logic
      );
  end component agilex_reset_release;

  constant C_CLOCK_HZ : positive := 50_000_000;

  constant C_RAM_ADDR_WIDTH : positive := 16;
  constant C_RAM_DATA_WIDTH : positive := 32;

  constant C_UART_BAUD : positive := 115200;

  constant C_SDCARD_ADDR_WIDTH : positive := 32;
  
  type t_hdmi_state is (
    hdmi_state_prepare,
    hdmi_state_terminal,
    hdmi_state_test_image
    );

  signal hdmi_state : t_hdmi_state := hdmi_state_prepare;
  signal hdmi_out_hs, hdmi_out_vs, hdmi_out_de : std_logic := '0';
  signal hdmi_out_d : std_logic_vector(23 downto 0) := (others => '0');

  type t_ram_client is (
    ram_client_cpu,
    ram_client_shell,
    ram_client_filesystem,
    ram_client_assembler
   );

  type t_filesystem_client is (
    filesystem_client_cpu,
    filesystem_client_shell
   );

  constant C_RAM_CLIENT_COUNT : positive := t_ram_client'pos(t_ram_client'high) + 1;  
  constant C_FILESYSTEM_CLIENT_COUNT : positive := t_filesystem_client'pos(t_filesystem_client'high) + 1;
  
  signal config_reset_request     : std_logic := '1';
  signal button_reset_request     : std_logic;
  signal pll_reset_request        : std_logic;
  signal functional_reset_request : std_logic;
  signal reset_50                 : std_logic := '1';
  signal reset_pixel              : std_logic := '1';

  -- RAM
  signal ram_client_req_valid : std_logic_vector(C_RAM_CLIENT_COUNT - 1 downto 0);
  signal ram_client_req_ready : std_logic_vector(C_RAM_CLIENT_COUNT - 1 downto 0);
  signal ram_client_req_write : std_logic_vector(C_RAM_CLIENT_COUNT - 1 downto 0);
  signal ram_client_req_addr  : std_logic_vector(C_RAM_CLIENT_COUNT * C_RAM_ADDR_WIDTH - 1 downto 0);
  signal ram_client_req_wdata : std_logic_vector(C_RAM_CLIENT_COUNT * C_RAM_DATA_WIDTH - 1 downto 0);

  signal ram_client_rsp_valid : std_logic_vector(C_RAM_CLIENT_COUNT - 1 downto 0);
  signal ram_client_rsp_ready : std_logic_vector(C_RAM_CLIENT_COUNT - 1 downto 0);
  signal ram_client_rsp_rdata : std_logic_vector(C_RAM_CLIENT_COUNT * C_RAM_DATA_WIDTH - 1 downto 0);

  signal ram_req_valid : std_logic;
  signal ram_req_ready : std_logic;
  signal ram_req_write : std_logic;
  signal ram_req_addr  : std_logic_vector(C_RAM_ADDR_WIDTH - 1 downto 0);
  signal ram_req_wdata : std_logic_vector(C_RAM_DATA_WIDTH - 1 downto 0);

  signal ram_rsp_valid : std_logic;
  signal ram_rsp_ready : std_logic;
  signal ram_rsp_rdata : std_logic_vector(C_RAM_DATA_WIDTH - 1 downto 0);
    
  signal cpu_req_valid   : std_logic;
  signal cpu_req_data    : std_logic_vector(C_RAM_ADDR_WIDTH - 1 downto 0);
  signal cpu_rsp_valid   : std_logic;
  signal cpu_rsp_data    : std_logic_vector(C_RAM_DATA_WIDTH - 1 downto 0);
  signal cpu_output_char : std_logic_vector(7 downto 0);
  
  signal assembler_req_valid : std_logic;
  signal assembler_req_data  : std_logic_vector(C_RAM_ADDR_WIDTH - 1 downto 0);
  signal assembler_rsp_valid : std_logic;
  signal assembler_rsp_data  : std_logic_vector(C_RAM_DATA_WIDTH - 1 downto 0);

  signal led_status : std_logic_vector(3 downto 0);
  signal pll_locked : std_logic := '0';
  signal pll_outclk : std_logic := '0';

  signal test_image : std_logic := '0';

  signal terminal_hdmi_tx_hs    : std_logic := '0';
  signal terminal_hdmi_tx_vs    : std_logic := '0';
  signal terminal_hdmi_tx_d     : std_logic_vector(23 downto 0) := (others => '0');
  signal terminal_hdmi_tx_de    : std_logic := '0';

  signal terminal_input_char   : std_logic_vector(7 downto 0);

  signal keyboard_output_char : std_logic_vector(7 downto 0);

  signal shell_input_char   : std_logic_vector(7 downto 0);
  signal shell_output_char  : std_logic_vector(7 downto 0);

  signal hdmi_ready         : std_logic := '0';
  signal hdmi_error         : std_logic := '0';

  signal test_hdmi_tx_hs    : std_logic := '0';
  signal test_hdmi_tx_vs    : std_logic := '0';
  signal test_hdmi_tx_d     : std_logic_vector(23 downto 0) := (others => '0');
  signal test_hdmi_tx_de    : std_logic := '0';

  signal sel_hdmi_i2c_scl_oe : std_logic := '0';
  signal sel_hdmi_i2c_sda_oe : std_logic := '0';

  signal sd_req_valid : std_logic;
  signal sd_req_ready : std_logic;
  signal sd_req_write : std_logic;
  signal sd_req_addr  : std_logic_vector(C_SDCARD_ADDR_WIDTH - 1 downto 0);

  signal sd_transfer_req_valid : std_logic;
  signal sd_transfer_req_ready : std_logic;
  signal sd_transfer_req_wdata : std_logic_vector(C_RAM_DATA_WIDTH - 1 downto 0);
  signal sd_transfer_rsp_valid : std_logic;
  signal sd_transfer_rsp_ready : std_logic;
  signal sd_transfer_rsp_rdata : std_logic_vector(C_RAM_DATA_WIDTH - 1 downto 0);

  signal sdcard_output : std_logic_vector(C_RAM_DATA_WIDTH - 1 downto 0);

  signal filesystem_req_valid : std_logic := '0';
  signal filesystem_req_data  : std_logic_vector(C_RAM_ADDR_WIDTH - 1 downto 0);
  signal filesystem_rsp_valid : std_logic := '0';
  signal filesystem_rsp_data  : std_logic_vector(C_RAM_DATA_WIDTH - 1 downto 0);

  signal filesystem_client_req_valid : std_logic_vector(C_FILESYSTEM_CLIENT_COUNT - 1 downto 0);
  signal filesystem_client_req_data  : std_logic_vector(C_FILESYSTEM_CLIENT_COUNT * C_RAM_ADDR_WIDTH - 1 downto 0);
  signal filesystem_client_rsp_valid : std_logic_vector(C_FILESYSTEM_CLIENT_COUNT - 1 downto 0);
  signal filesystem_client_rsp_data  : std_logic_vector(C_FILESYSTEM_CLIENT_COUNT * C_RAM_DATA_WIDTH - 1 downto 0);
  
begin
  u_reset_release : component agilex_reset_release
    port map (
      ninit_done => config_reset_request
      );

  button_reset_request     <= not KEY(0);
  pll_reset_request        <= config_reset_request or button_reset_request;
  functional_reset_request <= pll_reset_request or not pll_locked;

  u_reset_50 : entity work.reset_synchronizer
    port map (
      CLOCK        => CLOCK0_50,
      ASYNC_RESET  => functional_reset_request,
      SYNCED_RESET => reset_50
      );

  u_reset_pixel : entity work.reset_synchronizer
    port map (
      CLOCK        => pll_outclk,
      ASYNC_RESET  => functional_reset_request,
      SYNCED_RESET => reset_pixel
      );
  
  process (pll_outclk, reset_pixel)
  begin
    if reset_pixel then
      hdmi_out_hs <= '0';
      hdmi_out_vs <= '0';
      hdmi_out_de <= '0';
      hdmi_out_d  <= (others => '0');
    elsif rising_edge(pll_outclk) then
      if hdmi_state = hdmi_state_terminal then
        hdmi_out_hs <= terminal_hdmi_tx_hs;
        hdmi_out_vs <= terminal_hdmi_tx_vs;
        hdmi_out_de <= terminal_hdmi_tx_de;
        hdmi_out_d  <= terminal_hdmi_tx_d;
      else
        hdmi_out_hs <= test_hdmi_tx_hs;
        hdmi_out_vs <= test_hdmi_tx_vs;
        hdmi_out_de <= test_hdmi_tx_de;
        hdmi_out_d  <= test_hdmi_tx_d;
      end if;
    end if;
  end process;

  HDMI_TX_HS <= hdmi_out_hs;
  HDMI_TX_VS <= hdmi_out_vs;
  HDMI_TX_DE <= hdmi_out_de;
  HDMI_TX_D  <= hdmi_out_d;

  HDMI_TX_CLK_p <= '0' when reset_pixel else not pll_outclk;

  HDMI_ISEL <= not reset_50;
  HDMI_PD_n <= '1';

  HDMI_I2C_SCL <= '0' when sel_hdmi_i2c_scl_oe else 'Z';
  HDMI_I2C_SDA <= '0' when sel_hdmi_i2c_sda_oe else 'Z';

  shell_input_char <= keyboard_output_char;

  terminal_input_char <= cpu_output_char when cpu_output_char /= x"00" else shell_output_char;

  process (CLOCK0_50, reset_50)
  begin
    if reset_50 then
      hdmi_state <= hdmi_state_prepare;
    elsif rising_edge(CLOCK0_50) then

      case hdmi_state is
        when hdmi_state_prepare =>
          if hdmi_ready then
            hdmi_state <= hdmi_state_terminal;
          end if;
            
        when hdmi_state_terminal =>
          if test_image then
            hdmi_state <= hdmi_state_test_image;
          end if;
            
        when hdmi_state_test_image =>
          if not test_image then
            hdmi_state <= hdmi_state_terminal;
          end if;
      end case;
    end if;
  end process;

  u_on_chip_ram : entity work.on_chip_ram
    generic map (
      G_ADDR_WIDTH => C_RAM_ADDR_WIDTH,
      G_DATA_WIDTH => C_RAM_DATA_WIDTH
      )
    port map (
      CLOCK       => CLOCK0_50,
      RESET       => reset_50,

      RAM_REQ_VALID => ram_req_valid,
      RAM_REQ_READY => ram_req_ready,
      RAM_REQ_WRITE => ram_req_write,
      RAM_REQ_ADDR  => ram_req_addr,
      RAM_REQ_WDATA => ram_req_wdata,
      RAM_RSP_VALID => ram_rsp_valid,
      RAM_RSP_READY => ram_rsp_ready,
      RAM_RSP_RDATA => ram_rsp_rdata
      );

  ram_arbiter : entity work.ram_arbiter
    generic map (
      G_CLIENTS    => C_RAM_CLIENT_COUNT,
      G_ADDR_WIDTH => C_RAM_ADDR_WIDTH,
      G_DATA_WIDTH => C_RAM_DATA_WIDTH
      )
    port map (
      CLOCK => CLOCK0_50,
      RESET => reset_50,

      C_REQ_VALID => ram_client_req_valid,
      C_REQ_READY => ram_client_req_ready,
      C_REQ_WRITE => ram_client_req_write,
      C_REQ_ADDR  => ram_client_req_addr,
      C_REQ_WDATA => ram_client_req_wdata,

      C_RSP_VALID => ram_client_rsp_valid,
      C_RSP_READY => ram_client_rsp_ready,
      C_RSP_RDATA => ram_client_rsp_rdata,

      RAM_REQ_VALID => ram_req_valid,
      RAM_REQ_READY => ram_req_ready,
      RAM_REQ_WRITE => ram_req_write,
      RAM_REQ_ADDR  => ram_req_addr,
      RAM_REQ_WDATA => ram_req_wdata,

      RAM_RSP_VALID => ram_rsp_valid,
      RAM_RSP_READY => ram_rsp_ready,
      RAM_RSP_RDATA => ram_rsp_rdata
      );

  u_cpu : entity work.cpu
    generic map (
      G_RAM_ADDR_WIDTH  => C_RAM_ADDR_WIDTH,
      G_DATA_WIDTH      => C_RAM_DATA_WIDTH
      )
    port map (
      CLOCK      => CLOCK0_50,
      RESET      => reset_50,
      CHAR       => cpu_output_char,

      CPU_REQ_VALID => cpu_req_valid,
      CPU_REQ_DATA  => cpu_req_data,
      CPU_RSP_VALID => cpu_rsp_valid,
      CPU_RSP_DATA  => cpu_rsp_data,

      RAM_REQ_VALID => ram_client_req_valid(t_ram_client'pos(ram_client_cpu)),
      RAM_REQ_READY => ram_client_req_ready(t_ram_client'pos(ram_client_cpu)), 
      RAM_REQ_WRITE => ram_client_req_write(t_ram_client'pos(ram_client_cpu)),
      RAM_REQ_ADDR  => ram_client_req_addr((t_ram_client'pos(ram_client_cpu) + 1) * C_RAM_ADDR_WIDTH - 1 downto t_ram_client'pos(ram_client_cpu) * C_RAM_ADDR_WIDTH),
      RAM_REQ_WDATA => ram_client_req_wdata((t_ram_client'pos(ram_client_cpu) + 1) * C_RAM_DATA_WIDTH - 1 downto t_ram_client'pos(ram_client_cpu) * C_RAM_DATA_WIDTH),
      RAM_RSP_VALID => ram_client_rsp_valid(t_ram_client'pos(ram_client_cpu)),
      RAM_RSP_READY => ram_client_rsp_ready(t_ram_client'pos(ram_client_cpu)),
      RAM_RSP_RDATA => ram_client_rsp_rdata((t_ram_client'pos(ram_client_cpu) + 1) * C_RAM_DATA_WIDTH - 1 downto t_ram_client'pos(ram_client_cpu) * C_RAM_DATA_WIDTH),
      
      FILESYSTEM_REQ_VALID => filesystem_client_req_valid(t_filesystem_client'pos(filesystem_client_cpu)),
      FILESYSTEM_REQ_DATA  => filesystem_client_req_data((t_filesystem_client'pos(filesystem_client_cpu) + 1) * C_RAM_ADDR_WIDTH - 1 downto t_filesystem_client'pos(filesystem_client_cpu) * C_RAM_ADDR_WIDTH),
      FILESYSTEM_RSP_VALID => filesystem_client_rsp_valid(t_filesystem_client'pos(filesystem_client_cpu)),
      FILESYSTEM_RSP_DATA  => filesystem_client_rsp_data((t_filesystem_client'pos(filesystem_client_cpu) + 1) * C_RAM_DATA_WIDTH - 1 downto t_filesystem_client'pos(filesystem_client_cpu) * C_RAM_DATA_WIDTH)
      );

  led_status(0) <= hdmi_error;
  led_status(1) <= hdmi_ready;
  led_status(2) <= '1' when hdmi_state = hdmi_state_terminal else '0';
  led_status(3) <= '1' when hdmi_state = hdmi_state_test_image else '0';
  LED <= not led_status;

  u_pll : entity pll.pll
    port map (
      refclk   => CLOCK0_50,
      locked   => pll_locked,
      rst      => pll_reset_request,
      outclk_0 => pll_outclk
      );
 
  shell : entity work.shell
    generic map (
      G_RAM_ADDR_WIDTH => C_RAM_ADDR_WIDTH,
      G_DATA_WIDTH     => C_RAM_DATA_WIDTH
      )
    port map (
      CLOCK       => CLOCK0_50,
      RESET       => reset_50,

      INPUT_CHAR  => shell_input_char,
      OUTPUT_CHAR => shell_output_char,

      FILESYSTEM_REQ_VALID => filesystem_client_req_valid(t_filesystem_client'pos(filesystem_client_shell)),
      FILESYSTEM_REQ_DATA  => filesystem_client_req_data((t_filesystem_client'pos(filesystem_client_shell) + 1) * C_RAM_ADDR_WIDTH - 1 downto t_filesystem_client'pos(filesystem_client_shell) * C_RAM_ADDR_WIDTH),
      FILESYSTEM_RSP_VALID => filesystem_client_rsp_valid(t_filesystem_client'pos(filesystem_client_shell)),
      FILESYSTEM_RSP_DATA  => filesystem_client_rsp_data((t_filesystem_client'pos(filesystem_client_shell) + 1) * C_RAM_DATA_WIDTH - 1 downto t_filesystem_client'pos(filesystem_client_shell) * C_RAM_DATA_WIDTH),
      
      RAM_REQ_VALID => ram_client_req_valid(t_ram_client'pos(ram_client_shell)),
      RAM_REQ_READY => ram_client_req_ready(t_ram_client'pos(ram_client_shell)),
      RAM_REQ_WRITE => ram_client_req_write(t_ram_client'pos(ram_client_shell)),
      RAM_REQ_ADDR  => ram_client_req_addr((t_ram_client'pos(ram_client_shell) + 1) * C_RAM_ADDR_WIDTH - 1 downto t_ram_client'pos(ram_client_shell) * C_RAM_ADDR_WIDTH),
      RAM_REQ_WDATA => ram_client_req_wdata((t_ram_client'pos(ram_client_shell) + 1) * C_RAM_DATA_WIDTH - 1 downto t_ram_client'pos(ram_client_shell) * C_RAM_DATA_WIDTH),
      RAM_RSP_VALID => ram_client_rsp_valid(t_ram_client'pos(ram_client_shell)),
      RAM_RSP_READY => ram_client_rsp_ready(t_ram_client'pos(ram_client_shell)),
      RAM_RSP_RDATA => ram_client_rsp_rdata((t_ram_client'pos(ram_client_shell) + 1) * C_RAM_DATA_WIDTH - 1 downto t_ram_client'pos(ram_client_shell) * C_RAM_DATA_WIDTH),

      CPU_REQ_VALID => cpu_req_valid,
      CPU_REQ_DATA  => cpu_req_data,
      CPU_RSP_VALID => cpu_rsp_valid,
      CPU_RSP_DATA  => cpu_rsp_data,

      ASSEMBLER_REQ_VALID => assembler_req_valid,
      ASSEMBLER_REQ_DATA  => assembler_req_data,
      ASSEMBLER_RSP_VALID => assembler_rsp_valid,
      ASSEMBLER_RSP_DATA  => assembler_rsp_data,

      TEST_IMAGE  => test_image
      );

  assembler : entity work.assembler
    generic map (
      G_RAM_ADDR_WIDTH => C_RAM_ADDR_WIDTH,
      G_DATA_WIDTH     => C_RAM_DATA_WIDTH
      )
    port map (
      CLOCK  => CLOCK0_50,
      RESET  => reset_50,

      ASSEMBLER_REQ_VALID => assembler_req_valid,
      ASSEMBLER_REQ_DATA  => assembler_req_data,
      ASSEMBLER_RSP_VALID => assembler_rsp_valid,
      ASSEMBLER_RSP_DATA  => assembler_rsp_data,

      RAM_REQ_VALID => ram_client_req_valid(t_ram_client'pos(ram_client_assembler)),
      RAM_REQ_READY => ram_client_req_ready(t_ram_client'pos(ram_client_assembler)),
      RAM_REQ_WRITE => ram_client_req_write(t_ram_client'pos(ram_client_assembler)),
      RAM_REQ_ADDR  => ram_client_req_addr((t_ram_client'pos(ram_client_assembler) + 1) * C_RAM_ADDR_WIDTH - 1 downto t_ram_client'pos(ram_client_assembler) * C_RAM_ADDR_WIDTH),
      RAM_REQ_WDATA => ram_client_req_wdata((t_ram_client'pos(ram_client_assembler) + 1) * C_RAM_DATA_WIDTH - 1 downto t_ram_client'pos(ram_client_assembler) * C_RAM_DATA_WIDTH),
      RAM_RSP_VALID => ram_client_rsp_valid(t_ram_client'pos(ram_client_assembler)),
      RAM_RSP_READY => ram_client_rsp_ready(t_ram_client'pos(ram_client_assembler)),
      RAM_RSP_RDATA => ram_client_rsp_rdata((t_ram_client'pos(ram_client_assembler) + 1) * C_RAM_DATA_WIDTH - 1 downto t_ram_client'pos(ram_client_assembler) * C_RAM_DATA_WIDTH)
      );

  terminal : entity work.terminal
  port map (
    CLOCK       => CLOCK0_50,
    PIXEL_CLK   => pll_outclk,
    RESET_50    => reset_50,
    RESET_PIXEL => reset_pixel,
    HDMI_TX_HS  => terminal_hdmi_tx_hs,
    HDMI_TX_VS  => terminal_hdmi_tx_vs,
    HDMI_TX_D   => terminal_hdmi_tx_d,
    HDMI_TX_DE  => terminal_hdmi_tx_de,
    INPUT_CHAR  => terminal_input_char
    );

  keyboard : entity work.keyboard
    generic map (
      G_CLK_HZ         => C_CLOCK_HZ,
      G_BAUD           => C_UART_BAUD
      )
    port map (
      CLOCK        => CLOCK0_50,
      RESET        => reset_50,

      FPGA_UART_RX => FPGA_UART_RX,

      CHAR         => keyboard_output_char
      );
  
  u_hdmi_test : entity work.hdmi_test
    port map (
      PIXEL_CLK   => pll_outclk,
      RESET_PIXEL => reset_pixel,
      HDMI_TX_HS  => test_hdmi_tx_hs,
      HDMI_TX_VS  => test_hdmi_tx_vs,
      HDMI_TX_D   => test_hdmi_tx_d,
      HDMI_TX_DE  => test_hdmi_tx_de
      );
  
  u_i2c : entity work.hdmi_i2c
    generic map (
      G_CLOCK_HZ => C_CLOCK_HZ
      )
    port map (
      CLOCK      => CLOCK0_50,
      RESET      => RESET_50,
      I2C_SCL_I  => HDMI_I2C_SCL,
      I2C_SDA_I  => HDMI_I2C_SDA,
      I2C_SCL_OE => sel_hdmi_i2c_scl_oe,
      I2C_SDA_OE => sel_hdmi_i2c_sda_oe,
      READY      => hdmi_ready,
      ERROR      => hdmi_error
      );

  uart_terminal : entity work.uart_terminal
    generic map (
      G_CLK_HZ     => C_CLOCK_HZ,
      G_BAUD       => C_UART_BAUD
      )
    port map (
      CLOCK        => CLOCK0_50,
      RESET        => reset_50,

      FPGA_UART_TX => FPGA_UART_TX,

      CHAR         => terminal_input_char
      );

  sdcard : entity work.sdcard
    generic map (
      G_CLOCK_HZ        => C_CLOCK_HZ,
      G_SD_ADDR_WIDTH   => C_SDCARD_ADDR_WIDTH,
      G_DATA_WIDTH      => C_RAM_DATA_WIDTH
      )
    port map (
      CLOCK  => CLOCK0_50,
      RESET  => reset_50,
      SD_CLK => SD_CLK,
      SD_CMD => SD_CMD,
      SD_DATA0 => SD_DATA(0),
      SD_DATA3 => SD_DATA(3),

      SD_REQ_VALID => sd_req_valid,
      SD_REQ_READY => sd_req_ready,
      SD_REQ_WRITE => sd_req_write,
      SD_REQ_ADDR  => sd_req_addr,

      SD_TRANSFER_REQ_VALID => sd_transfer_req_valid,
      SD_TRANSFER_REQ_READY => sd_transfer_req_ready,
      SD_TRANSFER_REQ_WDATA => sd_transfer_req_wdata,
      SD_TRANSFER_RSP_VALID => sd_transfer_rsp_valid,
      SD_TRANSFER_RSP_READY => sd_transfer_rsp_ready,
      SD_TRANSFER_RSP_RDATA => sd_transfer_rsp_rdata,

      OUTPUT => sdcard_output
      );  

  filesystem_arbiter : entity work.filesystem_arbiter
    generic map (
      G_CLIENTS        => C_FILESYSTEM_CLIENT_COUNT,
      G_RAM_ADDR_WIDTH => C_RAM_ADDR_WIDTH,
      G_DATA_WIDTH     => C_RAM_DATA_WIDTH
      )
    port map (
      CLOCK => CLOCK0_50,
      RESET => reset_50,

      C_REQ_VALID => filesystem_client_req_valid,
      C_REQ_DATA  => filesystem_client_req_data,
      C_RSP_VALID => filesystem_client_rsp_valid,
      C_RSP_DATA  => filesystem_client_rsp_data,

      FILESYSTEM_REQ_VALID => filesystem_req_valid,
      FILESYSTEM_REQ_DATA  => filesystem_req_data,
      FILESYSTEM_RSP_VALID => filesystem_rsp_valid,
      FILESYSTEM_RSP_DATA  => filesystem_rsp_data
      );

  filesystem : entity work.filesystem
    generic map (
      G_RAM_ADDR_WIDTH => C_RAM_ADDR_WIDTH,
      G_SD_ADDR_WIDTH  => C_SDCARD_ADDR_WIDTH,
      G_DATA_WIDTH     => C_RAM_DATA_WIDTH
      )
    port map (
      CLOCK       => CLOCK0_50,
      RESET       => reset_50,
      
      FILESYSTEM_REQ_VALID => filesystem_req_valid,
      FILESYSTEM_REQ_DATA  => filesystem_req_data,
      FILESYSTEM_RSP_VALID => filesystem_rsp_valid,
      FILESYSTEM_RSP_DATA  => filesystem_rsp_data,
      
      RAM_REQ_VALID => ram_client_req_valid(t_ram_client'pos(ram_client_filesystem)),
      RAM_REQ_READY => ram_client_req_ready(t_ram_client'pos(ram_client_filesystem)), 
      RAM_REQ_WRITE => ram_client_req_write(t_ram_client'pos(ram_client_filesystem)),
      RAM_REQ_ADDR  => ram_client_req_addr((t_ram_client'pos(ram_client_filesystem) + 1) * C_RAM_ADDR_WIDTH - 1 downto t_ram_client'pos(ram_client_filesystem) * C_RAM_ADDR_WIDTH),
      RAM_REQ_WDATA => ram_client_req_wdata((t_ram_client'pos(ram_client_filesystem) + 1) * C_RAM_DATA_WIDTH - 1 downto t_ram_client'pos(ram_client_filesystem) * C_RAM_DATA_WIDTH),
      RAM_RSP_VALID => ram_client_rsp_valid(t_ram_client'pos(ram_client_filesystem)),
      RAM_RSP_READY => ram_client_rsp_ready(t_ram_client'pos(ram_client_filesystem)),
      RAM_RSP_RDATA => ram_client_rsp_rdata((t_ram_client'pos(ram_client_filesystem) + 1) * C_RAM_DATA_WIDTH - 1 downto t_ram_client'pos(ram_client_filesystem) * C_RAM_DATA_WIDTH),

      SD_REQ_VALID => sd_req_valid,
      SD_REQ_READY => sd_req_ready,
      SD_REQ_WRITE => sd_req_write,
      SD_REQ_ADDR  => sd_req_addr,

      SD_TRANSFER_REQ_VALID => sd_transfer_req_valid,
      SD_TRANSFER_REQ_READY => sd_transfer_req_ready,
      SD_TRANSFER_REQ_WDATA => sd_transfer_req_wdata,
      SD_TRANSFER_RSP_VALID => sd_transfer_rsp_valid,
      SD_TRANSFER_RSP_READY => sd_transfer_rsp_ready,
      SD_TRANSFER_RSP_RDATA => sd_transfer_rsp_rdata,
      
      RETURN_VALUE => sdcard_output
      );
  
  SD_DATA(1) <= 'Z';
  SD_DATA(2) <= 'Z';
  
  DDC_I2C_SCL <= 'Z';
  DDC_I2C_SDA <= 'Z';

  NET_TX_CLK  <= '0';
  NET_TX_DATA <= (others => '0');
  NET_TX_CTRL <= '0';
  NET_MDC     <= '0';
  NET_MDIO    <= 'Z';
  NET_RESET_n <= '0';

  GPIO_D <= (others => 'Z');
  TMD0_D <= (others => 'Z');
  TMD1_D <= (others => 'Z');

  DRAM_CLK   <= '0';
  DRAM_CKE   <= '0';
  DRAM_ADDR  <= (others => '0');
  DRAM_BA    <= (others => '0');
  DRAM_CS_n  <= '1';
  DRAM_WE_n  <= '1';
  DRAM_CAS_n <= '1';
  DRAM_RAS_n <= '1';
  DRAM_DQM   <= (others => '1');
  DRAM_DQ    <= (others => 'Z');

end architecture rtl;
