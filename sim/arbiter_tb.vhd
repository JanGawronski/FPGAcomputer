library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

-- Several clients use the RAM and the file system at the same time. Every client
-- checks that it gets its own data and that it doesn't wait longer than one
-- access of each other client.
entity arbiter_tb is
  generic (
    G_ACCESSES : positive := 2000
    );
end entity arbiter_tb;

architecture sim of arbiter_tb is
  constant C_WIDTH              : positive := 32;
  constant C_RAM_CLIENTS        : positive := 4;
  constant C_FILESYSTEM_CLIENTS : positive := 3;
  constant C_REGION             : positive := 64; -- RAM words of one client
  constant C_RAM_ADDR_WIDTH     : positive := 8;  -- C_RAM_CLIENTS * C_REGION words
  constant C_FILESYSTEM_CYCLES  : positive := 9;
  constant C_RAM_MAX_WAIT        : positive := 3 * C_RAM_CLIENTS;
  constant C_FILESYSTEM_MAX_WAIT : positive := (C_FILESYSTEM_CYCLES + 5) * (C_FILESYSTEM_CLIENTS - 1);

  subtype t_word is std_logic_vector(C_WIDTH - 1 downto 0);
  type t_words is array (natural range <>) of t_word;

  signal clock : std_logic := '0';
  signal reset : std_logic := '1';

  signal req_valid, req_ready, req_write, rsp_valid, rsp_ready : std_logic_vector(C_RAM_CLIENTS - 1 downto 0) := (others => '0');
  signal req_addr, req_wdata, rsp_rdata : std_logic_vector(C_RAM_CLIENTS * C_WIDTH - 1 downto 0) := (others => '0');

  signal ram_req_valid, ram_req_ready, ram_req_write, ram_rsp_valid, ram_rsp_ready : std_logic;
  signal ram_req_addr, ram_req_wdata, ram_rsp_rdata : t_word;

  signal fs_req_valid, fs_rsp_valid : std_logic_vector(C_FILESYSTEM_CLIENTS - 1 downto 0) := (others => '0');
  signal fs_req_data, fs_rsp_data   : std_logic_vector(C_FILESYSTEM_CLIENTS * C_WIDTH - 1 downto 0) := (others => '0');

  signal filesystem_req_valid : std_logic;
  signal filesystem_req_data  : t_word;
  signal filesystem_rsp_valid : std_logic := '0';
  signal filesystem_rsp_data  : t_word := (others => '0');

  signal ram_done : std_logic_vector(C_RAM_CLIENTS - 1 downto 0) := (others => '0');
  signal fs_done  : std_logic_vector(C_FILESYSTEM_CLIENTS - 1 downto 0) := (others => '0');

  -- Simple generator of repeatable pseudo-random numbers.
  procedure next_random(variable state : inout unsigned(31 downto 0)) is
  begin
    state := state xor shift_left(state, 13);
    state := state xor shift_right(state, 17);
    state := state xor shift_left(state, 5);
  end procedure;
