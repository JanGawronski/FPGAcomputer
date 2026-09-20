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
  constant C_ACMD41 : command_t := x"69_00_00_00_00_01";
  constant C_CMD58  : command_t := x"7A_00_00_00_00_01";

  constant C_R1_LENGTH : positive := 8;
  constant C_R3_LENGTH : positive := 40;
  
  constant C_CMD0_RESPONSE   : std_logic_vector(0 to C_R1_LENGTH - 1) := x"01";
  constant C_CMD8_RESPONSE   : std_logic_vector(0 to C_R3_LENGTH - 1) := x"01000001AA";
  constant C_CMD55_RESPONSE  : std_logic_vector(0 to C_R1_LENGTH - 1) := x"01";
  constant C_ACMD41_RESPONSE : std_logic_vector(0 to C_R1_LENGTH - 1) := x"00";

  constant C_CLEANUP_CYCLES  : positive := 10;
  
  constant C_ERROR_MESSAGE_LENGTH : positive := 50;
  
  type error_message_t is array (0 to C_ERROR_MESSAGE_LENGTH - 1) of std_logic_vector(7 downto 0);
  constant C_CMD0_ERROR_MESSAGE : error_message_t := (x"53", x"44", x"20", x"63", x"61", x"72", x"64", x"20", x"69", x"6E", x"69", x"74", x"69", x"61", x"6C", x"69", x"7A", x"61", x"74", x"69", x"6F", x"6E", x"20", x"65", x"72", x"72", x"6F", x"72", x"3A", x"20", x"43", x"4D", x"44", x"30", x"20", x"72", x"65", x"73", x"70", x"6F", x"6E", x"73", x"65", x"3A", x"20", x"00", x"00", x"0D", x"00", x"00");

  constant C_SUCCESS_MESSAGE_LENGTH : positive := 10;
  
  type success_message_t is array (0 to C_SUCCESS_MESSAGE_LENGTH - 1) of std_logic_vector(7 downto 0);
  constant C_SUCCESS_MESSAGE : success_message_t := (x"53", x"75", x"63", x"63", x"65", x"73", x"73", x"0D", x"00", x"00");

  signal sd_clk_i : std_logic := '0';

  
  type t_state is (
    initialization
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
    CMD55,
    ACMD41,
    CMD58
    );

  
  signal initialization_state : t_initialization := initial_wait;

  signal initial_wait_counter        : natural range 0 to C_INITIAL_WAIT        - 1 := 0;
  signal initial_half_period_counter : natural range 0 to C_INITIAL_HALF_PERIOD - 1 := 0; 
  signal initial_cycles_counter      : natural range 0 to C_INITIAL_CYCLES      - 1 := 0;

  signal command_bit_counter : natural range 0 to C_SD_COMMAND_LENGTH - 1 := 0;
  signal R1_bit_counter      : natural range 0 to C_R1_LENGTH         - 1 := 0;

  signal cleanup_cycles_counter : natural range 0 to C_CLEANUP_CYCLES - 1 := 0;
  
  signal R1_received : std_logic_vector(C_R1_LENGTH - 1 downto 0) := (others => '0');
  signal CMD0_errored : boolean := false;

  signal error_printer_counter : natural range 0 to C_ERROR_MESSAGE_LENGTH := 0;
  signal success_printer_counter : natural range 0 to C_SUCCESS_MESSAGE_LENGTH := 0;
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
      CMD0_errored        <= false;
      error_printer_counter <= 0;
      success_printer_counter <= 0;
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
                R1_bit_counter <= 0;
                R1_received <= (others => '0');
                CMD0_errored <= false;
                error_printer_counter <= 0;
                success_printer_counter <= 0;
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
              when others =>  
            end case;
        end case;

        if CMD0_errored and initialization_state = CMD0_cleanup then
          case error_printer_counter is
            when C_ERROR_MESSAGE_LENGTH - 5 =>
              CHAR <= std_logic_vector(to_unsigned(character'pos('0') + to_integer(unsigned(R1_received(7 downto 4))), 8));
              error_printer_counter <= error_printer_counter + 1;
            when C_ERROR_MESSAGE_LENGTH - 4 =>
              CHAR <= std_logic_vector(to_unsigned(character'pos('0') + to_integer(unsigned(R1_received(3 downto 0))), 8));
              error_printer_counter <= error_printer_counter + 1;
            when C_ERROR_MESSAGE_LENGTH - 1 =>
              CHAR <= x"00";
              CMD0_errored <= false;
              R1_received <= (others => '0');
              error_printer_counter <= 0;
            when others =>
              CHAR <= C_CMD0_ERROR_MESSAGE(error_printer_counter);
              error_printer_counter <= error_printer_counter + 1;
          end case;
        elsif initialization_state = CMD8_send then
          CHAR <= C_SUCCESS_MESSAGE(success_printer_counter);
          if success_printer_counter = C_SUCCESS_MESSAGE_LENGTH - 1 then
            success_printer_counter <= 0;
            initialization_state <= CMD8_receive;
          else
            success_printer_counter <= success_printer_counter + 1;
          end if;
        end if;

      end if;
    end if;
  end process;
end architecture rtl;
