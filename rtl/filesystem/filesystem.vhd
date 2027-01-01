library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity filesystem is
  generic (
    G_RAM_ADDR_WIDTH  : positive;
    G_SD_ADDR_WIDTH   : positive;
    G_DATA_WIDTH      : positive
    );
  port (
    CLOCK  : in  std_logic;
    RESET  : in  std_logic;
    
    FILESYSTEM_REQ_VALID : in  std_logic;
    FILESYSTEM_REQ_DATA  : in  std_logic_vector(G_RAM_ADDR_WIDTH - 1 downto 0);
    FILESYSTEM_RSP_VALID : out std_logic;
    FILESYSTEM_RSP_DATA  : out std_logic_vector(G_DATA_WIDTH - 1 downto 0);
    
    RAM_REQ_VALID : out std_logic;
    RAM_REQ_READY : in  std_logic;
    RAM_REQ_WRITE : out std_logic;
    RAM_REQ_ADDR  : out std_logic_vector(G_RAM_ADDR_WIDTH - 1 downto 0);
    RAM_REQ_WDATA : out std_logic_vector(G_DATA_WIDTH - 1 downto 0);
    RAM_RSP_VALID : in  std_logic;
    RAM_RSP_READY : out std_logic;
    RAM_RSP_RDATA : in  std_logic_vector(G_DATA_WIDTH - 1 downto 0);

    SD_REQ_VALID  : out std_logic;
    SD_REQ_READY  : in  std_logic;
    SD_REQ_WRITE  : out std_logic;
    SD_REQ_ADDR   : out std_logic_vector(G_SD_ADDR_WIDTH - 1 downto 0);

    SD_TRANSFER_REQ_VALID : out std_logic;
    SD_TRANSFER_REQ_READY : in  std_logic;
    SD_TRANSFER_REQ_WDATA : out std_logic_vector(G_DATA_WIDTH - 1 downto 0);
    SD_TRANSFER_RSP_VALID : in  std_logic;
    SD_TRANSFER_RSP_READY : out std_logic;
    SD_TRANSFER_RSP_RDATA : in  std_logic_vector(G_DATA_WIDTH - 1 downto 0);

    RETURN_VALUE : in std_logic_vector(G_DATA_WIDTH - 1 downto 0)
    );
end entity filesystem;

