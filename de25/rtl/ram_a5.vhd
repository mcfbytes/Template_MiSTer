-- SPDX-License-Identifier: GPL-3.0-or-later
--------------------------------------------------------------------------------
-- ram_a5.vhd -- MiSTer's RAM wrapper entities for the DE25-Nano (de25/README.md, "Porting a core")
--
-- This program is free software; you can redistribute it and/or modify it under
-- the terms of the GNU General Public License as published by the Free Software
-- Foundation; either version 3 of the License, or (at your option) any later
-- version. It is distributed WITHOUT ANY WARRANTY; see <https://www.gnu.org/licenses/>.
--
-- The entities MiSTer cores carry in rtl/dpram.vhd (spram, spram_sz, dpram, dpram_dif, dpram_difclk), with their
-- names, generics, ports and port defaults, on the M20K cores of ram_a5.sv (what each does, and where it differs
-- from the altsyncram original, is there). A DE25 core's files_de25.qip lists this file and ram_a5.sv in place of
-- its own dpram.vhd.
--------------------------------------------------------------------------------

LIBRARY ieee;
USE ieee.std_logic_1164.all;

ENTITY spram_sz IS
	generic (
		addr_width    : integer := 8;
		data_width    : integer := 8;
		numwords      : integer := 2**8;
		mem_init_file : string := " ";
		mem_name      : string := "MEM"
	);
	PORT (
		clock   : in  STD_LOGIC;
		address : in  STD_LOGIC_VECTOR (addr_width-1 DOWNTO 0);
		data    : in  STD_LOGIC_VECTOR (data_width-1 DOWNTO 0) := (others => '0');
		enable  : in  STD_LOGIC := '1';
		wren    : in  STD_LOGIC := '0';
		q       : out STD_LOGIC_VECTOR (data_width-1 DOWNTO 0);
		cs      : in  std_logic := '1'
	);
END ENTITY;

ARCHITECTURE SYN OF spram_sz IS
	COMPONENT a5_spram_sz IS
		generic (addr_width : integer; data_width : integer; numwords : integer; mem_init_file : string; mem_name : string);
		PORT (
			clock   : in  STD_LOGIC;
			address : in  STD_LOGIC_VECTOR (addr_width-1 DOWNTO 0);
			data    : in  STD_LOGIC_VECTOR (data_width-1 DOWNTO 0);
			enable  : in  STD_LOGIC;
			wren    : in  STD_LOGIC;
			q       : out STD_LOGIC_VECTOR (data_width-1 DOWNTO 0);
			cs      : in  STD_LOGIC
		);
	END COMPONENT;
BEGIN
	ram : a5_spram_sz
	generic map (addr_width, data_width, numwords, mem_init_file, mem_name)
	port map (clock, address, data, enable, wren, q, cs);
END SYN;


LIBRARY ieee;
USE ieee.std_logic_1164.all;

ENTITY spram IS
	generic (
		addr_width    : integer := 8;
		data_width    : integer := 8;
		mem_init_file : string := " ";
		mem_name      : string := "MEM"
	);
	PORT (
		clock   : in  STD_LOGIC;
		address : in  STD_LOGIC_VECTOR (addr_width-1 DOWNTO 0);
		data    : in  STD_LOGIC_VECTOR (data_width-1 DOWNTO 0) := (others => '0');
		enable  : in  STD_LOGIC := '1';
		wren    : in  STD_LOGIC := '0';
		q       : out STD_LOGIC_VECTOR (data_width-1 DOWNTO 0);
		cs      : in  std_logic := '1'
	);
END spram;

ARCHITECTURE SYN OF spram IS
BEGIN
	ram : entity work.spram_sz
	generic map (addr_width, data_width, 2**addr_width, mem_init_file, mem_name)
	port map (clock, address, data, enable, wren, q, cs);
END SYN;


LIBRARY ieee;
USE ieee.std_logic_1164.all;

