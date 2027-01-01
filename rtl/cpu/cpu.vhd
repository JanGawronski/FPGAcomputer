library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity cpu is
  generic (
    G_RAM_ADDR_WIDTH : positive;
    G_DATA_WIDTH     : positive
    );
  port (
    CLOCK  : in  std_logic;
    RESET  : in  std_logic;
    CHAR   : out std_logic_vector(7 downto 0);
    
    CPU_REQ_VALID : in std_logic;
    CPU_REQ_DATA  : in std_logic_vector(G_RAM_ADDR_WIDTH - 1 downto 0);
    CPU_RSP_VALID : out std_logic;
    CPU_RSP_DATA  : out std_logic_vector(G_DATA_WIDTH - 1 downto 0);
    
    RAM_REQ_VALID : out std_logic;
    RAM_REQ_READY : in  std_logic;
    RAM_REQ_WRITE : out std_logic;
    RAM_REQ_ADDR  : out std_logic_vector(G_RAM_ADDR_WIDTH - 1 downto 0);
    RAM_REQ_WDATA : out std_logic_vector(G_DATA_WIDTH - 1 downto 0);
    RAM_RSP_VALID : in  std_logic;
    RAM_RSP_READY : out std_logic;
    RAM_RSP_RDATA : in  std_logic_vector(G_DATA_WIDTH - 1 downto 0);

    FILESYSTEM_REQ_VALID : out std_logic;
    FILESYSTEM_REQ_DATA  : out std_logic_vector(G_RAM_ADDR_WIDTH - 1 downto 0);
    FILESYSTEM_RSP_VALID : in  std_logic;
    FILESYSTEM_RSP_DATA  : in  std_logic_vector(G_DATA_WIDTH - 1 downto 0)
    );
end entity cpu;