architecture rtl of filesystem is
  constant C_SD_BLOCK_SIZE : positive := 8 * 512 / G_DATA_WIDTH;
  constant C_COMMAND_WIDTH : positive := 32;
  
  subtype t_command is std_logic_vector(C_COMMAND_WIDTH - 1 downto 0);
  
  constant C_COMMAND_LIST_FILES  : t_command := x"00000000";
  constant C_COMMAND_READ_FILE   : t_command := x"00000001";
  constant C_COMMAND_WRITE_FILE  : t_command := x"00000002";
  constant C_COMMAND_CREATE_FILE : t_command := x"00000003";
  constant C_COMMAND_REMOVE_FILE : t_command := x"00000004";

  subtype t_error is std_logic_vector(G_DATA_WIDTH - 1 downto 0);
  
  constant C_ERROR_FILE_NOT_FOUND      : t_error := x"10000001";
  constant C_ERROR_FILE_ALREADY_EXISTS : t_error := x"10000002";
  constant C_ERROR_METADATA_TABLE_FULL : t_error := x"10000003";
  
  type t_state is (
    get_file_list,
    idle,
    get_command,
    list_files,
    read_file,
    write_file,
    create_file,
    remove_file,
    synchronize_file_list
    );

  signal state : t_state := get_file_list;

  type t_get_file_list_state is (
    send_sd_read_request,
    wait_sd_read_request,
    send_sd_transfer_request,
    wait_sd_transfer_request, 
    send_sd_transfer_response
    );

  signal get_file_list_state : t_get_file_list_state := send_sd_read_request;

  type t_get_command_state is (
    send_ram_request,
    wait_ram_request,
    wait_ram_response,
    parse
    );

  signal get_command_state : t_get_command_state := send_ram_request;

  type t_list_files_state is (
    get_ram_address,
    send_ram_request,
    wait_ram_request,
    wait_ram_response
    );

  signal list_files_state : t_list_files_state := get_ram_address;

  type t_read_file_state is (
    send_ram_request_filename,
    wait_ram_request_filename,
    wait_ram_response_filename,
    search_for_filename,
    read_file_address,
    send_sd_read_request,
    wait_sd_read_request,
    send_sd_transfer_request,
    wait_sd_transfer_request, 
    send_sd_transfer_response,
    get_ram_address,
    send_ram_request,
    wait_ram_request,
    wait_ram_response
    );

  signal read_file_state : t_read_file_state := send_ram_request_filename;

  type t_write_file_state is (
    send_ram_request_filename,
    wait_ram_request_filename,
    wait_ram_response_filename,
    send_ram_request_ram_address,
    wait_ram_request_ram_address,
    wait_ram_response_ram_address,
    send_ram_request_file,
    wait_ram_request_file,
    wait_ram_response_file,
    search_for_filename,
    read_file_address,
    send_sd_write_request,
    wait_sd_write_request,
    send_sd_transfer_request,
    wait_sd_transfer_request, 
    send_sd_transfer_response,
    wait_on_sd
    );

  signal write_file_state : t_write_file_state := send_ram_request_filename;

  type t_create_file_state is (
    send_ram_request_filename,
    wait_ram_request_filename,
    wait_ram_response_filename,
    check_if_file_exists,
    increase_file_address,
    search_for_first_empty_cell,
    search_for_empty_file_address,
    write_file_address,
    write_filename
    );

  signal create_file_state : t_create_file_state := send_ram_request_filename;
  
  type t_remove_file_state is (
    send_ram_request_filename,
    wait_ram_request_filename,
    wait_ram_response_filename,
    search_for_filename,
    remove_filename,
    remove_file_address
    );

  signal remove_file_state : t_remove_file_state := send_ram_request_filename;

  type t_synchronize_metadata_state is (
    send_sd_write_request,
    wait_sd_write_request,
    send_sd_transfer_request,
    wait_sd_transfer_request, 
    send_sd_transfer_response,
    wait_on_sd
    );

  signal synchronize_metadata_state : t_synchronize_metadata_state := send_sd_write_request;

  signal pointer : std_logic_vector(G_RAM_ADDR_WIDTH - 1 downto 0);
  signal raw_command : t_command;
  signal filename : std_logic_vector(G_DATA_WIDTH - 1 downto 0);
  signal file_address : std_logic_vector(G_SD_ADDR_WIDTH - 1 downto 0);
  
  type file_block_t is array (0 to C_SD_BLOCK_SIZE - 1) of std_logic_vector(G_DATA_WIDTH - 1 downto 0);
  signal metadata_block : file_block_t;

  attribute ramstyle : string;
  attribute ramstyle of metadata_block : signal is "M20K";

  signal file_block : file_block_t;

  attribute ramstyle of file_block : signal is "M20K";

  signal sd_block_counter : natural range 0 to C_SD_BLOCK_SIZE - 1 := 0;
  signal ram_block_address : natural range 0 to 2 ** G_RAM_ADDR_WIDTH - 1 := 0;