ENTITY dpram IS
	GENERIC (
		init_file     : string := " ";
		widthad_a     : natural;
		width_a       : natural := 8;
		outdata_reg_a : string := "UNREGISTERED";
		outdata_reg_b : string := "UNREGISTERED"
	);
	PORT (
		address_a : IN STD_LOGIC_VECTOR (widthad_a-1 DOWNTO 0);
		address_b : IN STD_LOGIC_VECTOR (widthad_a-1 DOWNTO 0) := (others => '0');
		clock_a   : IN STD_LOGIC;
		clock_b   : IN STD_LOGIC;
		data_a    : IN STD_LOGIC_VECTOR (width_a-1 DOWNTO 0) := (others => '0');
		data_b    : IN STD_LOGIC_VECTOR (width_a-1 DOWNTO 0) := (others => '0');
		wren_a    : IN STD_LOGIC := '0';
		wren_b    : IN STD_LOGIC := '0';
		byteena_a : IN STD_LOGIC_VECTOR (width_a/8-1 DOWNTO 0) := (others => '1');
		byteena_b : IN STD_LOGIC_VECTOR (width_a/8-1 DOWNTO 0) := (others => '1');
		q_a       : OUT STD_LOGIC_VECTOR (width_a-1 DOWNTO 0);
		q_b       : OUT STD_LOGIC_VECTOR (width_a-1 DOWNTO 0)
	);
END dpram;

ARCHITECTURE SYN OF dpram IS
	-- a width that is no whole number of bytes has no byte enables: one enable for the word
	function nbytes(w : natural) return natural is
	begin
		if w >= 8 and (w mod 8) = 0 then return w / 8; else return 1; end if;
	end function;
	constant BYTES : natural := nbytes(width_a);

	COMPONENT a5_dpram IS
		generic (init_file : string; widthad_a : natural; width_a : natural; outdata_reg_a : string;
		         outdata_reg_b : string; BYTES : natural);
		PORT (
			address_a : IN STD_LOGIC_VECTOR (widthad_a-1 DOWNTO 0);
			address_b : IN STD_LOGIC_VECTOR (widthad_a-1 DOWNTO 0);
			clock_a   : IN STD_LOGIC;
			clock_b   : IN STD_LOGIC;
			data_a    : IN STD_LOGIC_VECTOR (width_a-1 DOWNTO 0);
			data_b    : IN STD_LOGIC_VECTOR (width_a-1 DOWNTO 0);
			wren_a    : IN STD_LOGIC;
			wren_b    : IN STD_LOGIC;
			byteena_a : IN STD_LOGIC_VECTOR (BYTES-1 DOWNTO 0);
			byteena_b : IN STD_LOGIC_VECTOR (BYTES-1 DOWNTO 0);
			q_a       : OUT STD_LOGIC_VECTOR (width_a-1 DOWNTO 0);
			q_b       : OUT STD_LOGIC_VECTOR (width_a-1 DOWNTO 0)
		);
	END COMPONENT;
	SIGNAL be_a, be_b : STD_LOGIC_VECTOR (BYTES-1 DOWNTO 0);
BEGIN
	g_be : if width_a >= 8 and (width_a mod 8) = 0 generate
		be_a <= byteena_a;
		be_b <= byteena_b;
	end generate;
	g_nobe : if not (width_a >= 8 and (width_a mod 8) = 0) generate
		be_a <= (others => '1');
		be_b <= (others => '1');
	end generate;

	ram : a5_dpram
	generic map (init_file, widthad_a, width_a, outdata_reg_a, outdata_reg_b, BYTES)
	port map (address_a, address_b, clock_a, clock_b, data_a, data_b, wren_a, wren_b, be_a, be_b, q_a, q_b);
END SYN;


LIBRARY ieee;
USE ieee.std_logic_1164.all;

ENTITY dpram_dif IS
	generic (
		addr_width_a  : integer := 8;
		data_width_a  : integer := 8;
		addr_width_b  : integer := 8;
		data_width_b  : integer := 8;
		mem_init_file : string := " "
	);
	PORT (
		clock     : in  STD_LOGIC;
		address_a : in  STD_LOGIC_VECTOR (addr_width_a-1 DOWNTO 0);
		data_a    : in  STD_LOGIC_VECTOR (data_width_a-1 DOWNTO 0) := (others => '0');
		enable_a  : in  STD_LOGIC := '1';
		wren_a    : in  STD_LOGIC := '0';
		q_a       : out STD_LOGIC_VECTOR (data_width_a-1 DOWNTO 0);
		cs_a      : in  STD_LOGIC := '1';
		address_b : in  STD_LOGIC_VECTOR (addr_width_b-1 DOWNTO 0);
		data_b    : in  STD_LOGIC_VECTOR (data_width_b-1 DOWNTO 0) := (others => '0');
		enable_b  : in  STD_LOGIC := '1';
		wren_b    : in  STD_LOGIC := '0';
		q_b       : out STD_LOGIC_VECTOR (data_width_b-1 DOWNTO 0);
		cs_b      : in  STD_LOGIC := '1'
	);
END ENTITY;

