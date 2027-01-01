library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sdcard is
  generic (
    G_CLOCK_HZ       : positive;
    G_SD_ADDR_WIDTH  : positive;
    G_DATA_WIDTH     : positive
    );
  port (
    CLOCK      : in  std_logic;
    RESET      : in  std_logic;
    READY      : out std_logic;
    
    SD_CLK     : out std_logic := '0';
    SD_CMD     : out std_logic; -- MOSI
    SD_DATA0   : in  std_logic; -- MISO
    SD_DATA3   : out std_logic; -- CS

    SD_REQ_VALID  : in  std_logic;
    SD_REQ_READY  : out std_logic;
    SD_REQ_WRITE  : in  std_logic;
    SD_REQ_ADDR   : in  std_logic_vector(G_SD_ADDR_WIDTH - 1 downto 0);

    SD_TRANSFER_REQ_VALID : in  std_logic;
    SD_TRANSFER_REQ_READY : out std_logic;
    SD_TRANSFER_REQ_WDATA : in  std_logic_vector(G_DATA_WIDTH - 1 downto 0);
    SD_TRANSFER_RSP_VALID : out std_logic;
    SD_TRANSFER_RSP_READY : in  std_logic;
    SD_TRANSFER_RSP_RDATA : out std_logic_vector(G_DATA_WIDTH - 1 downto 0);

    OUTPUT     : out std_logic_vector(G_DATA_WIDTH - 1 downto 0)
    );
end entity sdcard;

