library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity assembler is
  generic (
    G_RAM_ADDR_WIDTH : positive;
    G_DATA_WIDTH     : positive
    );
  port (
    CLOCK  : in  std_logic;
    RESET  : in  std_logic;

    ASSEMBLER_REQ_VALID : in  std_logic;
    ASSEMBLER_REQ_DATA  : in  std_logic_vector(G_RAM_ADDR_WIDTH - 1 downto 0);
    ASSEMBLER_RSP_VALID : out std_logic;
    ASSEMBLER_RSP_DATA  : out std_logic_vector(G_DATA_WIDTH - 1 downto 0);

    RAM_REQ_VALID : out std_logic;
    RAM_REQ_READY : in  std_logic;
    RAM_REQ_WRITE : out std_logic;
    RAM_REQ_ADDR  : out std_logic_vector(G_RAM_ADDR_WIDTH - 1 downto 0);
    RAM_REQ_WDATA : out std_logic_vector(G_DATA_WIDTH - 1 downto 0);
    RAM_RSP_VALID : in  std_logic;
    RAM_RSP_READY : out std_logic;
    RAM_RSP_RDATA : in  std_logic_vector(G_DATA_WIDTH - 1 downto 0)
    );
end entity assembler;

architecture rtl of assembler is
  constant C_CODE_ADDRESS : natural  := 1000;
  constant C_BLOCK_SIZE   : positive := 128;
  constant C_SOURCE_SIZE  : positive := 4 * C_BLOCK_SIZE;

  constant C_ERROR_PREFIX : std_logic_vector(G_DATA_WIDTH - 13 downto 0) := x"20000";

  subtype t_char is std_logic_vector(7 downto 0);

  constant C_NUL       : t_char := x"00";
  constant C_TAB       : t_char := x"09";
  constant C_LF        : t_char := x"0A";
  constant C_CR        : t_char := x"0D";
  constant C_SPACE     : t_char := x"20";
  constant C_HASH      : t_char := x"23";
  constant C_COMMA     : t_char := x"2C";
  constant C_MINUS     : t_char := x"2D";
  constant C_SEMICOLON : t_char := x"3B";
  constant C_LETTER_R  : t_char := x"52";
  constant C_LETTER_X  : t_char := x"58";

  constant C_MNEMONIC_LENGTH : positive := 9;
  subtype t_mnemonic is std_logic_vector(8 * C_MNEMONIC_LENGTH - 1 downto 0);

  function mnemonic_name(name : string) return t_mnemonic is
    variable result : t_mnemonic := (others => '0');
  begin
    for i in name'range loop
      result := result(result'high - 8 downto 0) & std_logic_vector(to_unsigned(character'pos(name(i)), 8));
    end loop;
    return result;
  end function;

  type t_immediate is (
    no_immediate,
    immediate_16,
    immediate_32,
    data_word
    );

  type t_instruction is record
    name           : t_mnemonic;
    opcode         : std_logic_vector(7 downto 0);
    register_count : natural range 0 to 3;
    immediate      : t_immediate;
  end record;

  type t_instructions is array (natural range <>) of t_instruction;

  constant C_INSTRUCTIONS : t_instructions := (
    (mnemonic_name("HALT"),      x"00", 1, no_immediate),
    (mnemonic_name("FSREQ"),     x"01", 1, no_immediate),
    (mnemonic_name("FSWAIT"),    x"02", 1, no_immediate),
    (mnemonic_name("PRINTCHAR"), x"03", 1, no_immediate),
    (mnemonic_name("LLO"),       x"10", 1, immediate_16),
    (mnemonic_name("LHI"),       x"11", 1, immediate_16),
    (mnemonic_name("LI"),        x"10", 1, immediate_32),
    (mnemonic_name("LOAD"),      x"20", 2, no_immediate),
    (mnemonic_name("STORE"),     x"21", 2, no_immediate),
    (mnemonic_name("ADD"),       x"30", 3, no_immediate),
    (mnemonic_name("SUB"),       x"31", 3, no_immediate),
    (mnemonic_name("XOR"),       x"32", 3, no_immediate),
    (mnemonic_name("OR"),        x"33", 3, no_immediate),
    (mnemonic_name("AND"),       x"34", 3, no_immediate),
    (mnemonic_name("SLL"),       x"35", 3, no_immediate),
    (mnemonic_name("SRL"),       x"36", 3, no_immediate),
    (mnemonic_name("SRA"),       x"37", 3, no_immediate),
    (mnemonic_name("SLTS"),      x"38", 3, no_immediate),
    (mnemonic_name("SLTU"),      x"39", 3, no_immediate),
    (mnemonic_name("MUL"),       x"3A", 3, no_immediate),
    (mnemonic_name("MULH"),      x"3B", 3, no_immediate),
    (mnemonic_name("MULHU"),     x"3C", 3, no_immediate),
    (mnemonic_name("MULHSU"),    x"3D", 3, no_immediate),
    (mnemonic_name("JZREL"),     x"50", 3, no_immediate),
    (mnemonic_name("JZABS"),     x"51", 3, no_immediate),
    (mnemonic_name("WORD"),      x"00", 0, data_word)
    );

  type t_state is (
    idle,
    get_character,
    send_ram_request_source,
    wait_ram_request_source,
    wait_ram_response_source,
    parse_character,
    find_instruction,
    encode_instruction,
    send_ram_request_code,
    wait_ram_request_code,
    wait_ram_response_code,
    end_line,
    finish,
    fail
    );
  signal state : t_state := idle;

  type t_parsing_state is (
    line_start,
    read_mnemonic,
    operand_start,
    read_register,
    read_number,
    operand_end,
    line_end
    );
  signal parsing_state : t_parsing_state := line_start;

  signal source_address : unsigned(G_RAM_ADDR_WIDTH - 1 downto 0) := (others => '0');
  signal source_index   : natural range 0 to C_SOURCE_SIZE := 0;
  signal source_word    : std_logic_vector(G_DATA_WIDTH - 1 downto 0) := (others => '0');
  signal source_ready   : boolean := false;
  signal char           : t_char := (others => '0');

  type t_line_number is array (0 to 2) of unsigned(3 downto 0);
  signal line_number : t_line_number := (others => (others => '0'));

  signal mnemonic          : t_mnemonic := (others => '0');
  signal instruction_index : natural range 0 to C_INSTRUCTIONS'length - 1 := 0;

  signal operand_count : natural range 0 to 4 := 0;
  signal comma_read    : boolean := false;
  signal number        : unsigned(31 downto 0) := (others => '0');
  signal digit_count   : natural range 0 to 2 := 0;
  signal hexadecimal   : boolean := false;
  signal negative      : boolean := false;

  signal code_word       : std_logic_vector(31 downto 0) := (others => '0');
  signal code_index      : natural range 0 to C_BLOCK_SIZE := 0;
  signal is_lower_half   : boolean := false;
  signal is_filling_rest : boolean := false;
