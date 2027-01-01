library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity shell is
  generic (
    G_DATA_WIDTH      : positive;
    G_RAM_ADDR_WIDTH  : positive
    );
  port(
    CLOCK       : in  std_logic;
    RESET       : in  std_logic;

    INPUT_CHAR  : in  std_logic_vector(7 downto 0);
    OUTPUT_CHAR : out std_logic_vector(7 downto 0);

    FILESYSTEM_REQ_VALID : out std_logic;
    FILESYSTEM_REQ_DATA  : out std_logic_vector(G_RAM_ADDR_WIDTH - 1 downto 0);
    FILESYSTEM_RSP_VALID : in  std_logic;
    FILESYSTEM_RSP_DATA  : in  std_logic_vector(G_DATA_WIDTH - 1 downto 0);

    RAM_REQ_VALID : out std_logic;
    RAM_REQ_READY : in  std_logic;
    RAM_REQ_WRITE : out std_logic;
    RAM_REQ_ADDR  : out std_logic_vector(G_RAM_ADDR_WIDTH - 1 downto 0);
    RAM_REQ_WDATA : out std_logic_vector(G_DATA_WIDTH - 1 downto 0);
    RAM_RSP_VALID : in  std_logic;
    RAM_RSP_READY : out std_logic;
    RAM_RSP_RDATA : in  std_logic_vector(G_DATA_WIDTH - 1 downto 0);
    
    CPU_REQ_VALID : out std_logic;
    CPU_REQ_DATA  : out std_logic_vector(G_RAM_ADDR_WIDTH - 1 downto 0);

    CPU_RSP_VALID : in  std_logic;
    CPU_RSP_DATA  : in  std_logic_vector(G_DATA_WIDTH - 1 downto 0);

    ASSEMBLER_REQ_VALID : out std_logic;
    ASSEMBLER_REQ_DATA  : out std_logic_vector(G_RAM_ADDR_WIDTH - 1 downto 0);
    ASSEMBLER_RSP_VALID : in  std_logic;
    ASSEMBLER_RSP_DATA  : in  std_logic_vector(G_DATA_WIDTH - 1 downto 0);

    TEST_IMAGE : out std_logic
    );
end entity shell;

architecture rtl of shell is
  constant LINE_WIDTH : natural := 20;

  subtype t_sd_error is std_logic_vector(G_DATA_WIDTH - 1 downto 0);
  constant C_ERROR_FILE_NOT_FOUND      : t_sd_error := x"10000001";
  constant C_ERROR_METADATA_TABLE_FULL : t_sd_error := x"10000003";

  constant C_COMMAND_BLOCK_ADDRESS : std_logic_vector(G_RAM_ADDR_WIDTH - 1 downto 0) := x"0320";
  
  type t_line is array (0 to LINE_WIDTH - 1) of std_logic_vector(7 downto 0);
  signal command_line : t_line := (others => (others => '0'));

  signal cursor : natural range 0 to LINE_WIDTH - 1 := 0;

  constant MESSAGE_LENGTH : natural := 11;

  type byte_array_t is array (0 to MESSAGE_LENGTH - 1) of std_logic_vector(7 downto 0);
  constant NOT_FOUND : byte_array_t := (x"4E", x"6F", x"74", x"20", x"66", x"6F", x"75", x"6E", x"64", x"3A", x"20");
  -- NOT_FOUND = "Not found: "
  constant ASSEMBLED : byte_array_t := (x"41", x"73", x"73", x"65", x"6D", x"62", x"6C", x"65", x"64", x"3A", x"20");
  -- ASSEMBLED = "Assembled: "
  constant ERROR_LINE : byte_array_t := (x"45", x"72", x"72", x"6F", x"72", x"20", x"6C", x"69", x"6E", x"65", x"20");
  -- ERROR_LINE = "Error line "
  constant DISK_FULL : byte_array_t := (x"44", x"69", x"73", x"6B", x"20", x"66", x"75", x"6C", x"6C", x"3A", x"20");
  -- DISK_FULL = "Disk full: "

  signal message : byte_array_t := NOT_FOUND;
  signal message_counter : natural range 0 to MESSAGE_LENGTH - 1 := 0;
  signal command_counter : natural range 0 to LINE_WIDTH - 1 := 0;
  signal command_last    : natural range 0 to LINE_WIDTH - 1 := 0; -- last printed character of command_line
  
  type t_state is (
    reading,
    parsing_command,
    printing,
    executing,
    assembling
    );
  signal state : t_state := reading;

  type t_printing_state is (
    print_message,
    print_command,
    print_cr,
    print_lf,
    finish_printing
    );
  signal printing_state : t_printing_state := print_message;
  
  type t_executing_state is (
    get_ram_address,
    send_ram_request_filesystem_command,
    wait_ram_request_filesystem_command,
    wait_ram_response_filesystem_command,
    send_ram_request_filename,
    wait_ram_request_filename,
    wait_ram_response_filename,
    send_filesystem_read_request,
    wait_filesystem_read_request,
    wait_filesystem_read_response,
    send_cpu_request,
    wait_cpu_request,
    wait_cpu_response
    );
  signal executing_state : t_executing_state := get_ram_address;

  type t_assembling_step is (
    read_source,
    translate,
    create_code,
    write_code
    );
  signal assembling_step : t_assembling_step := read_source;

  type t_assembling_state is (
    send_ram_request,
    wait_ram_request,
    wait_ram_response,
    send_filesystem_request,
    wait_filesystem_request,
    wait_filesystem_response,
    send_assembler_request,
    wait_assembler_request,
    wait_assembler_response
    );
  signal assembling_state : t_assembling_state := send_ram_request;

  signal block_counter : natural range 0 to 2 := 0;

  signal ram_address : std_logic_vector(G_RAM_ADDR_WIDTH - 1 downto 0);
  