architecture rtl of sdcard is
  constant C_SDCARD_INITIAL_HZ   : positive := 400_000;
  constant C_INITIAL_HALF_PERIOD : positive := (G_CLOCK_HZ + 2 * C_SDCARD_INITIAL_HZ - 1) / (2 * C_SDCARD_INITIAL_HZ);
  constant C_SDCARD_HZ           : positive := 25_000_000;
  constant C_HALF_PERIOD         : positive := (G_CLOCK_HZ + 2 * C_SDCARD_HZ - 1) / (2 * C_SDCARD_HZ);
  constant C_INITIAL_WAIT        : positive := G_CLOCK_HZ / 1000;
  constant C_INITIAL_CYCLES      : positive := 75;
  constant C_RESPONSE_TIMEOUT    : positive := G_CLOCK_HZ / 1000;
  constant C_BLOCK_SIZE          : positive := 8 * 512;

  constant C_SD_COMMAND_LENGTH : positive := 48;
  subtype command_t is std_logic_vector(0 to C_SD_COMMAND_LENGTH - 1);
  
  constant C_CMD0   : command_t := x"40_00_00_00_00_95";
  constant C_CMD8   : command_t := x"48_00_00_01_AA_87";
  constant C_CMD55  : command_t := x"77_00_00_00_00_01";
  constant C_ACMD41 : command_t := x"69_40_00_00_00_01";
  constant C_CMD58  : command_t := x"7A_00_00_00_00_01";

  constant C_R1_LENGTH : positive := 8;
  constant C_R3_LENGTH : positive := 40;
  
  constant C_CMD0_RESPONSE   : std_logic_vector(0 to C_R1_LENGTH - 1) := x"01";
  constant C_CMD8_RESPONSE   : std_logic_vector(0 to C_R3_LENGTH - 1) := x"01000001AA";
  constant C_CMD55_RESPONSE  : std_logic_vector(0 to C_R1_LENGTH - 1) := x"01";
  constant C_ACMD41_RESPONSE : std_logic_vector(0 to C_R1_LENGTH - 1) := x"00";
  constant C_CMD58_RESPONSE  : std_logic_vector(0 to C_R3_LENGTH - 1) := x"0040000000"; 

  constant C_CLEANUP_CYCLES  : positive := 10;
  
  type t_state is (
    initialization,
    reading,
    writing,
    idle
    );

  signal state : t_state := initialization;
  
  type t_initialization is (
    initial_wait,
    initial_clock_cycles,
    CMD0_send,
    CMD0_receive,
    CMD0_cleanup,
    CMD8_send,
    CMD8_receive,
    CMD8_cleanup,
    CMD55_send,
    CMD55_receive,
    CMD55_cleanup,
    ACMD41_send,
    ACMD41_receive,
    ACMD41_cleanup,
    CMD58_send,
    CMD58_receive,
    CMD58_cleanup
    );
  
  signal initialization_state : t_initialization := initial_wait;

  signal initial_wait_counter        : natural range 0 to C_INITIAL_WAIT        - 1 := 0;
  signal initial_half_period_counter : natural range 0 to C_INITIAL_HALF_PERIOD - 1 := 0; 
  signal initial_cycles_counter      : natural range 0 to C_INITIAL_CYCLES      - 1 := 0;
  signal response_timeout_counter    : natural range 0 to C_RESPONSE_TIMEOUT    - 1 := 0;

  signal half_period_counter : natural range 0 to C_HALF_PERIOD - 1 := 0; 

  signal command_bit_counter : natural range 0 to C_SD_COMMAND_LENGTH - 1 := 0;
  signal R1_bit_counter      : natural range 0 to C_R1_LENGTH         - 1 := 0;
  signal R3_bit_counter      : natural range 0 to C_R3_LENGTH         - 1 := 0;
  
  signal cleanup_cycles_counter : natural range 0 to C_CLEANUP_CYCLES - 1 := 0;
  
  signal CMD0_errored : boolean := false;
  signal CMD8_errored : boolean := false;
  signal CMD55_errored : boolean := false;
  signal ACMD41_errored : boolean := false;
  signal CMD58_errored : boolean := false;
  
  type t_reading is (
    CMD17_send,
    CMD17_receive_response,
    CMD17_receive_data_token,
    CMD17_receive_data,
    CMD17_receive_CRC,
    CMD17_cleanup,
    sending_request,
    sending_response
    );

  signal reading_state : t_reading := CMD17_send;

  constant C_CMD17 : command_t := x"51_00_00_00_00_01";
  constant C_CMD17_RESPONSE : std_logic_vector(0 to C_R1_LENGTH - 1) := x"00";
  constant C_DATA_TOKEN_SIZE : positive := 8;
  constant C_CRC_SIZE : positive := 16;
  signal CMD17_errored : boolean := false;

  constant C_TRANSFER_SIZE : positive := C_BLOCK_SIZE / G_DATA_WIDTH;
  signal transfer_counter : natural range 0 to C_TRANSFER_SIZE - 1 := 0;
  signal data_bit_counter : natural range 0 to G_DATA_WIDTH - 1 := 0;

  type t_block_buffer is array (0 to C_TRANSFER_SIZE - 1) of std_logic_vector(G_DATA_WIDTH - 1 downto 0);
  signal block_buffer : t_block_buffer;
  signal block_word   : std_logic_vector(G_DATA_WIDTH - 1 downto 0) := (others => '0');

  attribute ramstyle : string;
  attribute ramstyle of block_buffer : signal is "M20K";

  signal reading_address            : std_logic_vector(G_SD_ADDR_WIDTH - 1 downto 0) := (others => '0');
  signal reading_data_token_counter : natural range 0 to C_DATA_TOKEN_SIZE - 1 := 0;
  signal reading_CRC_counter        : natural range 0 to C_CRC_SIZE := 0;
  signal reading_word               : std_logic_vector(G_DATA_WIDTH - 1 downto 0) := (others => '0');

  type t_writing is (
    receiving_request,
    receiving_response,
    CMD24_send,
    CMD24_receive_response,
    CMD24_send_data_token,
    CMD24_send_data,
    CMD24_send_CRC,
    CMD24_receive_data_response,
    CMD24_wait,
    CMD24_cleanup
    );

  signal writing_state : t_writing := receiving_request;

  constant C_CMD24 : command_t := x"58_00_00_00_00_01";
  constant C_CMD24_RESPONSE : std_logic_vector(0 to C_R1_LENGTH - 1) := x"00";
  constant C_DATA_TOKEN : std_logic_vector(0 to C_DATA_TOKEN_SIZE - 1) := x"FE";
  constant C_DATA_RESPONSE_CAPTURE_SIZE : positive := 16;
  constant C_DATA_RESPONSE_TOKEN_LENGTH : positive := 5;
  constant C_DATA_RESPONSE_ACCEPTED : std_logic_vector(0 to C_DATA_RESPONSE_TOKEN_LENGTH - 1) := "00101";
  constant C_DATA_RESPONSE_CRC_ERROR : std_logic_vector(0 to C_DATA_RESPONSE_TOKEN_LENGTH - 1) := "01011";
  constant C_DATA_RESPONSE_WRITE_ERROR : std_logic_vector(0 to C_DATA_RESPONSE_TOKEN_LENGTH - 1) := "01101";
  signal CMD24_errored : boolean := false;

  signal writing_address : std_logic_vector(G_SD_ADDR_WIDTH - 1 downto 0) := (others => '0');
  signal writing_data_token_counter : natural range 0 to C_DATA_TOKEN_SIZE - 1 := 0;
  signal writing_CRC_counter        : natural range 0 to C_CRC_SIZE - 1 := 0;
  signal data_response_bits : std_logic_vector(0 to C_DATA_RESPONSE_CAPTURE_SIZE - 1) := (others => '0');

  signal data_response_counter : natural range 0 to C_DATA_RESPONSE_CAPTURE_SIZE - 1 := 0;
  
