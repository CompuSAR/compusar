`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 12/17/2026 09:03:02 PM
// Design Name: 
// Module Name: usb_sim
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


module usb_sim();

logic usb_clk = 1'b0;

initial forever begin
    #20.8333    usb_clk = 1'b1;
    #20.8333    usb_clk = 1'b0;
end

logic [1:0] usb_data_out;
logic usb_send_reset = 1'b1;
logic usb_send_active_cycle, usb_send_idle, usb_send_ack;
logic usb_send_data, usb_send_valid = 1'bX, usb_send_low_speed;

usb_phy_send usb_sender(
    .usb_clk_i(usb_clk),
    .reset_i(usb_send_reset),
    .usb_data_o(usb_data_out),
    .active_cycle_o(usb_send_active_cycle),
    .idle_o(usb_send_idle),

    .send_data_i(usb_send_data),
    .send_valid_i(usb_send_valid),
    .send_low_speed_i(usb_send_low_speed),
    .send_ack_o(usb_send_ack)
);

logic usb_recv_low_speed, usb_recv_idle, usb_recv_eop, usb_recv_error;
logic usb_recv_bit, usb_recv_valid;

usb_phy_recv usb_receiver(
    .usb_clk_i(usb_clk),
    .reset_i(usb_recv_reset),
    .usb_data_i(usb_data_out),
    .recv_low_speed_i(usb_recv_low_speed),
    .idle_o(usb_recv_idle),

    .recv_bit_o(usb_recv_bit),
    .recv_bit_valid_o(usb_recv_valid),
    .recv_eop_o(usb_recv_eop),
    .recv_error_o(usb_recv_error)
);

task send_bit(input data);
    @(negedge usb_clk);
    usb_send_data = data;
    usb_send_valid = 1'b1;

    @(posedge usb_clk);
    while( !usb_send_ack )
        @(posedge usb_clk);
endtask

task send_sync();
    int i;

    for( i=0; i<7; ++i ) begin
        send_bit(1'b0);
    end
    send_bit(1'b1);
endtask

logic [7:0] send_buffer[1024];
logic crc_reset = 1'b1, crc_halted = 1'b1;
logic [15:0] crc16_value;

crc#(.CRC_BITS(16), .POLYNOM(16'b1000000000000101)) crc16(
    .clock_i(usb_clk),
    .reset_i(crc_reset),
    .bit_valid_i(usb_send_valid && usb_send_ack && !crc_halted),
    .bit_i(usb_send_data),
    .init_value_i(16'hffff),

    .crc_o(crc16_value)
);

task send16(input int size, input low_speed);
    int i, j;

    crc_reset = 1'b1;
    usb_send_low_speed = low_speed;
    usb_recv_low_speed = low_speed;

    send_sync();
    
    crc_reset <= 1'b0;
    crc_halted <= 1'b0;

    for( i=0; i<size; ++i ) begin
        for( j=0; j<8; ++j ) begin
            send_bit(send_buffer[i][j]);
        end
    end

    crc_halted <= 1'b1;

    #1 ;        // Make sure that the CRC has the latest value.

    for( i=15; i>=0; --i ) begin
        send_bit(~crc16_value[i]);
    end

    @(negedge usb_clk)
    usb_send_valid = 1'b0;
    usb_send_low_speed = 1'bX;
    
    @(negedge usb_clk);
endtask

initial begin
    // Send simulation
    #300 usb_send_reset = 1'b0;
    usb_send_valid = 1'b0;

    #300;
   
    send_buffer = '{ default: 8'hXX };
    send_buffer[0:3] = '{8'haa, 8'h00, 8'h7c, 8'hff};
   
    send16(4, 1'b0);

end

endmodule