begin
  process (CLOCK, RESET)
    variable v_instruction    : t_instruction;
    variable v_is_blank       : boolean;
    variable v_is_line_end    : boolean;
    variable v_is_letter      : boolean;
    variable v_is_digit       : boolean;
    variable v_digit          : unsigned(3 downto 0);
    variable v_next_number    : unsigned(35 downto 0);
    variable v_operand_count  : natural range 0 to 4;
  begin
    if RESET then
      state <= idle;
      ASSEMBLER_RSP_VALID <= '0';
      ASSEMBLER_RSP_DATA  <= (others => '0');
      RAM_REQ_VALID <= '0';
      RAM_REQ_WRITE <= '0';
      RAM_REQ_ADDR  <= (others => '0');
      RAM_REQ_WDATA <= (others => '0');
      RAM_RSP_READY <= '0';
    elsif rising_edge(CLOCK) then
      v_instruction := C_INSTRUCTIONS(instruction_index);

      case state is
        when idle =>
          ASSEMBLER_RSP_VALID <= '1';
          if ASSEMBLER_REQ_VALID then
            ASSEMBLER_RSP_VALID <= '0';
            source_address  <= unsigned(ASSEMBLER_REQ_DATA);
            source_index    <= 0;
            source_ready    <= false;
            line_number     <= (x"0", x"0", x"1");
            code_index      <= 0;
            is_lower_half   <= false;
            is_filling_rest <= false;
            parsing_state   <= line_start;
            state           <= get_character;
          end if;

        when get_character =>
          if source_index = C_SOURCE_SIZE then
            char  <= C_NUL;
            state <= parse_character;
          elsif source_index mod 4 = 0 and not source_ready then
            state <= send_ram_request_source;
          else
            char <= source_word(G_DATA_WIDTH - 1 downto G_DATA_WIDTH - 8);
            if unsigned(source_word(G_DATA_WIDTH - 1 downto G_DATA_WIDTH - 8)) >= x"61" and
              unsigned(source_word(G_DATA_WIDTH - 1 downto G_DATA_WIDTH - 8)) <= x"7A" then
              char(5) <= '0';
            end if;
            source_word  <= source_word(G_DATA_WIDTH - 9 downto 0) & C_NUL;
            source_ready <= false;
            source_index <= source_index + 1;
            state <= parse_character;
          end if;

        when send_ram_request_source =>
          RAM_REQ_VALID <= '1';
          RAM_REQ_WRITE <= '0';
          RAM_REQ_ADDR  <= std_logic_vector(source_address + source_index / 4);
          state <= wait_ram_request_source;

        when wait_ram_request_source =>
          if RAM_REQ_READY then
            RAM_REQ_VALID <= '0';
            RAM_RSP_READY <= '1';
            state <= wait_ram_response_source;
          end if;

        when wait_ram_response_source =>
          if RAM_RSP_VALID then
            RAM_RSP_READY <= '0';
            source_word   <= RAM_RSP_RDATA;
            source_ready  <= true;
            state <= get_character;
          end if;

        when parse_character =>
          v_is_blank    := char = C_SPACE or char = C_TAB or char = C_CR;
          v_is_line_end := char = C_LF or char = C_NUL or char = C_SEMICOLON or char = C_HASH;
          v_is_letter   := unsigned(char) >= x"41" and unsigned(char) <= x"5A";

          v_is_digit := unsigned(char) >= x"30" and unsigned(char) <= x"39";
          v_digit    := unsigned(char(3 downto 0));
          if hexadecimal and unsigned(char) >= x"41" and unsigned(char) <= x"46" then
            v_is_digit := true;
            v_digit    := unsigned(char(3 downto 0)) + 9;
          end if;

          if hexadecimal then
            v_next_number := number & v_digit;
          else
            v_next_number := shift_left(resize(number, 36), 3) + shift_left(resize(number, 36), 1) + v_digit;
          end if;

          case parsing_state is
            when line_start =>
              mnemonic      <= (others => '0');
              operand_count <= 0;
              comma_read    <= false;
              if v_is_line_end then
                parsing_state <= line_end;
              elsif v_is_blank then
                state <= get_character;
              elsif v_is_letter then
                parsing_state <= read_mnemonic;
              else
                state <= fail;
              end if;

            when read_mnemonic =>
              if v_is_letter then
                mnemonic <= mnemonic(mnemonic'high - 8 downto 0) & char;
                state <= fail
                         when mnemonic(mnemonic'high downto mnemonic'high - 7) /= C_NUL
                         else get_character;
              elsif v_is_blank or v_is_line_end then
                instruction_index <= 0;
                state <= find_instruction;
              else
                state <= fail;
              end if;

            when operand_start =>
              number      <= (others => '0');
              digit_count <= 0;
              hexadecimal <= false;
              negative    <= false;
              if v_is_blank then
                state <= get_character;
              elsif v_is_line_end and not comma_read then
                state <= encode_instruction;
              elsif operand_count < v_instruction.register_count then
                parsing_state <= read_register;
                state <= get_character when char = C_LETTER_R else fail;
              elsif operand_count = v_instruction.register_count and v_instruction.immediate /= no_immediate then
                parsing_state <= read_number;
                if char = C_MINUS then
                  negative <= true;
                  state <= get_character;
                end if;
              else
                state <= fail;
              end if;

            when read_register =>
              if v_is_digit then
                number      <= v_next_number(31 downto 0);
                digit_count <= 1;
                state <= fail when v_next_number > 255 else get_character;
              elsif digit_count = 0 then
                state <= fail;
              else
                case operand_count is
                  when 0      => code_word(23 downto 16) <= std_logic_vector(number(7 downto 0));
                  when 1      => code_word(15 downto 8)  <= std_logic_vector(number(7 downto 0));
                  when others => code_word(7 downto 0)   <= std_logic_vector(number(7 downto 0));
                end case;
                operand_count <= operand_count + 1;
                parsing_state <= operand_end;
              end if;

            when read_number =>
              if v_is_digit then
                number <= v_next_number(31 downto 0);
                if digit_count /= 2 then
                  digit_count <= digit_count + 1;
                end if;
                state <= fail
                         when v_next_number(35 downto 32) /= 0 or (not hexadecimal and digit_count /= 0 and number = 0)
                         else get_character;
              elsif char = C_LETTER_X and not hexadecimal and digit_count = 1 and number = 0 then
                hexadecimal <= true;
                digit_count <= 0;
                state <= get_character;
              elsif digit_count = 0 or (negative and number > x"80000000") then
                state <= fail;
              else
                if negative then
                  number <= not number + 1;
                end if;
                operand_count <= operand_count + 1;
                parsing_state <= operand_end;
              end if;

            when operand_end =>
              comma_read <= false;
              if v_is_blank then
                state <= get_character;
              elsif v_is_line_end then
                state <= encode_instruction;
              elsif char = C_COMMA then
                comma_read    <= true;
                parsing_state <= operand_start;
                state <= get_character;
              else
                state <= fail;
              end if;

            when line_end =>
              state <= end_line when char = C_LF or char = C_NUL else get_character;
          end case;

        when find_instruction =>
          code_word     <= v_instruction.opcode & x"000000";
          parsing_state <= operand_start;
          if v_instruction.name = mnemonic then
            state <= parse_character;
          elsif instruction_index = C_INSTRUCTIONS'length - 1 then
            state <= fail;
          else
            instruction_index <= instruction_index + 1;
          end if;

        when encode_instruction =>
          v_operand_count := v_instruction.register_count;
          if v_instruction.immediate /= no_immediate then
            v_operand_count := v_operand_count + 1;
          end if;

          parsing_state <= line_end;
          state <= send_ram_request_code
                   when operand_count = v_operand_count or (operand_count = 0 and v_instruction.opcode = x"00" and v_instruction.immediate = no_immediate)
                   else fail;

          case v_instruction.immediate is
            when no_immediate =>
            when immediate_16 =>
              code_word(15 downto 0) <= std_logic_vector(number(15 downto 0));
              if number(31 downto 16) /= 0 then
                state <= fail;
              end if;
            when immediate_32 =>
              code_word(15 downto 0) <= std_logic_vector(number(15 downto 0));
              is_lower_half <= true;
            when data_word =>
              code_word <= std_logic_vector(number);
          end case;

        when send_ram_request_code =>
          RAM_REQ_VALID <= '1';
          RAM_REQ_WRITE <= '1';
          RAM_REQ_ADDR  <= std_logic_vector(to_unsigned(C_CODE_ADDRESS + code_index, G_RAM_ADDR_WIDTH));
          RAM_REQ_WDATA <= code_word;
          state <= wait_ram_request_code;

        when wait_ram_request_code =>
          if RAM_REQ_READY then
            RAM_REQ_VALID <= '0';
            RAM_RSP_READY <= '1';
            state <= wait_ram_response_code;
          end if;

        when wait_ram_response_code =>
          if RAM_RSP_VALID then
            RAM_RSP_READY <= '0';
            code_index    <= code_index + 1;
            if is_lower_half then
              is_lower_half <= false;
              code_word(31 downto 24) <= x"11";
              code_word(15 downto 0)  <= std_logic_vector(number(31 downto 16));
              state <= send_ram_request_code;
            elsif is_filling_rest then
              state <= end_line;
            else
              state <= parse_character;
            end if;
          end if;

        when end_line =>
          if char = C_NUL then
            code_word       <= (others => '0');
            is_filling_rest <= true;
            state <= finish when code_index = C_BLOCK_SIZE else send_ram_request_code;
          else
            if line_number(2) /= 9 then
              line_number(2) <= line_number(2) + 1;
            else
              line_number(2) <= x"0";
              if line_number(1) /= 9 then
                line_number(1) <= line_number(1) + 1;
              else
                line_number(1) <= x"0";
                line_number(0) <= line_number(0) + 1;
              end if;
            end if;
            parsing_state <= line_start;
            state <= get_character;
          end if;

        when finish =>
          ASSEMBLER_RSP_VALID <= '1';
          ASSEMBLER_RSP_DATA  <= std_logic_vector(to_unsigned(C_CODE_ADDRESS, G_DATA_WIDTH));
          state <= idle;

        when fail =>
          ASSEMBLER_RSP_VALID <= '1';
          ASSEMBLER_RSP_DATA  <= C_ERROR_PREFIX & std_logic_vector(line_number(0)) &
                                 std_logic_vector(line_number(1)) & std_logic_vector(line_number(2));
          state <= idle;
      end case;
    end if;
  end process;
end architecture rtl;
