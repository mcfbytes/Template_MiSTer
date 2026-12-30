// SPDX-License-Identifier: GPL-3.0-or-later
// The clock of a Verilator bench whose top has the one input clk: 2 ns a cycle.
#include "verilated.h"
#include TB_TOP_H
int main(int argc, char **argv) {
	VerilatedContext c;
	c.commandArgs(argc, argv);
	TB_TOP t{&c};
	while (!c.gotFinish()) {
		t.clk = 1; t.eval(); c.timeInc(1000);
		t.clk = 0; t.eval(); c.timeInc(1000);
	}
	t.final();
	return 0;
}