begin
  process (CLOCK, RESET)
  begin
    if RESET then
      cursor <= 0;
      command_line <= (others => (others => '0'));
      OUTPUT_CHAR  <= (others => '0');
      state <= reading;
      printing_state <= print_message;
      executing_state <= get_ram_address;
      assembling_state <= send_ram_request;
      assembling_step <= read_source;
      block_counter <= 0;
      message_counter <= 0;
      command_counter <= 0;
      CPU_REQ_VALID <= '0';
      CPU_REQ_DATA  <= (others => '0');
      ASSEMBLER_REQ_VALID <= '0';
      ASSEMBLER_REQ_DATA  <= (others => '0');
      TEST_IMAGE <= '0';
    elsif rising_edge(CLOCK) then
      case state is
        when reading =>
          if INPUT_CHAR /= x"00" then
            OUTPUT_CHAR <= INPUT_CHAR;
            if INPUT_CHAR = x"0D" then -- INPUT_CHAR = Enter
              state <= parsing_command;
            else
              command_line(cursor) <= INPUT_CHAR;
              cursor <= 0 when cursor = LINE_WIDTH - 1 else cursor + 1;
            end if;  
          else
            OUTPUT_CHAR <= (others => '0');
          end if;

        when parsing_command =>
          OUTPUT_CHAR <= x"0A";
          if command_line(0 to 8) = (x"68", x"64", x"6D", x"69", x"20", x"74", x"65", x"73", x"74") and cursor = 9 then -- "hdmi test"
            TEST_IMAGE <= '1';
            state <= reading;
            cursor <= 0;
            command_line <= (others => (others => '0'));
          elsif command_line(0 to 12) = (x"68", x"64", x"6D", x"69", x"20", x"74", x"65", x"72", x"6D", x"69", x"6E", x"61", x"6C") and cursor = 13 then -- "hdmi terminal"
            TEST_IMAGE <= '0';
            state <= reading;
            cursor <= 0;
            command_line <= (others => (others => '0'));
          elsif command_line(0 to 4) = (x"65", x"78", x"65", x"63", x"20") and cursor = 9 then -- "exec "
            state <= executing;
          elsif command_line(0 to 3) = (x"61", x"73", x"6D", x"20") and command_line(8) = x"20" and cursor = 13 then -- "asm "
            state <= assembling;
          else
            if cursor > 0 then
              message <= NOT_FOUND;
              message_counter <= 0;
              command_counter <= 0;
              command_last <= cursor - 1;
              state <= printing;
              printing_state <= print_message;
            else
              state <= reading;
            end if;
          end if;

        when printing =>
          case printing_state is
            when print_message =>
              OUTPUT_CHAR <= message(message_counter);
              if message_counter = MESSAGE_LENGTH - 1 then
                message_counter <= 0;
                printing_state <= print_command;
              else
                message_counter <= message_counter + 1;
              end if;
            when print_command =>
              OUTPUT_CHAR <= command_line(command_counter);
              if command_counter = command_last then
                command_counter <= 0;
                printing_state <= print_cr;
              else
                command_counter <= command_counter + 1;
              end if;
            when print_cr =>
              OUTPUT_CHAR <= x"0D";
              printing_state <= print_lf;
            when print_lf =>
              OUTPUT_CHAR <= x"0A";
              printing_state <= finish_printing;
            when finish_printing =>
              OUTPUT_CHAR <= (others => '0');
              cursor <= 0;
              command_line <= (others => (others => '0'));
              printing_state <= print_message;
              state <= reading;
          end case;

        when executing =>
          OUTPUT_CHAR <= (others => '0');
          case executing_state is
            when get_ram_address =>
              ram_address <= C_COMMAND_BLOCK_ADDRESS;
              executing_state <= send_ram_request_filesystem_command;

            when send_ram_request_filesystem_command =>
              RAM_REQ_ADDR <= ram_address;
              RAM_REQ_WRITE <= '1';
              RAM_REQ_VALID <= '1';
              RAM_REQ_WDATA <= x"00000001";
              executing_state <= wait_ram_request_filesystem_command;
              
            when wait_ram_request_filesystem_command =>
              if RAM_REQ_READY then
                RAM_REQ_VALID <= '0';
                RAM_RSP_READY <= '1';
                executing_state <= wait_ram_response_filesystem_command;
              end if;

            when wait_ram_response_filesystem_command =>
              if RAM_RSP_VALID then
                RAM_RSP_READY <= '0';
                executing_state <= send_ram_request_filename;
              end if;
              
            when send_ram_request_filename =>
              RAM_REQ_ADDR <= std_logic_vector(unsigned(ram_address) + 1);
              RAM_REQ_WRITE <= '1';
              RAM_REQ_VALID <= '1';
              RAM_REQ_WDATA <= command_line(5) & command_line(6) & command_line(7) & command_line(8);
              executing_state <= wait_ram_request_filename;

            when wait_ram_request_filename =>
              if RAM_REQ_READY then
                RAM_REQ_VALID <= '0';
                RAM_RSP_READY <= '1';
                executing_state <= wait_ram_response_filename;
              end if;
              
            when wait_ram_response_filename =>
              if RAM_RSP_VALID then
                RAM_RSP_READY <= '0';
                executing_state <= send_filesystem_read_request;
              end if;
              
            when send_filesystem_read_request =>
              if FILESYSTEM_RSP_VALID then
                FILESYSTEM_REQ_VALID <= '1';
                FILESYSTEM_REQ_DATA  <= ram_address;
                executing_state <= wait_filesystem_read_request;
              end if;
              
            when wait_filesystem_read_request =>
              if not FILESYSTEM_RSP_VALID then
                FILESYSTEM_REQ_VALID <= '0';
                executing_state <= wait_filesystem_read_response;
              end if;
              
            when wait_filesystem_read_response =>
              if FILESYSTEM_RSP_VALID then
                if FILESYSTEM_RSP_DATA = C_ERROR_FILE_NOT_FOUND then
                  message <= NOT_FOUND;
                  message_counter <= 0;
                  command_counter <= 5;
                  command_last <= 8;
                  printing_state <= print_message;
                  executing_state <= get_ram_address;
                  state <= printing;
                else
                  ram_address <= FILESYSTEM_RSP_DATA(G_RAM_ADDR_WIDTH - 1 downto 0);
                  executing_state <= send_cpu_request;
                end if;
              end if;
              
            when send_cpu_request =>
              if CPU_RSP_VALID then
                CPU_REQ_VALID <= '1';
                CPU_REQ_DATA  <= ram_address;
                executing_state <= wait_cpu_request;
              end if;
              
            when wait_cpu_request =>
              if not CPU_RSP_VALID then
                CPU_REQ_VALID <= '0';
                executing_state <= wait_cpu_response;
              end if;
              
            when wait_cpu_response =>
              if CPU_RSP_VALID then
                cursor <= 0;
                command_line <= (others => (others => '0'));
                executing_state <= get_ram_address;
                state <= reading;
              end if;
          end case;

        when assembling =>
          OUTPUT_CHAR <= (others => '0');
          case assembling_state is
            when send_ram_request =>
              RAM_REQ_ADDR  <= std_logic_vector(unsigned(C_COMMAND_BLOCK_ADDRESS) + block_counter);
              RAM_REQ_WRITE <= '1';
              RAM_REQ_VALID <= '1';
              case block_counter is
                when 0 =>
                  case assembling_step is
                    when read_source => RAM_REQ_WDATA <= x"00000001";
                    when create_code => RAM_REQ_WDATA <= x"00000003";
                    when others      => RAM_REQ_WDATA <= x"00000002";
                  end case;
                when 1 =>
                  RAM_REQ_WDATA <= command_line(4) & command_line(5) & command_line(6) & command_line(7)
                                   when assembling_step = read_source
                                   else command_line(9) & command_line(10) & command_line(11) & command_line(12);
                when 2 =>
                  RAM_REQ_WDATA <= std_logic_vector(resize(unsigned(ram_address), G_DATA_WIDTH));
              end case;
              assembling_state <= wait_ram_request;

            when wait_ram_request =>
              if RAM_REQ_READY then
                RAM_REQ_VALID <= '0';
                RAM_RSP_READY <= '1';
                assembling_state <= wait_ram_response;
              end if;

            when wait_ram_response =>
              if RAM_RSP_VALID then
                RAM_RSP_READY <= '0';
                if block_counter /= 2 then
                  block_counter <= block_counter + 1;
                  assembling_state <= send_ram_request;
                else
                  block_counter <= 0;
                  assembling_state <= send_filesystem_request;
                end if;
              end if;

            when send_filesystem_request =>
              if FILESYSTEM_RSP_VALID then
                FILESYSTEM_REQ_VALID <= '1';
                FILESYSTEM_REQ_DATA  <= C_COMMAND_BLOCK_ADDRESS;
                assembling_state <= wait_filesystem_request;
              end if;

            when wait_filesystem_request =>
              if not FILESYSTEM_RSP_VALID then
                FILESYSTEM_REQ_VALID <= '0';
                assembling_state <= wait_filesystem_response;
              end if;

            when wait_filesystem_response =>
              if FILESYSTEM_RSP_VALID then
                assembling_state <= send_ram_request;
                message_counter  <= 0;
                printing_state   <= print_message;
                command_counter  <= 9;
                command_last     <= 12;
                case assembling_step is
                  when read_source =>
                    if FILESYSTEM_RSP_DATA = C_ERROR_FILE_NOT_FOUND then
                      message         <= NOT_FOUND;
                      command_counter <= 4;
                      command_last    <= 7;
                      state <= printing;
                    else
                      ram_address      <= FILESYSTEM_RSP_DATA(G_RAM_ADDR_WIDTH - 1 downto 0);
                      assembling_step  <= translate;
                      assembling_state <= send_assembler_request;
                    end if;
                  when create_code =>
                    if FILESYSTEM_RSP_DATA = C_ERROR_METADATA_TABLE_FULL then
                      message         <= DISK_FULL;
                      assembling_step <= read_source;
                      state <= printing;
                    else
                      assembling_step <= write_code;
                    end if;
                  when others =>
                    message         <= ASSEMBLED;
                    assembling_step <= read_source;
                    state <= printing;
                end case;
              end if;

            when send_assembler_request =>
              if ASSEMBLER_RSP_VALID then
                ASSEMBLER_REQ_VALID <= '1';
                ASSEMBLER_REQ_DATA  <= ram_address;
                assembling_state <= wait_assembler_request;
              end if;

            when wait_assembler_request =>
              if not ASSEMBLER_RSP_VALID then
                ASSEMBLER_REQ_VALID <= '0';
                assembling_state <= wait_assembler_response;
              end if;

            when wait_assembler_response =>
              if ASSEMBLER_RSP_VALID then
                assembling_state <= send_ram_request;
                if ASSEMBLER_RSP_DATA(31 downto 28) = x"2" then
                  command_line(0) <= x"3" & ASSEMBLER_RSP_DATA(11 downto 8);
                  command_line(1) <= x"3" & ASSEMBLER_RSP_DATA(7 downto 4);
                  command_line(2) <= x"3" & ASSEMBLER_RSP_DATA(3 downto 0);
                  message         <= ERROR_LINE;
                  message_counter <= 0;
                  command_counter <= 0;
                  command_last    <= 2;
                  printing_state  <= print_message;
                  assembling_step <= read_source;
                  state <= printing;
                else
                  ram_address     <= ASSEMBLER_RSP_DATA(G_RAM_ADDR_WIDTH - 1 downto 0);
                  assembling_step <= create_code;
                end if;
              end if;
          end case;
      end case;
    end if;      
  end process;                         

end architecture rtl;