begin
  clock <= not clock after 10 ns;
  reset <= '0' after 95 ns;

  ram_arbiter : entity work.ram_arbiter
    generic map (G_CLIENTS => C_RAM_CLIENTS, G_ADDR_WIDTH => C_WIDTH, G_DATA_WIDTH => C_WIDTH)
    port map (
      CLOCK => clock, RESET => reset,
      C_REQ_VALID => req_valid, C_REQ_READY => req_ready, C_REQ_WRITE => req_write,
      C_REQ_ADDR => req_addr, C_REQ_WDATA => req_wdata,
      C_RSP_VALID => rsp_valid, C_RSP_READY => rsp_ready, C_RSP_RDATA => rsp_rdata,
      RAM_REQ_VALID => ram_req_valid, RAM_REQ_READY => ram_req_ready, RAM_REQ_WRITE => ram_req_write,
      RAM_REQ_ADDR => ram_req_addr, RAM_REQ_WDATA => ram_req_wdata,
      RAM_RSP_VALID => ram_rsp_valid, RAM_RSP_READY => ram_rsp_ready, RAM_RSP_RDATA => ram_rsp_rdata
      );

  ram : entity work.on_chip_ram
    generic map (G_ADDR_WIDTH => C_RAM_ADDR_WIDTH, G_DATA_WIDTH => C_WIDTH)
    port map (
      CLOCK => clock, RESET => reset,
      RAM_REQ_VALID => ram_req_valid, RAM_REQ_READY => ram_req_ready, RAM_REQ_WRITE => ram_req_write,
      RAM_REQ_ADDR => ram_req_addr(C_RAM_ADDR_WIDTH - 1 downto 0), RAM_REQ_WDATA => ram_req_wdata,
      RAM_RSP_VALID => ram_rsp_valid, RAM_RSP_READY => ram_rsp_ready, RAM_RSP_RDATA => ram_rsp_rdata
      );

  filesystem_arbiter : entity work.filesystem_arbiter
    generic map (G_CLIENTS => C_FILESYSTEM_CLIENTS, G_RAM_ADDR_WIDTH => C_WIDTH, G_DATA_WIDTH => C_WIDTH)
    port map (
      CLOCK => clock, RESET => reset,
      C_REQ_VALID => fs_req_valid, C_REQ_DATA => fs_req_data,
      C_RSP_VALID => fs_rsp_valid, C_RSP_DATA => fs_rsp_data,
      FILESYSTEM_REQ_VALID => filesystem_req_valid, FILESYSTEM_REQ_DATA => filesystem_req_data,
      FILESYSTEM_RSP_VALID => filesystem_rsp_valid, FILESYSTEM_RSP_DATA => filesystem_rsp_data
      );

  ram_clients : for client in 0 to C_RAM_CLIENTS - 1 generate
    process
      variable random  : unsigned(31 downto 0) := to_unsigned(16#1234567# + client * 7919, 32);
      variable memory  : t_words(0 to C_REGION - 1) := (others => (others => '0'));
      variable word    : natural;
      variable writing : boolean;
      variable waiting : natural;
      variable longest : natural := 0;
    begin
      wait until rising_edge(clock) and reset = '0';
      for access_number in 0 to C_REGION + G_ACCESSES - 1 loop
        next_random(random);
        -- First fill the whole region, then read and write in random order.
        writing := access_number < C_REGION or random(20) = '1';
        word    := access_number when access_number < C_REGION else to_integer(random(13 downto 8));
        req_valid(client) <= '1';
        req_write(client) <= '1' when writing else '0';
        req_addr((client + 1) * C_WIDTH - 1 downto client * C_WIDTH)  <= std_logic_vector(to_unsigned(client * C_REGION + word, C_WIDTH));
        req_wdata((client + 1) * C_WIDTH - 1 downto client * C_WIDTH) <= std_logic_vector(random);
        waiting := 0;
        loop
          wait until rising_edge(clock);
          exit when req_ready(client) = '1';
          waiting := waiting + 1;
        end loop;
        longest := maximum(longest, waiting);
        req_valid(client) <= '0';
        rsp_ready(client) <= '1';
        wait until rising_edge(clock) and rsp_valid(client) = '1';
        rsp_ready(client) <= '0';
        if writing then
          memory(word) := std_logic_vector(random);
        else
          assert rsp_rdata((client + 1) * C_WIDTH - 1 downto client * C_WIDTH) = memory(word)
            report "RAM client " & integer'image(client) & " got wrong data" severity failure;
        end if;
        next_random(random);
        for i in 1 to to_integer(random(9 downto 8)) loop
          wait until rising_edge(clock);
        end loop;
      end loop;
      assert longest <= C_RAM_MAX_WAIT
        report "RAM client " & integer'image(client) & " waited " & integer'image(longest) & " cycles" severity failure;
      report "RAM client " & integer'image(client) & ": longest wait " & integer'image(longest) & " cycles";
      ram_done(client) <= '1';
      wait;
    end process;
  end generate;

  -- Answers every request with its inverted data.
  filesystem_model : process
    variable data : t_word;
  begin
    wait until rising_edge(clock) and reset = '0';
    for i in 1 to 50 loop
      wait until rising_edge(clock); -- the file system reads the file list first
    end loop;
    filesystem_rsp_valid <= '1';
    loop
      wait until rising_edge(clock) and filesystem_req_valid = '1';
      data := filesystem_req_data;
      filesystem_rsp_valid <= '0';
      filesystem_rsp_data  <= (others => '0');
      for i in 1 to C_FILESYSTEM_CYCLES loop
        wait until rising_edge(clock);
      end loop;
      filesystem_rsp_valid <= '1';
      filesystem_rsp_data  <= not data;
      wait until rising_edge(clock);
    end loop;
  end process;

  filesystem_clients : for client in 0 to C_FILESYSTEM_CLIENTS - 1 generate
    process
      variable random  : unsigned(31 downto 0) := to_unsigned(16#7654321# + client * 104729, 32);
      variable waiting : natural;
      variable longest : natural := 0;
    begin
      for request in 1 to G_ACCESSES loop
        next_random(random);
        wait until rising_edge(clock) and fs_rsp_valid(client) = '1';
        fs_req_valid(client) <= '1';
        fs_req_data((client + 1) * C_WIDTH - 1 downto client * C_WIDTH) <= std_logic_vector(random);
        waiting := 0;
        loop
          wait until rising_edge(clock);
          exit when fs_rsp_valid(client) = '0';
          waiting := waiting + 1;
        end loop;
        longest := maximum(longest, waiting);
        fs_req_valid(client) <= '0';
        -- Read the result late, when the other clients have already sent their requests.
        for i in 1 to C_FILESYSTEM_CYCLES + to_integer(random(12 downto 8)) loop
          wait until rising_edge(clock);
        end loop;
        while fs_rsp_valid(client) = '0' loop
          wait until rising_edge(clock);
        end loop;
        assert fs_rsp_data((client + 1) * C_WIDTH - 1 downto client * C_WIDTH) = not std_logic_vector(random)
          report "file system client " & integer'image(client) & " got a wrong result" severity failure;
      end loop;
      assert longest <= C_FILESYSTEM_MAX_WAIT
        report "file system client " & integer'image(client) & " waited " & integer'image(longest) & " cycles" severity failure;
      report "file system client " & integer'image(client) & ": longest wait " & integer'image(longest) & " cycles";
      fs_done(client) <= '1';
      wait;
    end process;
  end generate;

  process
  begin
    wait until (and ram_done) = '1' and (and fs_done) = '1' for 20 ms;
    assert (and ram_done) = '1' and (and fs_done) = '1' report "a client stopped getting answers" severity failure;
    report "all clients finished";
    finish;
  end process;
end architecture sim;