ARCHITECTURE SYN OF dpram_dif IS
	COMPONENT a5_dpram_dif IS
		generic (addr_width_a : integer; data_width_a : integer; addr_width_b : integer; data_width_b : integer;
		         mem_init_file : string);
		PORT (
			clock     : in  STD_LOGIC;
			address_a : in  STD_LOGIC_VECTOR (addr_width_a-1 DOWNTO 0);
			data_a    : in  STD_LOGIC_VECTOR (data_width_a-1 DOWNTO 0);
			enable_a  : in  STD_LOGIC;
			wren_a    : in  STD_LOGIC;
			q_a       : out STD_LOGIC_VECTOR (data_width_a-1 DOWNTO 0);
			cs_a      : in  STD_LOGIC;
			address_b : in  STD_LOGIC_VECTOR (addr_width_b-1 DOWNTO 0);
			data_b    : in  STD_LOGIC_VECTOR (data_width_b-1 DOWNTO 0);
			enable_b  : in  STD_LOGIC;
			wren_b    : in  STD_LOGIC;
			q_b       : out STD_LOGIC_VECTOR (data_width_b-1 DOWNTO 0);
			cs_b      : in  STD_LOGIC
		);
	END COMPONENT;
BEGIN
	ram : a5_dpram_dif
	generic map (addr_width_a, data_width_a, addr_width_b, data_width_b, mem_init_file)
	port map (clock, address_a, data_a, enable_a, wren_a, q_a, cs_a, address_b, data_b, enable_b, wren_b, q_b, cs_b);
END SYN;


LIBRARY ieee;
USE ieee.std_logic_1164.all;

ENTITY dpram_difclk IS
	generic (
		addr_width_a  : integer := 8;
		data_width_a  : integer := 8;
		addr_width_b  : integer := 8;
		data_width_b  : integer := 8;
		mem_init_file : string := " "
	);
	PORT (
		clock0    : in  STD_LOGIC;
		address_a : in  STD_LOGIC_VECTOR (addr_width_a-1 DOWNTO 0);
		data_a    : in  STD_LOGIC_VECTOR (data_width_a-1 DOWNTO 0) := (others => '0');
		enable_a  : in  STD_LOGIC := '1';
		wren_a    : in  STD_LOGIC := '0';
		q_a       : out STD_LOGIC_VECTOR (data_width_a-1 DOWNTO 0);
		cs_a      : in  STD_LOGIC := '1';
		clock1    : in  STD_LOGIC;
		address_b : in  STD_LOGIC_VECTOR (addr_width_b-1 DOWNTO 0);
		data_b    : in  STD_LOGIC_VECTOR (data_width_b-1 DOWNTO 0) := (others => '0');
		enable_b  : in  STD_LOGIC := '1';
		wren_b    : in  STD_LOGIC := '0';
		q_b       : out STD_LOGIC_VECTOR (data_width_b-1 DOWNTO 0);
		cs_b      : in  STD_LOGIC := '1'
	);
END ENTITY;

ARCHITECTURE SYN OF dpram_difclk IS
	COMPONENT a5_dpram_difclk IS
		generic (addr_width_a : integer; data_width_a : integer; addr_width_b : integer; data_width_b : integer;
		         mem_init_file : string);
		PORT (
			clock0    : in  STD_LOGIC;
			address_a : in  STD_LOGIC_VECTOR (addr_width_a-1 DOWNTO 0);
			data_a    : in  STD_LOGIC_VECTOR (data_width_a-1 DOWNTO 0);
			enable_a  : in  STD_LOGIC;
			wren_a    : in  STD_LOGIC;
			q_a       : out STD_LOGIC_VECTOR (data_width_a-1 DOWNTO 0);
			cs_a      : in  STD_LOGIC;
			clock1    : in  STD_LOGIC;
			address_b : in  STD_LOGIC_VECTOR (addr_width_b-1 DOWNTO 0);
			data_b    : in  STD_LOGIC_VECTOR (data_width_b-1 DOWNTO 0);
			enable_b  : in  STD_LOGIC;
			wren_b    : in  STD_LOGIC;
			q_b       : out STD_LOGIC_VECTOR (data_width_b-1 DOWNTO 0);
			cs_b      : in  STD_LOGIC
		);
	END COMPONENT;
BEGIN
	ram : a5_dpram_difclk
	generic map (addr_width_a, data_width_a, addr_width_b, data_width_b, mem_init_file)
	port map (clock0, address_a, data_a, enable_a, wren_a, q_a, cs_a, clock1, address_b, data_b, enable_b, wren_b, q_b, cs_b);
END SYN;
