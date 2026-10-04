library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sdcard is
  generic (
    G_CLOCK_HZ : positive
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
  constant C_SDCARD_INITIAL_HZ   : positive := 250_000;
  constant C_INITIAL_HALF_PERIOD : positive := G_CLOCK_HZ / C_SDCARD_INITIAL_HZ / 2;
  constant C_INITIAL_WAIT        : positive := G_CLOCK_HZ / 5000;
  constant C_INITIAL_CYCLES      : positive := 100;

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

  subtype char_t is std_logic_vector(7 downto 0);
  
  constant C_CLEANUP_CYCLES  : positive := 10;
  
  constant C_ERROR_MESSAGE_LENGTH : positive := 50;
  
  type error_message_t is array (0 to C_ERROR_MESSAGE_LENGTH - 1) of char_t;

  -- "SD card initialization error: CMD0 response: "
  constant C_CMD0_ERROR_MESSAGE : error_message_t := (x"53", x"44", x"20", x"63", x"61", x"72", x"64", x"20", x"69", x"6E", x"69", x"74", x"69", x"61", x"6C", x"69", x"7A", x"61", x"74", x"69", x"6F", x"6E", x"20", x"65", x"72", x"72", x"6F", x"72", x"3A", x"20", x"43", x"4D", x"44", x"30", x"20", x"72", x"65", x"73", x"70", x"6F", x"6E", x"73", x"65", x"3A", x"20", x"00", x"00", x"00", x"0D", x"00");

  -- "SD card initialization error: CMD8 response: "
  constant C_CMD8_ERROR_MESSAGE : error_message_t := (x"53", x"44", x"20", x"63", x"61", x"72", x"64", x"20", x"69", x"6E", x"69", x"74", x"69", x"61", x"6C", x"69", x"7A", x"61", x"74", x"69", x"6F", x"6E", x"20", x"65", x"72", x"72", x"6F", x"72", x"3A", x"20", x"43", x"4D", x"44", x"38", x"20", x"72", x"65", x"73", x"70", x"6F", x"6E", x"73", x"65", x"3A", x"20", x"00", x"00", x"00", x"0D", x"00");

  -- "SD card initialization error: CMD55 response: "
  constant C_CMD55_ERROR_MESSAGE : error_message_t := (x"53", x"44", x"20", x"63", x"61", x"72", x"64", x"20", x"69", x"6E", x"69", x"74", x"69", x"61", x"6C", x"69", x"7A", x"61", x"74", x"69", x"6F", x"6E", x"20", x"65", x"72", x"72", x"6F", x"72", x"3A", x"20", x"43", x"4D", x"44", x"35", x"35", x"20", x"72", x"65", x"73", x"70", x"6F", x"6E", x"73", x"65", x"3A", x"20", x"00", x"00", x"0D", x"00");

  -- "SD card initialization error: ACMD41 response: "
  constant C_ACMD41_ERROR_MESSAGE : error_message_t := (x"53", x"44", x"20", x"63", x"61", x"72", x"64", x"20", x"69", x"6E", x"69", x"74", x"69", x"61", x"6C", x"69", x"7A", x"61", x"74", x"69", x"6F", x"6E", x"20", x"65", x"72", x"72", x"6F", x"72", x"3A", x"20", x"41", x"43", x"4D", x"44", x"34", x"31", x"20", x"72", x"65", x"73", x"70", x"6F", x"6E", x"73", x"65", x"3A", x"20", x"00", x"0D", x"00");

  -- "SD card initialization error: CMD58 response: "
  constant C_CMD58_ERROR_MESSAGE : error_message_t := (x"53", x"44", x"20", x"63", x"61", x"72", x"64", x"20", x"69", x"6E", x"69", x"74", x"69", x"61", x"6C", x"69", x"7A", x"61", x"74", x"69", x"6F", x"6E", x"20", x"65", x"72", x"72", x"6F", x"72", x"3A", x"20", x"43", x"4D", x"44", x"35", x"38", x"20", x"72", x"65", x"73", x"70", x"6F", x"6E", x"73", x"65", x"3A", x"20", x"00", x"00", x"0D", x"00");
  
  constant C_SUCCESS_MESSAGE_LENGTH : positive := 10;
  
  type success_message_t is array (0 to C_SUCCESS_MESSAGE_LENGTH - 1) of char_t;
  -- "Success"
  constant C_SUCCESS_MESSAGE : success_message_t := (x"53", x"75", x"63", x"63", x"65", x"73", x"73", x"0D", x"00", x"00");

  signal sd_clk_i : std_logic := '0';
  
  type t_state is (
    initialization,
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

  signal command_bit_counter : natural range 0 to C_SD_COMMAND_LENGTH - 1 := 0;
  signal R1_bit_counter      : natural range 0 to C_R1_LENGTH         - 1 := 0;
  signal R3_bit_counter      : natural range 0 to C_R3_LENGTH         - 1 := 0;
  
  signal cleanup_cycles_counter : natural range 0 to C_CLEANUP_CYCLES - 1 := 0;
  
  signal R1_received : std_logic_vector(0 to C_R1_LENGTH - 1) := (others => '0');
  signal R3_received : std_logic_vector(0 to C_R3_LENGTH - 1) := (others => '0');
  signal CMD0_errored : boolean := false;
  signal CMD8_errored : boolean := false;
  signal CMD55_errored : boolean := false;
  signal ACMD41_errored : boolean := false;
  signal CMD58_errored : boolean := false;
  
  signal error_printer_counter : natural range 0 to C_ERROR_MESSAGE_LENGTH := 0;
  signal success_printer_counter : natural range 0 to C_SUCCESS_MESSAGE_LENGTH := 0;
  signal R1_printer_counter : natural range 0 to C_R1_LENGTH / 4 := 0;
  signal R3_printer_counter : natural range 0 to C_R3_LENGTH / 4 := 0;
  signal message_printed_out : boolean := false;
  
begin

  SD_CLK <= sd_clk_i;
  
  process (CLOCK, RESET)
  begin
    if RESET = '1' then
      sd_clk_i <= '0';
      SD_CMD <= '1';
      SD_DATA3 <= '1';
      CHAR <= (others => '0');

      state <= initialization;
      initialization_state <= initial_wait;

      initial_wait_counter <= 0;
      initial_half_period_counter <= 0;
      initial_cycles_counter <= 0;

      command_bit_counter <= 0;
      R1_bit_counter      <= 0;
      R1_received         <= (others => '0');
      R3_bit_counter      <= 0;
      R3_received         <= (others => '0');
      CMD0_errored        <= false;
      CMD8_errored        <= false;
      CMD55_errored       <= false;
      ACMD41_errored      <= false;
      CMD58_errored       <= false;      
      error_printer_counter <= 0;
      success_printer_counter <= 0;
      cleanup_cycles_counter <= 0;
      R1_printer_counter <= 0;
      R3_printer_counter <= 0;
      message_printed_out <= false;
    elsif rising_edge(CLOCK) then
      if ENABLE = '0' then
        sd_clk_i <= '0';
        SD_CMD <= '1';
        SD_DATA3 <= '1';
        CHAR <= (others => '0');
      else
        if state = initialization and initialization_state = initial_wait then
          sd_clk_i <= '0';
          if initial_wait_counter = C_INITIAL_WAIT - 1 then
            initial_wait_counter <= 0;
            initialization_state <= initial_clock_cycles;
          else
            initial_wait_counter <= initial_wait_counter + 1;
          end if;
        elsif state = initialization then
          if initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
            initial_half_period_counter <= 0;
            sd_clk_i <= not sd_clk_i;
          else
            initial_half_period_counter <= initial_half_period_counter + 1;
          end if;
        end if;
        
        case state is
          when initialization =>
            case initialization_state is
              when initial_wait =>
                SD_CMD <= '1';
                SD_DATA3 <= '1';                
                CHAR <= (others => '0');                

                command_bit_counter <= 0;
                R1_bit_counter      <= 0;
                R1_received         <= (others => '0');
                R3_bit_counter      <= 0;
                R3_received         <= (others => '0');
                CMD0_errored        <= false;
                CMD8_errored        <= false;
                CMD55_errored       <= false;
                ACMD41_errored      <= false;
                CMD58_errored       <= false;      
                error_printer_counter <= 0;
                success_printer_counter <= 0;
                cleanup_cycles_counter <= 0; 
                R1_printer_counter <= 0;
                R3_printer_counter <= 0;
                message_printed_out <= false;
              when initial_clock_cycles =>
                SD_CMD <= '1';
                SD_DATA3 <= '1';
                CHAR <= (others => '0');                                
                
                if initial_cycles_counter = C_INITIAL_CYCLES - 1 then
                  initial_cycles_counter <= 0;
                  initialization_state <= CMD0_send;
                elsif sd_clk_i = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                  initial_cycles_counter <= initial_cycles_counter + 1;
                end if;

              -- CMD0
              when CMD0_send =>
                if sd_clk_i = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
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
                if sd_clk_i = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                  SD_DATA3 <= '0';
                  SD_CMD <= '1';
                end if;
                if sd_clk_i = '1' and initial_half_period_counter = 0 then                  
                  R1_received(R1_bit_counter) <= SD_DATA0;
                  case R1_bit_counter is
                    when 0 => 
                      if SD_DATA0 = C_CMD0_RESPONSE(R1_bit_counter) then
                        R1_bit_counter <= R1_bit_counter + 1;
                      end if;
                    when C_R1_LENGTH - 1 =>
                      R1_bit_counter <= 0;
                      if SD_DATA0 /= C_CMD0_RESPONSE(R1_bit_counter) or CMD0_errored then
                        initialization_state <= initial_clock_cycles;
                        CMD0_errored <= true;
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
                if sd_clk_i = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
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
                if sd_clk_i = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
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
                if sd_clk_i = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                  SD_DATA3 <= '0';
                  SD_CMD <= '1';
                end if;
                if sd_clk_i = '1' and initial_half_period_counter = 0 then                  
                  R3_received(R3_bit_counter) <= SD_DATA0;
                  case R3_bit_counter is
                    when 0 => 
                      if SD_DATA0 = C_CMD8_RESPONSE(R3_bit_counter) then
                        R3_bit_counter <= R3_bit_counter + 1;
                      end if;
                    when C_R3_LENGTH - 1 =>
                      R3_bit_counter <= 0;
                      if SD_DATA0 /= C_CMD8_RESPONSE(R3_bit_counter) or CMD8_errored then
                        initialization_state <= initial_clock_cycles;
                        CMD8_errored <= true;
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
                if sd_clk_i = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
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
                if sd_clk_i = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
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
                if sd_clk_i = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                  SD_DATA3 <= '0';
                  SD_CMD <= '1';
                end if;
                if sd_clk_i = '1' and initial_half_period_counter = 0 then                  
                  R1_received(R1_bit_counter) <= SD_DATA0;
                  case R1_bit_counter is
                    when 0 => 
                      if SD_DATA0 = C_CMD55_RESPONSE(R1_bit_counter) then
                        R1_bit_counter <= R1_bit_counter + 1;
                      end if;
                    when C_R1_LENGTH - 1 =>
                      R1_bit_counter <= 0;
                      if SD_DATA0 /= C_CMD55_RESPONSE(R1_bit_counter) or CMD55_errored then
                        initialization_state <= initial_clock_cycles;
                        CMD55_errored <= true;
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
                if sd_clk_i = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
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
                if sd_clk_i = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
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
                if sd_clk_i = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                  SD_DATA3 <= '0';
                  SD_CMD <= '1';
                end if;
                if sd_clk_i = '1' and initial_half_period_counter = 0 then                  
                  R1_received(R1_bit_counter) <= SD_DATA0;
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
                if sd_clk_i = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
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
                if sd_clk_i = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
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
                if sd_clk_i = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
                  SD_DATA3 <= '0';
                  SD_CMD <= '1';
                end if;
                if sd_clk_i = '1' and initial_half_period_counter = 0 then                  
                  R3_received(R3_bit_counter) <= SD_DATA0;
                  case R3_bit_counter is
                    when 0 => 
                      if SD_DATA0 = C_CMD58_RESPONSE(R3_bit_counter) then
                        R3_bit_counter <= R3_bit_counter + 1;
                      end if;
                    when C_R3_LENGTH - 1 =>
                      R3_bit_counter <= 0;
                      if CMD58_errored then
                        initialization_state <= initial_clock_cycles;
                      else
                        initialization_state <= CMD58_cleanup;
                      end if;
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
                if sd_clk_i = '1' and initial_half_period_counter = C_INITIAL_HALF_PERIOD - 1 then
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
          when idle =>
            SD_CMD <= '1';
            SD_DATA3 <= '1';
          when others =>
        end case;

        if message_printed_out then
        elsif CMD0_errored and initialization_state = initial_clock_cycles then
          case error_printer_counter is
            when C_ERROR_MESSAGE_LENGTH - 3 =>
              CHAR <= std_logic_vector(to_unsigned(character'pos('0') + to_integer(unsigned(R1_received(R1_printer_counter * 4 to R1_printer_counter * 4 + 3))), 8));
              if R1_printer_counter = C_R1_LENGTH / 4 - 1 then
                error_printer_counter <= error_printer_counter + 1;
                R1_printer_counter <= 0;
              else
                R1_printer_counter <= R1_printer_counter + 1;
              end if;
            when C_ERROR_MESSAGE_LENGTH - 1 =>
              CHAR <= x"00";
              CMD0_errored <= false;
              R1_received <= (others => '0');
              error_printer_counter <= 0;
              message_printed_out <= true;
            when others =>
              CHAR <= C_CMD0_ERROR_MESSAGE(error_printer_counter);
              error_printer_counter <= error_printer_counter + 1;
          end case;
          
        elsif CMD8_errored and initialization_state = initial_clock_cycles then
          case error_printer_counter is
            when C_ERROR_MESSAGE_LENGTH - 3 =>
              CHAR <= std_logic_vector(to_unsigned(character'pos('0') + to_integer(unsigned(R3_received(R3_printer_counter * 4 to R3_printer_counter * 4 + 3))), 8));
              if R3_printer_counter = C_R3_LENGTH / 4 - 1 then
                error_printer_counter <= error_printer_counter + 1;
                R3_printer_counter <= 0;
              else
                R3_printer_counter <= R3_printer_counter + 1;
              end if;
            when C_ERROR_MESSAGE_LENGTH - 1 =>
              CHAR <= x"00";
              CMD8_errored <= false;
              R3_received <= (others => '0');
              error_printer_counter <= 0;
              message_printed_out <= true;
            when others =>
              CHAR <= C_CMD8_ERROR_MESSAGE(error_printer_counter);
              error_printer_counter <= error_printer_counter + 1;
          end case;

        elsif CMD55_errored and initialization_state = initial_clock_cycles then
          case error_printer_counter is
            when C_ERROR_MESSAGE_LENGTH - 3 =>
              CHAR <= std_logic_vector(to_unsigned(character'pos('0') + to_integer(unsigned(R1_received(R1_printer_counter * 4 to R1_printer_counter * 4 + 3))), 8));
              if R1_printer_counter = C_R1_LENGTH / 4 - 1 then
                error_printer_counter <= error_printer_counter + 1;
                R1_printer_counter <= 0;
              else
                R1_printer_counter <= R1_printer_counter + 1;
              end if;
            when C_ERROR_MESSAGE_LENGTH - 1 =>
              CHAR <= x"00";
              CMD55_errored <= false;
              R1_received <= (others => '0');
              error_printer_counter <= 0;
              message_printed_out <= true;
            when others =>
              CHAR <= C_CMD55_ERROR_MESSAGE(error_printer_counter);
              error_printer_counter <= error_printer_counter + 1;
          end case;

        elsif ACMD41_errored and initialization_state = initial_clock_cycles then
          case error_printer_counter is
            when C_ERROR_MESSAGE_LENGTH - 3 =>
              CHAR <= std_logic_vector(to_unsigned(character'pos('0') + to_integer(unsigned(R1_received(R1_printer_counter * 4 to R1_printer_counter * 4 + 3))), 8));
              if R1_printer_counter = C_R1_LENGTH / 4 - 1 then
                error_printer_counter <= error_printer_counter + 1;
                R1_printer_counter <= 0;
              else
                R1_printer_counter <= R1_printer_counter + 1;
              end if;
            when C_ERROR_MESSAGE_LENGTH - 1 =>
              CHAR <= x"00";
              ACMD41_errored <= false;
              R1_received <= (others => '0');
              error_printer_counter <= 0;
              message_printed_out <= true;
            when others =>
              CHAR <= C_ACMD41_ERROR_MESSAGE(error_printer_counter);
              error_printer_counter <= error_printer_counter + 1;
          end case;

        elsif CMD58_errored and initialization_state = initial_clock_cycles then
          case error_printer_counter is
            when C_ERROR_MESSAGE_LENGTH - 3 =>
              if to_integer(unsigned(R3_received(R3_printer_counter * 4 to R3_printer_counter * 4 + 3))) < 10 then
                CHAR <= std_logic_vector(to_unsigned(character'pos('0') + to_integer(unsigned(R3_received(R3_printer_counter * 4 to R3_printer_counter * 4 + 3))), 8));
              else
                CHAR <= std_logic_vector(to_unsigned(character'pos('A') + to_integer(unsigned(R3_received(R3_printer_counter * 4 to R3_printer_counter * 4 + 3))) - 10, 8));
              end if;
              if R3_printer_counter = C_R3_LENGTH / 4 - 1 then
                error_printer_counter <= error_printer_counter + 1;
                R3_printer_counter <= 0;
              else
                R3_printer_counter <= R3_printer_counter + 1;
              end if;
            when C_ERROR_MESSAGE_LENGTH - 1 =>
              CHAR <= x"00";
              CMD58_errored <= false;
              R3_received <= (others => '0');
              error_printer_counter <= 0;
              message_printed_out <= true;
            when others =>
              CHAR <= C_CMD58_ERROR_MESSAGE(error_printer_counter);
              error_printer_counter <= error_printer_counter + 1;
          end case;

        elsif state = idle then
          CHAR <= C_SUCCESS_MESSAGE(success_printer_counter);
          if success_printer_counter = C_SUCCESS_MESSAGE_LENGTH - 1 then
            success_printer_counter <= 0;
            message_printed_out <= true;
          else
            success_printer_counter <= success_printer_counter + 1;
          end if;
        end if;

      end if;
    end if;
  end process;
end architecture rtl;