architecture rtl of cpu is
  constant C_DATA_WIDTH_WIDTH : positive := 5;

  constant C_REGISTER_INDEX_WIDTH : positive := 8;
  constant C_REGISTER_COUNT : positive := 2 ** C_REGISTER_INDEX_WIDTH;
  subtype t_register is std_logic_vector(G_DATA_WIDTH - 1 downto 0);
  type t_registers is array (0 to C_REGISTER_COUNT - 1) of t_register;

  constant C_OPCODE_WIDTH : positive := 8;

  constant C_OPCODE_GROUP_WIDTH : positive := 4;
  subtype t_opcode_group is std_logic_vector(C_OPCODE_GROUP_WIDTH - 1 downto 0);

  constant C_OPCODE_INSTRUCTION_WIDTH : positive := C_OPCODE_WIDTH - C_OPCODE_GROUP_WIDTH;
  subtype t_opcode_instruction is std_logic_vector(C_OPCODE_INSTRUCTION_WIDTH - 1 downto 0);

  constant C_IMMEDIATE_VALUE_WIDTH : positive := G_DATA_WIDTH / 2;

  -- | OPCODE 8 bits | ARG REGISTER 8 bits | don't care 16 bits |
  constant C_OPCODE_OS_GROUP : t_opcode_group := x"0";
  
  constant C_OPCODE_HALT               : t_opcode_instruction := x"0";
  constant C_OPCODE_FILESYSTEM_REQUEST : t_opcode_instruction := x"1";
  constant C_OPCODE_FILESYSTEM_WAIT    : t_opcode_instruction := x"2";
  constant C_OPCODE_PRINT_CHAR         : t_opcode_instruction := x"3";
  
  -- | OPCODE 8 bits | RESULT REGISTER 8 bits | IMMEDIATE VALUE 16 bits |
  constant C_OPCODE_LOAD_IMMEDIATE_GROUP : t_opcode_group := x"1";

  constant C_OPCODE_LOAD_LOWER  : t_opcode_instruction := x"0";
  constant C_OPCODE_LOAD_HIGHER : t_opcode_instruction := x"1";

  -- | OPCODE 8 bits | RESULT REGISTER 8 bits | RAM ADDRESS REGISTER 8 bits | don't care 8 bits |
  constant C_OPCODE_RAM_GROUP : t_opcode_group := x"2";

  constant C_OPCODE_LOAD_ADDR   : t_opcode_instruction := x"0";
  constant C_OPCODE_STORE_ADDR  : t_opcode_instruction := x"1";

  -- | OPCODE 8 bits | RESULT REGISTER 8 bits | ARG1 REGISTER 8 bits | ARG2 REGISTER 8 bits |
  constant C_OPCODE_ALU_GROUP : t_opcode_group := x"3";

  constant C_OPCODE_ADD                 : t_opcode_instruction := x"0";
  constant C_OPCODE_SUB                 : t_opcode_instruction := x"1";
  constant C_OPCODE_XOR                 : t_opcode_instruction := x"2";
  constant C_OPCODE_OR                  : t_opcode_instruction := x"3";
  constant C_OPCODE_AND                 : t_opcode_instruction := x"4";
  constant C_OPCODE_SHIFT_LEFT          : t_opcode_instruction := x"5";
  constant C_OPCODE_SHIFT_RIGHT_LOGICAL : t_opcode_instruction := x"6";
  constant C_OPCODE_SHIFT_RIGHT_ARITH   : t_opcode_instruction := x"7";
  constant C_OPCODE_SET_LESS_THAN_S     : t_opcode_instruction := x"8";
  constant C_OPCODE_SET_LESS_THAN_U     : t_opcode_instruction := x"9";
  constant C_OPCODE_MUL_LOWER           : t_opcode_instruction := x"A";
  constant C_OPCODE_MUL_HIGHER_S        : t_opcode_instruction := x"B";
  constant C_OPCODE_MUL_HIGHER_U        : t_opcode_instruction := x"C";
  constant C_OPCODE_MUL_HIGHER_SU       : t_opcode_instruction := x"D";

  -- | OPCODE 8 bits | RETURN REGISTER 8 bits | DESTINATION REGISTER 8 bits | VALUE REGISTER 8 bits |
  constant C_OPCODE_JUMP_GROUP : t_opcode_group := x"5";

  constant C_OPCODE_JUMPIFZERO_RELATIVE : t_opcode_instruction := x"0";
  constant C_OPCODE_JUMPIFZERO_ABSOLUTE : t_opcode_instruction := x"1";
  
  constant C_FULL_REGISTER_BIT  : positive := G_DATA_WIDTH;
  constant C_HALF_REGISTER_BIT  : positive := G_DATA_WIDTH / 2;
  constant C_START_REGISTER_BIT : natural  := 0;

  type t_state is (
    prepare,
    idle,
    issue_fetch,
    wait_fetch,
    wait_fetch_receive,
    execute,
    wait_read,
    wait_read_receive,
    wait_write,
    wait_write_receive
    );

  signal general_purpose_registers : t_registers := (others => (others => '0'));
  attribute ramstyle : string;
  attribute ramstyle of general_purpose_registers : signal is "M20K";

  signal register1_index       : natural range 0 to C_REGISTER_COUNT - 1;
  signal register2_index       : natural range 0 to C_REGISTER_COUNT - 1;
  signal register1_value       : t_register;
  signal register2_value       : t_register;
  signal register_write_enable : std_logic := '0';
  signal register_write_index  : natural range 0 to C_REGISTER_COUNT - 1 := 0;
  signal register_write_value  : t_register := (others => '0');

  signal cleared_register : natural range 0 to C_REGISTER_COUNT := 0;
  signal next_instruction : std_logic_vector(G_DATA_WIDTH - 1 downto 0);

  signal instruction      : std_logic_vector(G_DATA_WIDTH - 1 downto 0) := (others => '0');

  signal state   : t_state := prepare;
  signal pointer : std_logic_vector(G_RAM_ADDR_WIDTH - 1 downto 0);

  function register_field(
    instruction_word : std_logic_vector(G_DATA_WIDTH - 1 downto 0);
    field            : natural
    ) return natural is
  begin
    return to_integer(unsigned(instruction_word(
      G_DATA_WIDTH - C_OPCODE_WIDTH - field * C_REGISTER_INDEX_WIDTH - 1 downto
      G_DATA_WIDTH - C_OPCODE_WIDTH - (field + 1) * C_REGISTER_INDEX_WIDTH)));
  end function;

