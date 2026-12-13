`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 12/11/2026 08:42:36 PM
// Design Name: 
// Module Name: usb
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module usb(
    input               ctrl_clock_i,
    input               reset_i,

    sync_bus.SLAVE      ctrl_bus_i,
    output              ctrl_intr_o,

    input               usb_clock_i,
    inout               logic[1:0] usb_data,
    output              usb_reset_o
    );

usb_phy_send send();

endmodule