begin
  process (CLOCK, RESET)
  begin
    if RESET then
      state                       <= get_file_list;
      get_file_list_state         <= send_sd_read_request;
      get_command_state           <= send_ram_request;
      list_files_state            <= get_ram_address;
      read_file_state             <= send_ram_request_filename;
      write_file_state            <= send_ram_request_filename;
      create_file_state           <= send_ram_request_filename;
      remove_file_state           <= send_ram_request_filename;
      synchronize_metadata_state  <= send_sd_write_request;
      pointer       <= (others => '0');
      RAM_REQ_VALID <= '0';
      RAM_REQ_WRITE <= '0';
      RAM_REQ_ADDR  <= (others => '0');
      RAM_REQ_WDATA <= (others => '0');
      RAM_RSP_READY <= '0';
      sd_block_counter <= 0;
      FILESYSTEM_RSP_VALID <= '0';
      FILESYSTEM_RSP_DATA  <= (others => '0');

      SD_REQ_VALID <= '0';
      SD_REQ_WRITE <= '0';
      SD_REQ_ADDR  <= (others => '0');

      SD_TRANSFER_REQ_VALID <= '0';
      SD_TRANSFER_REQ_WDATA <= (others => '0');
      SD_TRANSFER_RSP_READY <= '0';

    elsif rising_edge(CLOCK) then
      case state is
        when get_file_list =>
          case get_file_list_state is
            when send_sd_read_request =>
              FILESYSTEM_RSP_VALID <= '0';
              SD_REQ_VALID <= '1';
              SD_REQ_WRITE <= '0';
              SD_REQ_ADDR <= (others => '0');
              sd_block_counter <= 0;
              get_file_list_state <= wait_sd_read_request;

            when wait_sd_read_request =>
              if SD_REQ_READY then
                SD_REQ_VALID <= '0';
                get_file_list_state <= send_sd_transfer_request;
              end if;

            when send_sd_transfer_request =>
              SD_TRANSFER_REQ_VALID <= '1';
              get_file_list_state <= wait_sd_transfer_request;
              
            when wait_sd_transfer_request =>
              if SD_TRANSFER_REQ_READY then
                SD_TRANSFER_REQ_VALID <= '0';
                SD_TRANSFER_RSP_READY <= '1';
                get_file_list_state <= send_sd_transfer_response;
              end if;
              
            when send_sd_transfer_response =>
              if SD_TRANSFER_RSP_VALID then
                metadata_block(sd_block_counter) <= SD_TRANSFER_RSP_RDATA;
                SD_TRANSFER_RSP_READY <= '0';
                if sd_block_counter /= C_SD_BLOCK_SIZE - 1 then
                  sd_block_counter <= sd_block_counter + 1;
                  get_file_list_state <= send_sd_transfer_request;
                else
                  sd_block_counter <= 0;
                  state <= idle;
                  FILESYSTEM_RSP_VALID <= '1';
                  get_file_list_state <= send_sd_read_request;
                end if;
              end if;
          end case;
          
        when idle =>
          sd_block_counter <= 0;
          RAM_REQ_VALID <= '0';
          SD_REQ_VALID <= '0';
          SD_TRANSFER_REQ_VALID <= '0';
          if FILESYSTEM_REQ_VALID then
            FILESYSTEM_RSP_VALID <= '0';
            FILESYSTEM_RSP_DATA <= (others => '0');
            pointer <= FILESYSTEM_REQ_DATA;
            state <= get_command;
          else
            FILESYSTEM_RSP_VALID <= '1';
          end if;

        when get_command =>
          case get_command_state is
            when send_ram_request =>
              RAM_REQ_WRITE <= '0';
              RAM_REQ_ADDR <= pointer;
              RAM_REQ_VALID <= '1';
              get_command_state <= wait_ram_request;
              
            when wait_ram_request =>
              if RAM_REQ_READY then
                RAM_REQ_VALID <= '0';
                RAM_RSP_READY <= '1';
                get_command_state <= wait_ram_response;
              end if;            

            when wait_ram_response =>
              if RAM_RSP_VALID then
                raw_command   <= RAM_RSP_RDATA;
                RAM_RSP_READY <= '0';
                get_command_state <= parse;
              end if;

            when parse =>
              case raw_command is
                when C_COMMAND_LIST_FILES =>
                  state <= list_files;
                when C_COMMAND_READ_FILE =>
                  state <= read_file;
                when C_COMMAND_WRITE_FILE =>
                  state <= write_file;
                when C_COMMAND_CREATE_FILE =>
                  state <= create_file;
                when C_COMMAND_REMOVE_FILE =>
                  state <= remove_file;
                when others =>
                  state <= idle;
                  FILESYSTEM_RSP_VALID <= '1';
              end case;
              get_command_state <= send_ram_request;
              pointer <= std_logic_vector(unsigned(pointer) + 1);
          end case;

        when list_files =>
          case list_files_state is
            when get_ram_address =>
              ram_block_address <= 400;
              sd_block_counter <= 0;
              list_files_state <= send_ram_request;
              
            when send_ram_request =>
              RAM_REQ_ADDR <= std_logic_vector(to_unsigned(ram_block_address + sd_block_counter, G_RAM_ADDR_WIDTH));
              RAM_REQ_WRITE <= '1';
              RAM_REQ_VALID <= '1';
              RAM_REQ_WDATA <= metadata_block(sd_block_counter);
              list_files_state <= wait_ram_request;            

            when wait_ram_request =>
              if RAM_REQ_READY then
                RAM_REQ_VALID <= '0';
                RAM_RSP_READY <= '1';
                list_files_state <= wait_ram_response;
              end if;

            when wait_ram_response =>
              if RAM_RSP_VALID then
                RAM_RSP_READY <= '0';
                if sd_block_counter /= C_SD_BLOCK_SIZE - 1 then
                  sd_block_counter <= sd_block_counter + 1;
                  list_files_state <= send_ram_request;
                else
                  sd_block_counter <= 0;
                  state <= idle;
                  list_files_state <= get_ram_address;
                  FILESYSTEM_RSP_VALID <= '1';
                  FILESYSTEM_RSP_DATA <= std_logic_vector(to_unsigned(ram_block_address, G_DATA_WIDTH));
                end if;
              end if;
          end case;
          
        when read_file =>
          case read_file_state is
            when send_ram_request_filename =>
              sd_block_counter <= 0;
              RAM_REQ_WRITE <= '0';
              RAM_REQ_ADDR <= pointer;
              RAM_REQ_VALID <= '1';
              read_file_state <= wait_ram_request_filename;
              
            when wait_ram_request_filename =>
              if RAM_REQ_READY then
                RAM_REQ_VALID <= '0';
                RAM_RSP_READY <= '1';
                read_file_state <= wait_ram_response_filename;
              end if;            

            when wait_ram_response_filename =>
              if RAM_RSP_VALID then
                filename <= RAM_RSP_RDATA;
                RAM_RSP_READY <= '0';
                read_file_state <= search_for_filename;
              end if;

            when search_for_filename =>
              if metadata_block(sd_block_counter) = filename then
                sd_block_counter <= sd_block_counter + 1;
                read_file_state <= read_file_address;
              elsif sd_block_counter /= C_SD_BLOCK_SIZE - 2 then
                sd_block_counter <= sd_block_counter + 2;
              else
                sd_block_counter <= 0;
                state <= idle;
                read_file_state <= send_ram_request_filename;
                FILESYSTEM_RSP_VALID <= '1';
                FILESYSTEM_RSP_DATA <= C_ERROR_FILE_NOT_FOUND;
              end if;

            when read_file_address =>
              file_address <= metadata_block(sd_block_counter);                
              sd_block_counter <= 0;
              read_file_state <= send_sd_read_request;                

            when send_sd_read_request =>
              SD_REQ_VALID <= '1';
              SD_REQ_ADDR <= file_address;
              SD_REQ_WRITE <= '0';
              sd_block_counter <= 0;
              read_file_state <= wait_sd_read_request;

            when wait_sd_read_request =>
              if SD_REQ_READY then
                SD_REQ_VALID <= '0';
                read_file_state <= send_sd_transfer_request;
              end if;

            when send_sd_transfer_request =>
              SD_TRANSFER_REQ_VALID <= '1';
              read_file_state <= wait_sd_transfer_request;
              
            when wait_sd_transfer_request =>
              if SD_TRANSFER_REQ_READY then
                SD_TRANSFER_REQ_VALID <= '0';
                SD_TRANSFER_RSP_READY <= '1';
                read_file_state <= send_sd_transfer_response;
              end if;
              
            when send_sd_transfer_response =>
              if SD_TRANSFER_RSP_VALID then
                file_block(sd_block_counter) <= SD_TRANSFER_RSP_RDATA;
                SD_TRANSFER_RSP_READY <= '0';
                if sd_block_counter /= C_SD_BLOCK_SIZE - 1 then
                  sd_block_counter <= sd_block_counter + 1;
                  read_file_state <= send_sd_transfer_request;
                else
                  sd_block_counter <= 0;
                  read_file_state <= get_ram_address;
                end if;
              end if;
              
            when get_ram_address =>
              ram_block_address <= 600;
              sd_block_counter <= 0;
              read_file_state <= send_ram_request;
              
            when send_ram_request =>
              RAM_REQ_ADDR <= std_logic_vector(to_unsigned(ram_block_address + sd_block_counter, G_RAM_ADDR_WIDTH));
              RAM_REQ_WRITE <= '1';
              RAM_REQ_VALID <= '1';
              RAM_REQ_WDATA <= file_block(sd_block_counter);
              read_file_state <= wait_ram_request;            

            when wait_ram_request =>
              if RAM_REQ_READY then
                RAM_REQ_VALID <= '0';
                RAM_RSP_READY <= '1';
                read_file_state <= wait_ram_response;
              end if;

            when wait_ram_response =>
              if RAM_RSP_VALID then
                RAM_RSP_READY <= '0';
                if sd_block_counter /= C_SD_BLOCK_SIZE - 1 then
                  sd_block_counter <= sd_block_counter + 1;
                  read_file_state <= send_ram_request;
                else
                  sd_block_counter <= 0;
                  state <= idle;
                  read_file_state <= send_ram_request_filename;
                  FILESYSTEM_RSP_VALID <= '1';
                  FILESYSTEM_RSP_DATA <= std_logic_vector(to_unsigned(ram_block_address, G_DATA_WIDTH));
                end if;
              end if;
          end case;

        when write_file =>
          case write_file_state is
            when send_ram_request_filename =>
              sd_block_counter <= 0;
              RAM_REQ_WRITE <= '0';
              RAM_REQ_ADDR <= pointer;
              RAM_REQ_VALID <= '1';
              pointer <= std_logic_vector(unsigned(pointer) + 1);
              write_file_state <= wait_ram_request_filename;
              
            when wait_ram_request_filename =>
              if RAM_REQ_READY then
                RAM_REQ_VALID <= '0';
                RAM_RSP_READY <= '1';
                write_file_state <= wait_ram_response_filename;
              end if;            

            when wait_ram_response_filename =>
              if RAM_RSP_VALID then
                filename <= RAM_RSP_RDATA;
                RAM_RSP_READY <= '0';
                write_file_state <= send_ram_request_ram_address;
              end if;
              
            when send_ram_request_ram_address =>
              sd_block_counter <= 0;
              RAM_REQ_WRITE <= '0';
              RAM_REQ_ADDR <= pointer;
              RAM_REQ_VALID <= '1';
              write_file_state <= wait_ram_request_ram_address;

            when wait_ram_request_ram_address =>
              if RAM_REQ_READY then
                RAM_REQ_VALID <= '0';
                RAM_RSP_READY <= '1';
                write_file_state <= wait_ram_response_ram_address;
              end if;            

            when wait_ram_response_ram_address =>
              if RAM_RSP_VALID then
                ram_block_address <= to_integer(unsigned(RAM_RSP_RDATA(G_RAM_ADDR_WIDTH - 1 downto 0)));
                RAM_RSP_READY <= '0';
                write_file_state <= send_ram_request_file;
              end if;
              
            when send_ram_request_file =>
              RAM_REQ_WRITE <= '0';
              RAM_REQ_ADDR <= std_logic_vector(to_unsigned(ram_block_address + sd_block_counter, G_RAM_ADDR_WIDTH));
              RAM_REQ_VALID <= '1';
              write_file_state <= wait_ram_request_file;
              
            when wait_ram_request_file =>
              if RAM_REQ_READY then
                RAM_REQ_VALID <= '0';
                RAM_RSP_READY <= '1';
                write_file_state <= wait_ram_response_file;
              end if;            
              
            when wait_ram_response_file =>
              if RAM_RSP_VALID then
                RAM_RSP_READY <= '0';
                file_block(sd_block_counter) <= RAM_RSP_RDATA;
                if sd_block_counter /= C_SD_BLOCK_SIZE - 1 then
                  sd_block_counter <= sd_block_counter + 1;
                  write_file_state <= send_ram_request_file;
                else
                  sd_block_counter <= 0;
                  write_file_state <= search_for_filename;
                end if;
              end if;

            when search_for_filename =>
              if metadata_block(sd_block_counter) = filename then
                sd_block_counter <= sd_block_counter + 1;
                write_file_state <= read_file_address;
              elsif sd_block_counter /= C_SD_BLOCK_SIZE - 2 then
                sd_block_counter <= sd_block_counter + 2;
              else
                sd_block_counter <= 0;
                state <= idle;
                write_file_state <= send_ram_request_filename;
                FILESYSTEM_RSP_VALID <= '1';
                FILESYSTEM_RSP_DATA <= C_ERROR_FILE_NOT_FOUND;
              end if;

            when read_file_address =>
              file_address <= metadata_block(sd_block_counter);                
              sd_block_counter <= 0;
              write_file_state <= send_sd_write_request;                

            when send_sd_write_request =>
              SD_REQ_VALID <= '1';
              SD_REQ_WRITE <= '1';
              SD_REQ_ADDR <= file_address;
              sd_block_counter <= 0;
              write_file_state <= wait_sd_write_request;

            when wait_sd_write_request =>
              if SD_REQ_READY then
                SD_REQ_VALID <= '0';
                write_file_state <= send_sd_transfer_request;
              end if;

            when send_sd_transfer_request =>
              SD_TRANSFER_REQ_VALID <= '1';
              SD_TRANSFER_REQ_WDATA <= file_block(sd_block_counter);
              write_file_state <= wait_sd_transfer_request;
              
            when wait_sd_transfer_request =>
              if SD_TRANSFER_REQ_READY then
                SD_TRANSFER_REQ_VALID <= '0';
                SD_TRANSFER_RSP_READY <= '1';
                write_file_state <= send_sd_transfer_response;
              end if;
              
            when send_sd_transfer_response =>
              if SD_TRANSFER_RSP_VALID then
                SD_TRANSFER_RSP_READY <= '0';
                if sd_block_counter /= C_SD_BLOCK_SIZE - 1 then
                  sd_block_counter <= sd_block_counter + 1;
                  write_file_state <= send_sd_transfer_request;
                else
                  sd_block_counter <= 0;
                  write_file_state <= wait_on_sd;
                end if;
              end if;

            when wait_on_sd =>
              if RETURN_VALUE = x"00000002" then
                state <= idle;
                FILESYSTEM_RSP_VALID <= '1';
                write_file_state <= send_ram_request_filename;
              end if;
          end case;

        when create_file =>
          case create_file_state is
            when send_ram_request_filename =>
              sd_block_counter <= 0;
              RAM_REQ_WRITE <= '0';
              RAM_REQ_ADDR <= pointer;
              RAM_REQ_VALID <= '1';
              create_file_state <= wait_ram_request_filename;

            when wait_ram_request_filename =>
              if RAM_REQ_READY then
                RAM_REQ_VALID <= '0';
                RAM_RSP_READY <= '1';
                create_file_state <= wait_ram_response_filename;
              end if;            

            when wait_ram_response_filename =>
              if RAM_RSP_VALID then
                filename <= RAM_RSP_RDATA;
                RAM_RSP_READY <= '0';
                create_file_state <= check_if_file_exists;
              end if;

            when check_if_file_exists =>
              if metadata_block(sd_block_counter) = filename then
                sd_block_counter <= 0;
                state <= idle;
                FILESYSTEM_RSP_VALID <= '1';
                FILESYSTEM_RSP_DATA <= C_ERROR_FILE_ALREADY_EXISTS;
                create_file_state <= send_ram_request_filename;
              elsif sd_block_counter /= C_SD_BLOCK_SIZE - 2 then
                sd_block_counter <= sd_block_counter + 2;
              else
                sd_block_counter <= 1;
                create_file_state <= search_for_empty_file_address;
                file_address <= x"00000001";
              end if;

            when search_for_empty_file_address =>
              if unsigned(metadata_block(sd_block_counter)) >= unsigned(file_address) then
                create_file_state <= increase_file_address;
              elsif sd_block_counter /= C_SD_BLOCK_SIZE - 1 then
                sd_block_counter <= sd_block_counter + 2;
              else
                sd_block_counter <= 0;
                create_file_state <= search_for_first_empty_cell;
              end if;

            when increase_file_address =>
              file_address <= std_logic_vector(unsigned(metadata_block(sd_block_counter)) + 1);
              if sd_block_counter /= C_SD_BLOCK_SIZE - 1 then
                sd_block_counter <= sd_block_counter + 2;
                create_file_state <= search_for_empty_file_address;
              else
                sd_block_counter <= 0;
                create_file_state <= search_for_first_empty_cell;
              end if;

            when search_for_first_empty_cell =>
              if metadata_block(sd_block_counter) = x"00000000" then
                create_file_state <= write_filename;
              elsif sd_block_counter /= C_SD_BLOCK_SIZE - 2 then
                sd_block_counter <= sd_block_counter + 2;
              else
                sd_block_counter <= 0;
                state <= idle;
                FILESYSTEM_RSP_VALID <= '1';
                FILESYSTEM_RSP_DATA <= C_ERROR_METADATA_TABLE_FULL;
                create_file_state <= send_ram_request_filename;
              end if;
              
            when write_filename =>
              metadata_block(sd_block_counter) <= filename;
              sd_block_counter <= sd_block_counter + 1;
              create_file_state <= write_file_address;
              
            when write_file_address =>
              metadata_block(sd_block_counter) <= file_address;
              sd_block_counter <= 0;
              state <= synchronize_file_list;
              synchronize_metadata_state <= send_sd_write_request;
              create_file_state <= send_ram_request_filename;
          end case;

        when remove_file =>
          case remove_file_state is
            when send_ram_request_filename =>
              sd_block_counter <= 0;
              RAM_REQ_WRITE <= '0';
              RAM_REQ_ADDR <= pointer;
              RAM_REQ_VALID <= '1';
              remove_file_state <= wait_ram_request_filename;

            when wait_ram_request_filename =>
              if RAM_REQ_READY then
                RAM_REQ_VALID <= '0';
                RAM_RSP_READY <= '1';
                remove_file_state <= wait_ram_response_filename;
              end if;            

            when wait_ram_response_filename =>
              if RAM_RSP_VALID then
                filename <= RAM_RSP_RDATA;
                RAM_RSP_READY <= '0';
                remove_file_state <= search_for_filename;
              end if;

            when search_for_filename =>
              if metadata_block(sd_block_counter) = filename then
                remove_file_state <= remove_filename;
              elsif sd_block_counter /= C_SD_BLOCK_SIZE - 2 then
                sd_block_counter <= sd_block_counter + 2;
              else
                sd_block_counter <= 0;
                state <= idle;
                remove_file_state <= send_ram_request_filename;
                FILESYSTEM_RSP_VALID <= '1';
                FILESYSTEM_RSP_DATA <= C_ERROR_FILE_NOT_FOUND;
              end if;

            when remove_filename =>
              metadata_block(sd_block_counter) <= (others => '0');
              sd_block_counter <= sd_block_counter + 1;
              remove_file_state <= remove_file_address;
              
            when remove_file_address =>
              metadata_block(sd_block_counter) <= (others => '0');
              sd_block_counter <= 0;
              remove_file_state <= send_ram_request_filename;
              state <= synchronize_file_list;
              synchronize_metadata_state <= send_sd_write_request;
          end case;
          
        when synchronize_file_list =>
          case synchronize_metadata_state is
            when send_sd_write_request =>
              SD_REQ_VALID <= '1';
              SD_REQ_WRITE <= '1';
              SD_REQ_ADDR <= (others => '0');
              sd_block_counter <= 0;
              synchronize_metadata_state <= wait_sd_write_request;

            when wait_sd_write_request =>
              if SD_REQ_READY then
                SD_REQ_VALID <= '0';
                synchronize_metadata_state <= send_sd_transfer_request;
              end if;

            when send_sd_transfer_request =>
              SD_TRANSFER_REQ_VALID <= '1';
              SD_TRANSFER_REQ_WDATA <= metadata_block(sd_block_counter);
              synchronize_metadata_state <= wait_sd_transfer_request;
              
            when wait_sd_transfer_request =>
              if SD_TRANSFER_REQ_READY then
                SD_TRANSFER_REQ_VALID <= '0';
                SD_TRANSFER_RSP_READY <= '1';
                synchronize_metadata_state <= send_sd_transfer_response;
              end if;
              
            when send_sd_transfer_response =>
              if SD_TRANSFER_RSP_VALID then
                SD_TRANSFER_RSP_READY <= '0';
                if sd_block_counter /= C_SD_BLOCK_SIZE - 1 then
                  sd_block_counter <= sd_block_counter + 1;
                  synchronize_metadata_state <= send_sd_transfer_request;
                else
                  sd_block_counter <= 0;
                  synchronize_metadata_state <= wait_on_sd;
                end if;
              end if;

            when wait_on_sd =>
              if RETURN_VALUE = x"00000002" then
                FILESYSTEM_RSP_VALID <= '1';
                synchronize_metadata_state <= send_sd_write_request;
                state <= idle;
              end if;
          end case;
      end case;
    end if;
  end process;
end architecture rtl;
