// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  de25_si5332.vh -- part of the DE25-Nano framework (sys/de25)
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

// The Si5332's ID1 trim window in INTG + RES / DEN (V16 goes as its inverse), for de25_vadj, tguard and i2c_host.
// +2035.4 / -2027.1 ppm: fast edge 6400 / 6387; slow edge INTG 6412 with RES up to 32766, 6400 / (6412 + 32766/32767).
`ifndef DE25_SI5332_VH
`define DE25_SI5332_VH

// INTG for V16 at 50 MHz (RES 0), the window's INTG bounds, and the only DEN written (RES < DEN)
`define DE25_SI_INOM  6400
`define DE25_SI_IMIN  6387
`define DE25_SI_IMAX  6412
`define DE25_SI_DEN   32767

`endif
