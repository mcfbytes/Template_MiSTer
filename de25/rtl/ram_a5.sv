// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  ram_a5.sv -- Agilex 5 drop-ins for MiSTer's RAM wrappers (de25/README.md, "Porting a core")
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 3 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program.  If not, see <https://www.gnu.org/licenses/>.
//============================================================================

`default_nettype none

// CONTRACT. The M20K cores behind ram_a5.vhd, which carries MiSTer's RAM wrapper entities (spram, spram_sz, dpram,
// dpram_dif, dpram_difclk: altsyncram, a Cyclone V megafunction Quartus Prime Pro rejects) with their names, generics
// and port defaults, and instantiates these. A DE25 core lists ram_a5.sv and ram_a5.vhd in its de25/files_de25.qip
// INSTEAD of its own dpram.vhd; the DE10 project keeps its own. Every port here is required (Verilog has no port
// defaults: the VHDL entities supply them). Behaviour, altera_syncram in M20K:
//   a5_spram_sz       one port, one clock; read data one clock after the address (output unregistered, as altsyncram's
//                     UNREGISTERED), read-during-write returns the new data (as the originals' NEW_DATA); `enable` was
//                     never connected in the originals and is not here; `cs` low reads all ones and blocks the write
//   a5_dpram          two ports of one width on ONE clock (clock_a; clock_b is not connected). Agilex 5 has no true
//                     dual-port RAM on two clocks (error 22556), so a core that clocks port B otherwise drives
//                     clock_b with clock_a, or with a clock whose edges coincide with it (the caller's judgement)
//   a5_dpram_dif      two ports of different widths on one clock
//   a5_dpram_difclk   two clocks: port A WRITES on clock0 and port B READS on clock1 (a simple dual-port RAM, the one
//                     two-clock form M20K has); q_a is 0, wren_b and data_b are not connected
// The mixed-port read-during-write of a5_dpram and a5_dpram_dif (port A writes the word port B reads in the same
// clock) is the family's own: a core that relies on the Cyclone V's answer has to hold the two apart. The dif and
// difclk port lists follow the MiSTer cores that carry them (UNVERIFIED against every consumer: the first core that
// instantiates one checks its ports). An init file is a .mif found from the project root, as on the DE10.

module a5_spram_sz #(
	parameter addr_width    = 8,
	parameter data_width    = 8,
	parameter numwords      = 2**addr_width,
	parameter mem_init_file = " ",
	parameter mem_name      = "MEM"
) (
	input  wire                   clock,
	input  wire [addr_width-1:0]  address,
	input  wire [data_width-1:0]  data,
	input  wire                   enable,
	input  wire                   wren,
	output wire [data_width-1:0]  q,
	input  wire                   cs
);

wire [data_width-1:0] q0;
assign q = cs ? q0 : {data_width{1'b1}};

generate
if (mem_init_file == " ") begin : plain
	altera_syncram #(
		.operation_mode                ("SINGLE_PORT"),
		.width_a                       (data_width),
		.widthad_a                     (addr_width),
		.numwords_a                    (numwords),
		.outdata_reg_a                 ("UNREGISTERED"),
		.outdata_aclr_a                ("NONE"),
		.clock_enable_input_a          ("BYPASS"),
		.clock_enable_output_a         ("BYPASS"),
		.read_during_write_mode_port_a ("NEW_DATA_NO_NBE_READ"),
		.power_up_uninitialized        ("FALSE"),
		.ram_block_type                ("M20K"),
		.intended_device_family        ("Agilex 5"),
		.lpm_type                      ("altera_syncram")
	) ram (
		.clock0    (clock),
		.address_a (address),
		.data_a    (data),
		.wren_a    (wren & cs),
		.q_a       (q0)
	);
end else begin : init
	altera_syncram #(
		.operation_mode                ("SINGLE_PORT"),
		.width_a                       (data_width),
		.widthad_a                     (addr_width),
		.numwords_a                    (numwords),
		.outdata_reg_a                 ("UNREGISTERED"),
		.outdata_aclr_a                ("NONE"),
		.clock_enable_input_a          ("BYPASS"),
		.clock_enable_output_a         ("BYPASS"),
		.read_during_write_mode_port_a ("NEW_DATA_NO_NBE_READ"),
		.power_up_uninitialized        ("FALSE"),
		.init_file                     (mem_init_file),
		.ram_block_type                ("M20K"),
		.intended_device_family        ("Agilex 5"),
		.lpm_type                      ("altera_syncram")
	) ram (
		.clock0    (clock),
		.address_a (address),
		.data_a    (data),
		.wren_a    (wren & cs),
		.q_a       (q0)
	);
end
endgenerate

endmodule


module a5_dpram #(
	parameter init_file     = " ",
	parameter widthad_a     = 8,
	parameter width_a       = 8,
	parameter outdata_reg_a = "UNREGISTERED",
	parameter outdata_reg_b = "UNREGISTERED",
	parameter BYTES         = (width_a % 8 == 0) ? width_a / 8 : 1
) (
	input  wire [widthad_a-1:0]   address_a,
	input  wire [widthad_a-1:0]   address_b,
	input  wire                   clock_a,
	input  wire                   clock_b,
	input  wire [width_a-1:0]     data_a,
	input  wire [width_a-1:0]     data_b,
	input  wire                   wren_a,
	input  wire                   wren_b,
	input  wire [BYTES-1:0]       byteena_a,
	input  wire [BYTES-1:0]       byteena_b,
	output wire [width_a-1:0]     q_a,
	output wire [width_a-1:0]     q_b
);

localparam BSIZE = (width_a % 8 == 0) ? 8 : width_a;

wire [BYTES-1:0] be_a = byteena_a;
wire [BYTES-1:0] be_b = byteena_b;

generate
if (init_file == " ") begin : plain
	altera_syncram #(
		.operation_mode                ("BIDIR_DUAL_PORT"),
		.width_a                       (width_a),
		.widthad_a                     (widthad_a),
		.numwords_a                    (2**widthad_a),
		.width_b                       (width_a),
		.widthad_b                     (widthad_a),
		.numwords_b                    (2**widthad_a),
		.width_byteena_a               (BYTES),
		.width_byteena_b               (BYTES),
		.byte_size                     (BSIZE),
		.address_reg_b                 ("CLOCK0"),
		.indata_reg_b                  ("CLOCK0"),
		.wrcontrol_wraddress_reg_b     ("CLOCK0"),
		.outdata_reg_a                 (outdata_reg_a),
		.outdata_reg_b                 (outdata_reg_b),
		.outdata_aclr_a                ("NONE"),
		.outdata_aclr_b                ("NONE"),
		.clock_enable_input_a          ("BYPASS"),
		.clock_enable_input_b          ("BYPASS"),
		.clock_enable_output_a         ("BYPASS"),
		.clock_enable_output_b         ("BYPASS"),
		.read_during_write_mode_port_a ("NEW_DATA_NO_NBE_READ"),
		.read_during_write_mode_port_b ("NEW_DATA_NO_NBE_READ"),
		.power_up_uninitialized        ("FALSE"),
		.ram_block_type                ("M20K"),
		.intended_device_family        ("Agilex 5"),
		.lpm_type                      ("altera_syncram")
	) ram (
		.clock0    (clock_a),
		.address_a (address_a),
		.address_b (address_b),
		.data_a    (data_a),
		.data_b    (data_b),
		.wren_a    (wren_a),
		.wren_b    (wren_b),
		.byteena_a (be_a),
		.byteena_b (be_b),
		.q_a       (q_a),
		.q_b       (q_b)
	);
end else begin : init
	altera_syncram #(
		.operation_mode                ("BIDIR_DUAL_PORT"),
		.width_a                       (width_a),
		.widthad_a                     (widthad_a),
		.numwords_a                    (2**widthad_a),
		.width_b                       (width_a),
		.widthad_b                     (widthad_a),
		.numwords_b                    (2**widthad_a),
		.width_byteena_a               (BYTES),
		.width_byteena_b               (BYTES),
		.byte_size                     (BSIZE),
		.address_reg_b                 ("CLOCK0"),
		.indata_reg_b                  ("CLOCK0"),
		.wrcontrol_wraddress_reg_b     ("CLOCK0"),
		.outdata_reg_a                 (outdata_reg_a),
		.outdata_reg_b                 (outdata_reg_b),
		.outdata_aclr_a                ("NONE"),
		.outdata_aclr_b                ("NONE"),
		.clock_enable_input_a          ("BYPASS"),
		.clock_enable_input_b          ("BYPASS"),
		.clock_enable_output_a         ("BYPASS"),
		.clock_enable_output_b         ("BYPASS"),
		.read_during_write_mode_port_a ("NEW_DATA_NO_NBE_READ"),
		.read_during_write_mode_port_b ("NEW_DATA_NO_NBE_READ"),
		.power_up_uninitialized        ("FALSE"),
		.init_file                     (init_file),
		.ram_block_type                ("M20K"),
		.intended_device_family        ("Agilex 5"),
		.lpm_type                      ("altera_syncram")
	) ram (
		.clock0    (clock_a),
		.address_a (address_a),
		.address_b (address_b),
		.data_a    (data_a),
		.data_b    (data_b),
		.wren_a    (wren_a),
		.wren_b    (wren_b),
		.byteena_a (be_a),
		.byteena_b (be_b),
		.q_a       (q_a),
		.q_b       (q_b)
	);
end
endgenerate

endmodule


module a5_dpram_dif #(
	parameter addr_width_a  = 8,
	parameter data_width_a  = 8,
	parameter addr_width_b  = 8,
	parameter data_width_b  = 8,
	parameter mem_init_file = " "
) (
	input  wire                      clock,
	input  wire [addr_width_a-1:0]   address_a,
	input  wire [data_width_a-1:0]   data_a,
	input  wire                      enable_a,
	input  wire                      wren_a,
	output wire [data_width_a-1:0]   q_a,
	input  wire                      cs_a,
	input  wire [addr_width_b-1:0]   address_b,
	input  wire [data_width_b-1:0]   data_b,
	input  wire                      enable_b,
	input  wire                      wren_b,
	output wire [data_width_b-1:0]   q_b,
	input  wire                      cs_b
);

wire [data_width_a-1:0] qa;
wire [data_width_b-1:0] qb;
assign q_a = cs_a ? qa : {data_width_a{1'b1}};
assign q_b = cs_b ? qb : {data_width_b{1'b1}};

generate
if (mem_init_file == " ") begin : plain
	altera_syncram #(
		.operation_mode                ("BIDIR_DUAL_PORT"),
		.width_a                       (data_width_a),
		.widthad_a                     (addr_width_a),
		.numwords_a                    (2**addr_width_a),
		.width_b                       (data_width_b),
		.widthad_b                     (addr_width_b),
		.numwords_b                    (2**addr_width_b),
		.address_reg_b                 ("CLOCK0"),
		.indata_reg_b                  ("CLOCK0"),
		.wrcontrol_wraddress_reg_b     ("CLOCK0"),
		.outdata_reg_a                 ("UNREGISTERED"),
		.outdata_reg_b                 ("UNREGISTERED"),
		.outdata_aclr_a                ("NONE"),
		.outdata_aclr_b                ("NONE"),
		.clock_enable_input_a          ("BYPASS"),
		.clock_enable_input_b          ("BYPASS"),
		.clock_enable_output_a         ("BYPASS"),
		.clock_enable_output_b         ("BYPASS"),
		.read_during_write_mode_port_a ("NEW_DATA_NO_NBE_READ"),
		.read_during_write_mode_port_b ("NEW_DATA_NO_NBE_READ"),
		.power_up_uninitialized        ("FALSE"),
		.ram_block_type                ("M20K"),
		.intended_device_family        ("Agilex 5"),
		.lpm_type                      ("altera_syncram")
	) ram (
		.clock0    (clock),
		.address_a (address_a),
		.address_b (address_b),
		.data_a    (data_a),
		.data_b    (data_b),
		.wren_a    (wren_a & cs_a),
		.wren_b    (wren_b & cs_b),
		.q_a       (qa),
		.q_b       (qb)
	);
end else begin : init
	altera_syncram #(
		.operation_mode                ("BIDIR_DUAL_PORT"),
		.width_a                       (data_width_a),
		.widthad_a                     (addr_width_a),
		.numwords_a                    (2**addr_width_a),
		.width_b                       (data_width_b),
		.widthad_b                     (addr_width_b),
		.numwords_b                    (2**addr_width_b),
		.address_reg_b                 ("CLOCK0"),
		.indata_reg_b                  ("CLOCK0"),
		.wrcontrol_wraddress_reg_b     ("CLOCK0"),
		.outdata_reg_a                 ("UNREGISTERED"),
		.outdata_reg_b                 ("UNREGISTERED"),
		.outdata_aclr_a                ("NONE"),
		.outdata_aclr_b                ("NONE"),
		.clock_enable_input_a          ("BYPASS"),
		.clock_enable_input_b          ("BYPASS"),
		.clock_enable_output_a         ("BYPASS"),
		.clock_enable_output_b         ("BYPASS"),
		.read_during_write_mode_port_a ("NEW_DATA_NO_NBE_READ"),
		.read_during_write_mode_port_b ("NEW_DATA_NO_NBE_READ"),
		.power_up_uninitialized        ("FALSE"),
		.init_file                     (mem_init_file),
		.ram_block_type                ("M20K"),
		.intended_device_family        ("Agilex 5"),
		.lpm_type                      ("altera_syncram")
	) ram (
		.clock0    (clock),
		.address_a (address_a),
		.address_b (address_b),
		.data_a    (data_a),
		.data_b    (data_b),
		.wren_a    (wren_a & cs_a),
		.wren_b    (wren_b & cs_b),
		.q_a       (qa),
		.q_b       (qb)
	);
end
endgenerate

endmodule


module a5_dpram_difclk #(
	parameter addr_width_a  = 8,
	parameter data_width_a  = 8,
	parameter addr_width_b  = 8,
	parameter data_width_b  = 8,
	parameter mem_init_file = " "
) (
	input  wire                      clock0,
	input  wire [addr_width_a-1:0]   address_a,
	input  wire [data_width_a-1:0]   data_a,
	input  wire                      enable_a,
	input  wire                      wren_a,
	output wire [data_width_a-1:0]   q_a,
	input  wire                      cs_a,
	input  wire                      clock1,
	input  wire [addr_width_b-1:0]   address_b,
	input  wire [data_width_b-1:0]   data_b,
	input  wire                      enable_b,
	input  wire                      wren_b,
	output wire [data_width_b-1:0]   q_b,
	input  wire                      cs_b
);

wire [data_width_b-1:0] qb;
assign q_a = {data_width_a{1'b0}};
assign q_b = cs_b ? qb : {data_width_b{1'b1}};

generate
if (mem_init_file == " ") begin : plain
	altera_syncram #(
		.operation_mode                    ("DUAL_PORT"),
		.width_a                           (data_width_a),
		.widthad_a                         (addr_width_a),
		.numwords_a                        (2**addr_width_a),
		.width_b                           (data_width_b),
		.widthad_b                         (addr_width_b),
		.numwords_b                        (2**addr_width_b),
		.address_reg_b                     ("CLOCK1"),
		.outdata_reg_b                     ("UNREGISTERED"),
		.outdata_aclr_b                    ("NONE"),
		.clock_enable_input_a              ("BYPASS"),
		.clock_enable_input_b              ("BYPASS"),
		.clock_enable_output_b             ("BYPASS"),
		.read_during_write_mode_mixed_ports("DONT_CARE"),
		.power_up_uninitialized            ("FALSE"),
		.ram_block_type                    ("M20K"),
		.intended_device_family            ("Agilex 5"),
		.lpm_type                          ("altera_syncram")
	) ram (
		.clock0    (clock0),
		.clock1    (clock1),
		.address_a (address_a),
		.data_a    (data_a),
		.wren_a    (wren_a & cs_a),
		.address_b (address_b),
		.q_b       (qb)
	);
end else begin : init
	altera_syncram #(
		.operation_mode                    ("DUAL_PORT"),
		.width_a                           (data_width_a),
		.widthad_a                         (addr_width_a),
		.numwords_a                        (2**addr_width_a),
		.width_b                           (data_width_b),
		.widthad_b                         (addr_width_b),
		.numwords_b                        (2**addr_width_b),
		.address_reg_b                     ("CLOCK1"),
		.outdata_reg_b                     ("UNREGISTERED"),
		.outdata_aclr_b                    ("NONE"),
		.clock_enable_input_a              ("BYPASS"),
		.clock_enable_input_b              ("BYPASS"),
		.clock_enable_output_b             ("BYPASS"),
		.read_during_write_mode_mixed_ports("DONT_CARE"),
		.power_up_uninitialized            ("FALSE"),
		.init_file                         (mem_init_file),
		.ram_block_type                    ("M20K"),
		.intended_device_family            ("Agilex 5"),
		.lpm_type                          ("altera_syncram")
	) ram (
		.clock0    (clock0),
		.clock1    (clock1),
		.address_a (address_a),
		.data_a    (data_a),
		.wren_a    (wren_a & cs_a),
		.address_b (address_b),
		.q_b       (qb)
	);
end
endgenerate

endmodule

`default_nettype wire