begin
  next_instruction <= RAM_RSP_RDATA when state = wait_fetch_receive else instruction;

  with next_instruction(G_DATA_WIDTH - 1 downto G_DATA_WIDTH - C_OPCODE_GROUP_WIDTH) select register1_index <=
    register_field(next_instruction, 0) when C_OPCODE_OS_GROUP | C_OPCODE_LOAD_IMMEDIATE_GROUP,
    register_field(next_instruction, 1) when others;

  with next_instruction(G_DATA_WIDTH - 1 downto G_DATA_WIDTH - C_OPCODE_GROUP_WIDTH) select register2_index <=
    register_field(next_instruction, 0) when C_OPCODE_RAM_GROUP,
    register_field(next_instruction, 2) when others;

  process (CLOCK)
  begin
    if rising_edge(CLOCK) then
      if register_write_enable then
        general_purpose_registers(register_write_index) <= register_write_value;
      end if;
      register1_value <= general_purpose_registers(register1_index);
      register2_value <= general_purpose_registers(register2_index);
    end if;
  end process;

  process (CLOCK, RESET)
    variable v_opcode_group : std_logic_vector(C_OPCODE_GROUP_WIDTH - 1 downto 0);
    variable v_opcode_instruction : std_logic_vector(C_OPCODE_INSTRUCTION_WIDTH - 1 downto 0);
    variable v_arg_register : natural range 0 to C_REGISTER_COUNT - 1;
    variable v_result_register : natural range 0 to C_REGISTER_COUNT - 1;
    variable v_immediate_value : std_logic_vector(C_IMMEDIATE_VALUE_WIDTH - 1 downto 0);
    variable v_return_address_register : natural range 0 to C_REGISTER_COUNT - 1;
    variable v_multiplication_result : std_logic_vector(2 * G_DATA_WIDTH - 1 downto 0);
  begin
    if RESET then
      cleared_register          <= 0;
      register_write_enable     <= '0';
      instruction               <= (others => '0');
      state                     <= prepare;
      pointer                   <= (others => '0');
      CHAR                      <= (others => '0');
      
      CPU_RSP_VALID <= '0';
      CPU_RSP_DATA  <= (others => '0');

      RAM_REQ_VALID <= '0';
      RAM_REQ_WRITE <= '0';
      RAM_REQ_ADDR  <= (others => '0');
      RAM_REQ_WDATA <= (others => '0');
      RAM_RSP_READY <= '0';

      FILESYSTEM_REQ_VALID <= '0';
      FILESYSTEM_REQ_DATA  <= (others => '0');
    elsif rising_edge(CLOCK) then
      register_write_enable <= '0';
      case state is
        when prepare =>
          CPU_RSP_VALID <= '1';
          state <= idle;
          
        when idle =>
          if cleared_register < C_REGISTER_COUNT then
            register_write_enable <= '1';
            register_write_index  <= cleared_register;
            register_write_value  <= (others => '0');
            cleared_register <= cleared_register + 1;
          elsif CPU_REQ_VALID then
            cleared_register <= 0;
            CPU_RSP_VALID <= '0';
            state   <= issue_fetch;
            pointer <= CPU_REQ_DATA;
          end if;

        when issue_fetch =>
          CHAR <= (others => '0');
          RAM_REQ_VALID <= '1';
          RAM_REQ_ADDR  <= pointer;
          RAM_REQ_WRITE <= '0';
          pointer       <= std_logic_vector(unsigned(pointer) + 1);
          state         <= wait_fetch;

        when wait_fetch =>
          if RAM_REQ_READY then
            state <= wait_fetch_receive;
            RAM_RSP_READY <= '1';
            RAM_REQ_VALID <= '0';
          end if;

        when wait_fetch_receive =>
          if RAM_RSP_VALID then
            instruction   <= RAM_RSP_RDATA;
            state         <= execute;
            RAM_RSP_READY <= '0';
          end if;

        when execute =>
          v_opcode_group := instruction(G_DATA_WIDTH - 1 downto G_DATA_WIDTH - C_OPCODE_GROUP_WIDTH);
          v_opcode_instruction := instruction(G_DATA_WIDTH - C_OPCODE_GROUP_WIDTH - 1 downto G_DATA_WIDTH - C_OPCODE_WIDTH);

          case v_opcode_group is
            when C_OPCODE_OS_GROUP =>
              v_arg_register := register_field(instruction, 0);
              case v_opcode_instruction is
                when C_OPCODE_HALT =>
                  state <= idle;
                  CPU_RSP_VALID <= '1';
                  CPU_RSP_DATA <= register1_value;

                when C_OPCODE_FILESYSTEM_REQUEST =>
                  if FILESYSTEM_RSP_VALID then
                    FILESYSTEM_REQ_VALID <= '1';
                    FILESYSTEM_REQ_DATA  <= register1_value(G_RAM_ADDR_WIDTH - 1 downto 0);
                  else
                    FILESYSTEM_REQ_VALID <= '0';
                    state <= issue_fetch;
                  end if;
                  
                when C_OPCODE_FILESYSTEM_WAIT =>
                  if FILESYSTEM_RSP_VALID then
                    FILESYSTEM_REQ_VALID <= '0';
                    register_write_enable <= '1';
                    register_write_index  <= v_arg_register;
                    register_write_value  <= FILESYSTEM_RSP_DATA;
                    state <= issue_fetch;
                  end if;

                when C_OPCODE_PRINT_CHAR =>
                  CHAR <= register1_value(7 downto 0);
                  state <= issue_fetch;
                  
                when others =>
                  state <= issue_fetch;
              end case;

            when C_OPCODE_LOAD_IMMEDIATE_GROUP =>
              v_result_register := register_field(instruction, 0);
              v_immediate_value := instruction(G_DATA_WIDTH - C_OPCODE_WIDTH - C_REGISTER_INDEX_WIDTH - 1 downto
                                               G_DATA_WIDTH - C_OPCODE_WIDTH - C_REGISTER_INDEX_WIDTH - C_IMMEDIATE_VALUE_WIDTH);

              case v_opcode_instruction is

                when C_OPCODE_LOAD_LOWER =>
                  register_write_enable <= '1';
                  register_write_index  <= v_result_register;
                  register_write_value  <= register1_value(C_FULL_REGISTER_BIT - 1 downto C_HALF_REGISTER_BIT) & v_immediate_value;
                  state <= issue_fetch;

                when C_OPCODE_LOAD_HIGHER =>
                  register_write_enable <= '1';
                  register_write_index  <= v_result_register;
                  register_write_value  <= v_immediate_value & register1_value(C_HALF_REGISTER_BIT - 1 downto C_START_REGISTER_BIT);
                  state <= issue_fetch;

                when others =>
                  state <= issue_fetch;
              end case;

            when C_OPCODE_RAM_GROUP =>
              v_result_register := register_field(instruction, 0);

              case v_opcode_instruction is

                when C_OPCODE_LOAD_ADDR =>
                  RAM_REQ_VALID <= '1';
                  RAM_REQ_ADDR  <= register1_value(G_RAM_ADDR_WIDTH - 1 downto 0);
                  RAM_REQ_WRITE <= '0';
                  state         <= wait_read;

                when C_OPCODE_STORE_ADDR =>
                  RAM_REQ_VALID <= '1';
                  RAM_REQ_ADDR  <= register1_value(G_RAM_ADDR_WIDTH - 1 downto 0);
                  RAM_REQ_WDATA <= register2_value;
                  RAM_REQ_WRITE <= '1';
                  state         <= wait_write;

                when others =>
                  state <= issue_fetch;

              end case;

            when C_OPCODE_ALU_GROUP =>
              v_result_register := register_field(instruction, 0);

              case v_opcode_instruction is
                when C_OPCODE_ADD =>
                  register_write_enable <= '1';
                  register_write_index  <= v_result_register;
                  register_write_value  <= std_logic_vector(
                    unsigned(register1_value) +
                    unsigned(register2_value)
                    );
                  state <= issue_fetch;

                when C_OPCODE_SUB =>
                  register_write_enable <= '1';
                  register_write_index  <= v_result_register;
                  register_write_value  <= std_logic_vector(
                    unsigned(register1_value) -
                    unsigned(register2_value)
                    );
                  state <= issue_fetch;

                when C_OPCODE_XOR =>
                  register_write_enable <= '1';
                  register_write_index  <= v_result_register;
                  register_write_value  <= std_logic_vector(
                    unsigned(register1_value) xor
                    unsigned(register2_value)
                    );
                  state <= issue_fetch;

                when C_OPCODE_OR =>
                  register_write_enable <= '1';
                  register_write_index  <= v_result_register;
                  register_write_value  <= std_logic_vector(
                    unsigned(register1_value) or
                    unsigned(register2_value)
                    );
                  state <= issue_fetch;

                when C_OPCODE_AND =>
                  register_write_enable <= '1';
                  register_write_index  <= v_result_register;
                  register_write_value  <= std_logic_vector(
                    unsigned(register1_value) and
                    unsigned(register2_value)
                    );
                  state <= issue_fetch;

                when C_OPCODE_SHIFT_LEFT =>
                  register_write_enable <= '1';
                  register_write_index  <= v_result_register;
                  register_write_value  <= std_logic_vector(shift_left(
                    unsigned(register1_value),
                    to_integer(unsigned(register2_value(C_DATA_WIDTH_WIDTH - 1 downto 0)))
                    ));
                  state <= issue_fetch;

                when C_OPCODE_SHIFT_RIGHT_LOGICAL =>
                  register_write_enable <= '1';
                  register_write_index  <= v_result_register;
                  register_write_value  <= std_logic_vector(shift_right(
                    unsigned(register1_value),
                    to_integer(unsigned(register2_value(C_DATA_WIDTH_WIDTH - 1 downto 0)))
                    ));
                  state <= issue_fetch;

                when C_OPCODE_SHIFT_RIGHT_ARITH =>
                  register_write_enable <= '1';
                  register_write_index  <= v_result_register;
                  register_write_value  <= std_logic_vector(shift_right(
                    signed(register1_value),
                    to_integer(unsigned(register2_value(C_DATA_WIDTH_WIDTH - 1 downto 0)))
                    ));
                  state <= issue_fetch;

                when C_OPCODE_SET_LESS_THAN_S =>
                  register_write_enable <= '1';
                  register_write_index  <= v_result_register;
                  if signed(register1_value) <
                    signed(register2_value) then
                    register_write_value  <= std_logic_vector(to_unsigned(1, G_DATA_WIDTH));
                  else
                    register_write_value  <= std_logic_vector(to_unsigned(0, G_DATA_WIDTH));
                  end if;
                  state <= issue_fetch;

                when C_OPCODE_SET_LESS_THAN_U =>
                  register_write_enable <= '1';
                  register_write_index  <= v_result_register;
                  if unsigned(register1_value) <
                    unsigned(register2_value) then
                    register_write_value  <= std_logic_vector(to_unsigned(1, G_DATA_WIDTH));
                  else
                    register_write_value  <= std_logic_vector(to_unsigned(0, G_DATA_WIDTH));
                  end if;
                  state <= issue_fetch;

                when C_OPCODE_MUL_LOWER =>
                  v_multiplication_result := std_logic_vector(
                    unsigned(register1_value) *
                    unsigned(register2_value)
                    );
                  register_write_enable <= '1';
                  register_write_index  <= v_result_register;
                  register_write_value  <= v_multiplication_result(G_DATA_WIDTH - 1 downto 0);
                  state <= issue_fetch;

                when C_OPCODE_MUL_HIGHER_S =>
                  v_multiplication_result := std_logic_vector(
                    signed(register1_value) *
                    signed(register2_value)
                    );
                  register_write_enable <= '1';
                  register_write_index  <= v_result_register;
                  register_write_value  <= v_multiplication_result(2 * G_DATA_WIDTH - 1 downto G_DATA_WIDTH);
                  state <= issue_fetch;

                when C_OPCODE_MUL_HIGHER_U =>
                  v_multiplication_result := std_logic_vector(
                    unsigned(register1_value) *
                    unsigned(register2_value)
                    );
                  register_write_enable <= '1';
                  register_write_index  <= v_result_register;
                  register_write_value  <= v_multiplication_result(2 * G_DATA_WIDTH - 1 downto G_DATA_WIDTH);
                  state <= issue_fetch;

                when C_OPCODE_MUL_HIGHER_SU =>
                  v_multiplication_result := std_logic_vector(
                    resize(
                      signed(register1_value) *
                      signed('0' & register2_value),
                      2 * G_DATA_WIDTH)
                    );
                  register_write_enable <= '1';
                  register_write_index  <= v_result_register;
                  register_write_value  <= v_multiplication_result(2 * G_DATA_WIDTH - 1 downto G_DATA_WIDTH);
                  state <= issue_fetch;

                when others =>
                  state <= issue_fetch;
              end case;

            when C_OPCODE_JUMP_GROUP =>
              v_return_address_register := register_field(instruction, 0);

              case v_opcode_instruction is
                when C_OPCODE_JUMPIFZERO_RELATIVE =>
                  if unsigned(register2_value) = to_unsigned(0, G_DATA_WIDTH) then
                    pointer <= std_logic_vector(
                      unsigned(pointer) - to_unsigned(1, G_RAM_ADDR_WIDTH) +
                      unsigned(register1_value(G_RAM_ADDR_WIDTH - 1 downto 0))
                      );
                    register_write_enable <= '1';
                    register_write_index  <= v_return_address_register;
                    register_write_value  <= std_logic_vector(resize(unsigned(pointer), G_DATA_WIDTH));
                  end if;
                  state <= issue_fetch;

                when C_OPCODE_JUMPIFZERO_ABSOLUTE =>
                  if unsigned(register2_value) = to_unsigned(0, G_DATA_WIDTH) then
                    pointer <= register1_value(G_RAM_ADDR_WIDTH - 1 downto 0);
                    register_write_enable <= '1';
                    register_write_index  <= v_return_address_register;
                    register_write_value  <= std_logic_vector(resize(unsigned(pointer), G_DATA_WIDTH));
                  end if;
                  state <= issue_fetch;

                when others =>
                  state <= issue_fetch;
              end case;

            when others =>
              state <= issue_fetch;
          end case;

        when wait_read =>
          if RAM_REQ_READY then
            state <= wait_read_receive;
            RAM_RSP_READY <= '1';
            RAM_REQ_VALID <= '0';
          end if;

        when wait_read_receive =>
          if RAM_RSP_VALID then
            register_write_enable <= '1';
            register_write_index  <= register_field(instruction, 0);
            register_write_value  <= RAM_RSP_RDATA;
            state         <= issue_fetch;
            RAM_RSP_READY <= '0';
          end if;

        when wait_write =>
          if RAM_REQ_READY then
            state <= wait_write_receive;
            RAM_RSP_READY <= '1';
            RAM_REQ_VALID <= '0';
          end if;

        when wait_write_receive =>
          if RAM_RSP_VALID then
            state         <= issue_fetch;
            RAM_RSP_READY <= '0';
          end if;
      end case;
    end if;
  end process;
end architecture rtl;