begin

  process (CLOCK, RESET)
    variable v_response_bits : std_logic_vector(0 to C_DATA_RESPONSE_CAPTURE_SIZE - 1);
    variable v_response_start : integer range -1 to C_DATA_RESPONSE_CAPTURE_SIZE - C_DATA_RESPONSE_TOKEN_LENGTH;
    variable v_response_accepted : boolean;
  begin
    if RESET then
      SD_CLK <= '0';
      SD_CMD <= '1';
      SD_DATA3 <= '1';
      READY <= '0';
      OUTPUT <= (others => '0');
      
      SD_REQ_READY <= '0';
      SD_TRANSFER_REQ_READY <= '0';
      SD_TRANSFER_RSP_VALID <= '0';
      
      state <= initialization;
      initialization_state <= initial_wait;

      initial_wait_counter <= 0;
      initial_half_period_counter <= 0;
      initial_cycles_counter <= 0;
      response_timeout_counter <= 0;

      command_bit_counter <= 0;
      R1_bit_counter      <= 0;
      R3_bit_counter      <= 0;
      CMD0_errored        <= false;
      CMD8_errored        <= false;
      CMD55_errored       <= false;
      ACMD41_errored      <= false;
      CMD58_errored       <= false;      
      cleanup_cycles_counter <= 0;

      reading_state <= CMD17_send;
      CMD17_errored <= false;
      reading_data_token_counter <= 0;
      reading_CRC_counter <= 0;
      reading_address <= (others => '0');
      transfer_counter <= 0;
      data_bit_counter <= 0;
      
      writing_state <= receiving_request;
      CMD24_errored <= false;
      writing_data_token_counter <= 0;
      writing_CRC_counter <= 0;
      data_response_counter <= 0;
      writing_address <= (others => '0');
      data_response_bits <= (others => '0');
    elsif rising_edge(CLOCK) then
      block_word <= block_buffer(transfer_counter);
      if state = initialization and initialization_state = initial_wait then
        READY <= '0';
        SD_CLK <= '0';
        if initial_wait_counter = C_INITIAL_WAIT - 1 then
          initial_wait_counter <= 0;
          initialization_state <= initial_clock_cycles;
        else
          initial_wait_counter <= initial_wait_counter + 1;
        end if;
      elsif state = initialization then
        if initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
          initial_half_period_counter <= 0;
          SD_CLK <= not SD_CLK;
        else
          initial_half_period_counter <= initial_half_period_counter + 1;
        end if;
      else
        if half_period_counter = C_HALF_PERIOD - 1 then
          half_period_counter <= 0;
          SD_CLK <= not SD_CLK;
        else
          half_period_counter <= half_period_counter + 1;
        end if;          
      end if;
      
      case state is
        when initialization =>
          case initialization_state is
            when initial_wait =>
              SD_CMD <= '1';
              SD_DATA3 <= '1';                

              command_bit_counter <= 0;
              R1_bit_counter      <= 0;
              R3_bit_counter      <= 0;
              CMD0_errored        <= false;
              CMD8_errored        <= false;
              CMD55_errored       <= false;
              ACMD41_errored      <= false;
              CMD58_errored       <= false;      
              cleanup_cycles_counter <= 0; 
            when initial_clock_cycles =>
              SD_CMD <= '1';
              SD_DATA3 <= '1';
              
              if initial_cycles_counter = C_INITIAL_CYCLES - 1 then
                initial_cycles_counter <= 0;
                initialization_state <= CMD0_send;
              elsif SD_CLK = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                initial_cycles_counter <= initial_cycles_counter + 1;
              end if;

            -- CMD0
            when CMD0_send =>
              if SD_CLK = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= C_CMD0(command_bit_counter);                  
                if command_bit_counter = C_SD_COMMAND_LENGTH - 1 then
                  command_bit_counter <= 0;
                  initialization_state <= CMD0_receive;
                else
                  command_bit_counter <= command_bit_counter + 1;
                end if;
              end if;
            when CMD0_receive =>
              if SD_CLK = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= '1';
              end if;
              if SD_CLK = '1' and initial_half_period_counter = 0 then                  
                case R1_bit_counter is
                  when 0 => 
                    if SD_DATA0 = C_CMD0_RESPONSE(R1_bit_counter) then
                      R1_bit_counter <= R1_bit_counter + 1;
                    end if;
                  when C_R1_LENGTH - 1 =>
                    R1_bit_counter <= 0;
                    if SD_DATA0 /= C_CMD0_RESPONSE(R1_bit_counter) or CMD0_errored then
                      initialization_state <= initial_wait;
                    else
                      initialization_state <= CMD0_cleanup;
                    end if;
                  when others =>
                    R1_bit_counter <= R1_bit_counter + 1;
                    if SD_DATA0 /= C_CMD0_RESPONSE(R1_bit_counter) then
                      CMD0_errored <= true;
                    end if;
                end case;
              end if;
            when CMD0_cleanup =>
              if SD_CLK = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                SD_DATA3 <= '1';
                SD_CMD <= '1';

                if cleanup_cycles_counter = C_CLEANUP_CYCLES - 1 then
                  cleanup_cycles_counter <= 0;
                  initialization_state <= CMD8_send;
                else
                  cleanup_cycles_counter <= cleanup_cycles_counter + 1;
                end if;
              end if;

            -- CMD8
            when CMD8_send =>
              if SD_CLK = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= C_CMD8(command_bit_counter);                  
                if command_bit_counter = C_SD_COMMAND_LENGTH - 1 then
                  command_bit_counter <= 0;
                  initialization_state <= CMD8_receive;
                else
                  command_bit_counter <= command_bit_counter + 1;
                end if;
              end if;
            when CMD8_receive =>
              if SD_CLK = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= '1';
              end if;
              if SD_CLK = '1' and initial_half_period_counter = 0 then                  
                case R3_bit_counter is
                  when 0 => 
                    if SD_DATA0 = C_CMD8_RESPONSE(R3_bit_counter) then
                      R3_bit_counter <= R3_bit_counter + 1;
                    end if;
                  when C_R3_LENGTH - 1 =>
                    R3_bit_counter <= 0;
                    if SD_DATA0 /= C_CMD8_RESPONSE(R3_bit_counter) or CMD8_errored then
                      initialization_state <= initial_wait;
                    else
                      initialization_state <= CMD8_cleanup;
                    end if;
                  when others =>
                    R3_bit_counter <= R3_bit_counter + 1;
                    if SD_DATA0 /= C_CMD8_RESPONSE(R3_bit_counter) then
                      CMD8_errored <= true;
                    end if;
                end case;
              end if;
            when CMD8_cleanup =>
              if SD_CLK = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                SD_DATA3 <= '1';
                SD_CMD <= '1';

                if cleanup_cycles_counter = C_CLEANUP_CYCLES - 1 then
                  cleanup_cycles_counter <= 0;
                  initialization_state <= CMD55_send;
                else
                  cleanup_cycles_counter <= cleanup_cycles_counter + 1;
                end if;
              end if;

            -- CMD55
            when CMD55_send =>
              if SD_CLK = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= C_CMD55(command_bit_counter);                  
                if command_bit_counter = C_SD_COMMAND_LENGTH - 1 then
                  command_bit_counter <= 0;
                  initialization_state <= CMD55_receive;
                else
                  command_bit_counter <= command_bit_counter + 1;
                end if;
              end if;
            when CMD55_receive =>
              if SD_CLK = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= '1';
              end if;
              if SD_CLK = '1' and initial_half_period_counter = 0 then                  
                case R1_bit_counter is
                  when 0 => 
                    if SD_DATA0 = C_CMD55_RESPONSE(R1_bit_counter) then
                      R1_bit_counter <= R1_bit_counter + 1;
                    end if;
                  when C_R1_LENGTH - 1 =>
                    R1_bit_counter <= 0;
                    if SD_DATA0 /= C_CMD55_RESPONSE(R1_bit_counter) or CMD55_errored then
                      initialization_state <= initial_wait;
                    else
                      initialization_state <= CMD55_cleanup;
                    end if;
                  when others =>
                    R1_bit_counter <= R1_bit_counter + 1;
                    if SD_DATA0 /= C_CMD55_RESPONSE(R1_bit_counter) then
                      CMD55_errored <= true;
                    end if;
                end case;
              end if;
            when CMD55_cleanup =>
              if SD_CLK = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                SD_DATA3 <= '1';
                SD_CMD <= '1';

                if cleanup_cycles_counter = C_CLEANUP_CYCLES - 1 then
                  cleanup_cycles_counter <= 0;
                  initialization_state <= ACMD41_send;
                else
                  cleanup_cycles_counter <= cleanup_cycles_counter + 1;
                end if;
              end if;

            -- ACMD41
            when ACMD41_send =>
              if SD_CLK = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= C_ACMD41(command_bit_counter);                  
                if command_bit_counter = C_SD_COMMAND_LENGTH - 1 then
                  command_bit_counter <= 0;
                  initialization_state <= ACMD41_receive;
                else
                  command_bit_counter <= command_bit_counter + 1;
                end if;
              end if;
            when ACMD41_receive =>
              if SD_CLK = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= '1';
              end if;
              if SD_CLK = '1' and initial_half_period_counter = 0 then                  
                case R1_bit_counter is
                  when 0 => 
                    if SD_DATA0 = C_ACMD41_RESPONSE(R1_bit_counter) then
                      R1_bit_counter <= R1_bit_counter + 1;
                    end if;
                  when C_R1_LENGTH - 1 =>
                    R1_bit_counter <= 0;
                    if SD_DATA0 /= C_ACMD41_RESPONSE(R1_bit_counter) or ACMD41_errored then
                      initialization_state <= CMD55_send;
                      ACMD41_errored <= false;
                    else
                      initialization_state <= ACMD41_cleanup;
                    end if;
                  when others =>
                    R1_bit_counter <= R1_bit_counter + 1;
                    if SD_DATA0 /= C_ACMD41_RESPONSE(R1_bit_counter) then
                      ACMD41_errored <= true;
                    end if;
                end case;
              end if;
            when ACMD41_cleanup =>
              if SD_CLK = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                SD_DATA3 <= '1';
                SD_CMD <= '1';

                if cleanup_cycles_counter = C_CLEANUP_CYCLES - 1 then
                  cleanup_cycles_counter <= 0;
                  initialization_state <= CMD58_send;
                else
                  cleanup_cycles_counter <= cleanup_cycles_counter + 1;
                end if;
              end if;

            -- CMD58
            when CMD58_send =>       
              if SD_CLK = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= C_CMD58(command_bit_counter);                  
                if command_bit_counter = C_SD_COMMAND_LENGTH - 1 then
                  command_bit_counter <= 0;
                  initialization_state <= CMD58_receive;
                else
                  command_bit_counter <= command_bit_counter + 1;
                end if;
              end if;
            when CMD58_receive =>
              if SD_CLK = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= '1';
              end if;
              if SD_CLK = '1' and initial_half_period_counter = 0 then                  
                case R3_bit_counter is
                  when 0 => 
                    if SD_DATA0 = C_CMD58_RESPONSE(R3_bit_counter) then
                      R3_bit_counter <= R3_bit_counter + 1;
                    end if;
                  when C_R3_LENGTH - 1 =>
                    R3_bit_counter <= 0;
                    initialization_state <= initial_wait
                                            when CMD58_errored
                                            else CMD58_cleanup;
                  when 1 | 2 | 3 | 4 | 5 | 6 | 7 | 9 =>
                    R3_bit_counter <= R3_bit_counter + 1;
                    if SD_DATA0 /= C_CMD58_RESPONSE(R3_bit_counter) then
                      CMD58_errored <= true;
                    end if;
                  when others =>
                    R3_bit_counter <= R3_bit_counter + 1;
                end case;
              end if;
            when CMD58_cleanup =>
              if SD_CLK = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                SD_DATA3 <= '1';
                SD_CMD <= '1';

                if cleanup_cycles_counter = C_CLEANUP_CYCLES - 1 then
                  cleanup_cycles_counter <= 0;
                  initialization_state <= initial_clock_cycles;
                  state <= idle;
                else
                  cleanup_cycles_counter <= cleanup_cycles_counter + 1;
                end if;
              end if;
            when others =>  
          end case;

          case initialization_state is
            when CMD0_receive | CMD8_receive | CMD55_receive | ACMD41_receive | CMD58_receive =>
              if response_timeout_counter = C_RESPONSE_TIMEOUT - 1 then
                response_timeout_counter <= 0;
                initialization_state <= initial_wait;
              else
                response_timeout_counter <= response_timeout_counter + 1;
              end if;
            when others =>
              response_timeout_counter <= 0;
          end case;

        when idle =>
          READY <= '1';
          SD_CMD <= '1';
          SD_DATA3 <= '1';
          SD_REQ_READY <= '0';
          if SD_REQ_VALID then
            OUTPUT <= (others => '0');
            SD_REQ_READY <= '1';
            if SD_REQ_WRITE then
              state <= writing;
              writing_address <= SD_REQ_ADDR;
            else
              state <= reading;
              reading_address <= SD_REQ_ADDR;
            end if;
          end if;
          
        when reading =>
          SD_REQ_READY <= '0';
          case reading_state is
            when CMD17_send =>
              CMD17_errored <= false;
              if SD_CLK = '1' and half_period_counter = C_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= reading_address(G_SD_ADDR_WIDTH - 1 - (command_bit_counter - 8))
                          when command_bit_counter >= 8 and command_bit_counter < C_SD_COMMAND_LENGTH - 8
                          else C_CMD17(command_bit_counter);
                if command_bit_counter = C_SD_COMMAND_LENGTH - 1 then
                  command_bit_counter <= 0;
                  reading_state <= CMD17_receive_response;
                else
                  command_bit_counter <= command_bit_counter + 1;
                end if;
              end if;
            when CMD17_receive_response =>
              if SD_CLK = '1' and half_period_counter = C_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= '1';
              end if;
              if SD_CLK = '1' and half_period_counter = 0 then
                case R1_bit_counter is
                  when 0 =>
                    if SD_DATA0 = C_CMD17_RESPONSE(R1_bit_counter) then
                      R1_bit_counter <= R1_bit_counter + 1;
                    end if;
                  when C_R1_LENGTH - 1 =>
                    R1_bit_counter <= 0;
                    if SD_DATA0 /= C_CMD17_RESPONSE(R1_bit_counter) or CMD17_errored then
                      reading_state <= CMD17_send;
                      state <= idle;
                      CMD17_errored <= true;
                    else
                      reading_state <= CMD17_receive_data_token;
                    end if;
                  when others =>
                    R1_bit_counter <= R1_bit_counter + 1;
                    if SD_DATA0 /= C_CMD17_RESPONSE(R1_bit_counter) then
                      CMD17_errored <= true;
                    end if;
                end case;
              end if;
            when CMD17_receive_data_token =>
              if SD_CLK = '1' and half_period_counter = C_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= '1';
              end if;
              if SD_CLK = '1' and half_period_counter = 0 then
                if SD_DATA0 then
                  if reading_data_token_counter < C_DATA_TOKEN_SIZE - 1 then
                    reading_data_token_counter <= reading_data_token_counter + 1;                      
                  end if;
                else
                  reading_data_token_counter <= 0;
                  if reading_data_token_counter = C_DATA_TOKEN_SIZE - 1 then
                    reading_state <= CMD17_receive_data;
                  end if;
                end if;
              end if;
            when CMD17_receive_data =>
              if SD_CLK = '1' and half_period_counter = C_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= '1';
              end if;
              if SD_CLK = '1' and half_period_counter = 0 then
                reading_word <= reading_word(G_DATA_WIDTH - 2 downto 0) & SD_DATA0;
                if data_bit_counter /= G_DATA_WIDTH - 1 then
                  data_bit_counter <= data_bit_counter + 1;
                else
                  data_bit_counter <= 0;
                  block_buffer(transfer_counter) <= reading_word(G_DATA_WIDTH - 2 downto 0) & SD_DATA0;
                  if transfer_counter /= C_TRANSFER_SIZE - 1 then
                    transfer_counter <= transfer_counter + 1;
                  else
                    transfer_counter <= 0;
                    reading_state <= CMD17_receive_CRC;
                  end if;
                end if;
              end if;                
            when CMD17_receive_CRC =>
              if SD_CLK = '1' and half_period_counter = C_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= '1';
              end if;
              if SD_CLK = '1' and half_period_counter = 0 then
                if reading_CRC_counter = C_CRC_SIZE - 1 then
                  reading_CRC_counter <= 0;
                  reading_state <= CMD17_cleanup;
                else
                  reading_CRC_counter <= reading_CRC_counter + 1;
                end if;
              end if;
            when CMD17_cleanup =>
              if SD_CLK = '1' and half_period_counter = C_HALF_PERIOD - 1 then
                SD_DATA3 <= '1';
                SD_CMD <= '1';

                if cleanup_cycles_counter = C_CLEANUP_CYCLES - 1 then
                  cleanup_cycles_counter <= 0;
                  reading_state <= sending_request;
                else
                  cleanup_cycles_counter <= cleanup_cycles_counter + 1;
                end if;
              end if;
            when sending_request =>
              if SD_TRANSFER_REQ_VALID then
                SD_TRANSFER_REQ_READY <= '1';
                reading_state <= sending_response;
                SD_TRANSFER_RSP_VALID <= '1';
              end if;
            when sending_response =>
              if SD_TRANSFER_RSP_READY then
                SD_TRANSFER_REQ_READY <= '0';
                SD_TRANSFER_RSP_VALID <= '0';
                if transfer_counter /= C_TRANSFER_SIZE - 1 then
                  transfer_counter <= transfer_counter + 1;
                  reading_state <= sending_request;
                else
                  transfer_counter <= 0;
                  OUTPUT <= x"00000001";
                  state <= idle;
                  reading_state <= CMD17_send;
                end if;
              end if;
          end case;

        when writing =>
          SD_REQ_READY <= '0';
          case writing_state is
            when receiving_request =>
              if SD_TRANSFER_REQ_VALID then
                SD_TRANSFER_REQ_READY <= '1';
                writing_state <= receiving_response;
                SD_TRANSFER_RSP_VALID <= '1';
                block_buffer(transfer_counter) <= SD_TRANSFER_REQ_WDATA;
              end if;
            when receiving_response =>
              if SD_TRANSFER_RSP_READY then
                SD_TRANSFER_REQ_READY <= '0';
                SD_TRANSFER_RSP_VALID <= '0';
                if transfer_counter /= C_TRANSFER_SIZE - 1 then
                  transfer_counter <= transfer_counter + 1;
                  writing_state <= receiving_request;
                else
                  transfer_counter <= 0;
                  writing_state <= CMD24_send;
                end if;
              end if;
            when CMD24_send =>
              CMD24_errored <= false;
              if SD_CLK = '1' and half_period_counter = C_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= writing_address(G_SD_ADDR_WIDTH - 1 - (command_bit_counter - 8))
                          when command_bit_counter >= 8 and command_bit_counter < C_SD_COMMAND_LENGTH - 8
                          else C_CMD24(command_bit_counter);
                if command_bit_counter = C_SD_COMMAND_LENGTH - 1 then
                  command_bit_counter <= 0;
                  writing_state <= CMD24_receive_response;
                else
                  command_bit_counter <= command_bit_counter + 1;
                end if;
              end if;
            when CMD24_receive_response =>
              if SD_CLK = '1' and half_period_counter = C_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= '1';
              end if;
              if SD_CLK = '1' and half_period_counter = 0 then                  
                case R1_bit_counter is
                  when 0 => 
                    if SD_DATA0 = C_CMD24_RESPONSE(R1_bit_counter) then
                      R1_bit_counter <= R1_bit_counter + 1;
                    end if;
                  when C_R1_LENGTH - 1 =>
                    R1_bit_counter <= 0;
                    if SD_DATA0 /= C_CMD24_RESPONSE(R1_bit_counter) or CMD24_errored then
                      writing_state <= receiving_request;
                      state <= idle;
                      CMD24_errored <= true;
                    else
                      writing_state <= CMD24_send_data_token;
                      -- With a half period of 1 cycle SD_CMD already gets the first bit of the token here.
                      writing_data_token_counter <= 1 when C_HALF_PERIOD = 1 else 0;
                    end if;
                  when others =>
                    R1_bit_counter <= R1_bit_counter + 1;
                    if SD_DATA0 /= C_CMD24_RESPONSE(R1_bit_counter) then
                      CMD24_errored <= true;
                    end if;
                end case;
              end if;
            when CMD24_send_data_token =>
              if SD_CLK = '1' and half_period_counter = C_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= C_DATA_TOKEN(writing_data_token_counter);                  
                if writing_data_token_counter = C_DATA_TOKEN_SIZE - 1 then
                  writing_data_token_counter <= 0;
                  writing_state <= CMD24_send_data;
                else
                  writing_data_token_counter <= writing_data_token_counter + 1;
                end if;
              end if;
            when CMD24_send_data =>
              if SD_CLK = '1' and half_period_counter = C_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= block_word(G_DATA_WIDTH - 1 - data_bit_counter);
                if data_bit_counter /= G_DATA_WIDTH - 1 then
                  data_bit_counter <= data_bit_counter + 1;
                else
                  data_bit_counter <= 0;
                  if transfer_counter /= C_TRANSFER_SIZE - 1 then
                    transfer_counter <= transfer_counter + 1;
                  else
                    transfer_counter <= 0;
                    writing_state <= CMD24_send_CRC;
                  end if;
                end if;
              end if;
            when CMD24_send_CRC =>
              if SD_CLK = '1' and half_period_counter = C_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= '1';
                if writing_CRC_counter = C_CRC_SIZE - 1 then
                  writing_CRC_counter <= 0;
                  data_response_counter <= 0;
                  writing_state <= CMD24_receive_data_response;
                else
                  writing_CRC_counter <= writing_CRC_counter + 1;
                end if;
              end if;                
            when CMD24_receive_data_response =>
              if SD_CLK = '1' and half_period_counter = C_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= '1';
              end if;
              if SD_CLK = '1' and half_period_counter = 0 then
                data_response_bits(data_response_counter) <= SD_DATA0;
                if data_response_counter = C_DATA_RESPONSE_CAPTURE_SIZE - 1 then
                  v_response_bits := data_response_bits;
                  v_response_bits(data_response_counter) := SD_DATA0;
                  v_response_start := -1;
                  v_response_accepted := false;
                  for i in 0 to C_DATA_RESPONSE_CAPTURE_SIZE - C_DATA_RESPONSE_TOKEN_LENGTH loop
                    if v_response_start = -1 then
                      if v_response_bits(i to i + C_DATA_RESPONSE_TOKEN_LENGTH - 1) = C_DATA_RESPONSE_ACCEPTED then
                        v_response_start := i;
                        v_response_accepted := true;
                      elsif v_response_bits(i to i + C_DATA_RESPONSE_TOKEN_LENGTH - 1) = C_DATA_RESPONSE_CRC_ERROR or
                        v_response_bits(i to i + C_DATA_RESPONSE_TOKEN_LENGTH - 1) = C_DATA_RESPONSE_WRITE_ERROR then
                        v_response_start := i;
                      end if;
                    end if;
                  end loop;

                  data_response_counter <= 0;
                  if not v_response_accepted or CMD24_errored then
                    writing_state <= receiving_request;
                    state <= idle;
                    CMD24_errored <= true;
                  else
                    writing_state <= CMD24_wait;
                  end if;
                else
                  data_response_counter <= data_response_counter + 1;
                end if;
              end if;
            when CMD24_wait =>
              if SD_CLK = '1' and half_period_counter = C_HALF_PERIOD - 1 then
                SD_DATA3 <= '0';
                SD_CMD <= '1';
              end if;
              if SD_CLK = '1' and half_period_counter = 0 then
                if SD_DATA0 then
                  writing_state <= CMD24_cleanup;
                end if;
              end if;
            when CMD24_cleanup =>
              if SD_CLK = '1' and half_period_counter = C_HALF_PERIOD - 1 then
                SD_DATA3 <= '1';
                SD_CMD <= '1';

                if cleanup_cycles_counter = C_CLEANUP_CYCLES - 1 then
                  cleanup_cycles_counter <= 0;
                  writing_state <= receiving_request;
                  state <= idle;
                  OUTPUT <= x"00000002";
                else
                  cleanup_cycles_counter <= cleanup_cycles_counter + 1;
                end if;
              end if;
          end case;
          
        when others =>
      end case;

    end if;
  end process;

  SD_TRANSFER_RSP_RDATA <= block_word;
end architecture rtl;
