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
logic usb_clk_12M = 1'b0;
logic cpu_clk = 1'b0;

initial forever begin
    #10.416666  usb_clk = ~usb_clk;
    #10.416666  usb_clk = ~usb_clk;
    #10.416666  usb_clk = ~usb_clk;
    #10.416666  usb_clk = ~usb_clk;
    usb_clk_12M = ~usb_clk_12M;
end

initial forever
    #6.666666   cpu_clk = ~cpu_clk;

/*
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
*/

wire [1:0] usb_data;
pullup(usb_data[0]);
pulldown(usb_data[1]);
logic [1:0] usb_data_drive = 2'bZ;
assign usb_data = usb_data_drive;
enum logic[1:0] {
    SE0 = 2'b00,
    J = 2'b01,
    K = 2'b10,
    SE1 = 2'b11
} usb_data_parsed;
assign usb_data_parsed = usb_data;

logic usb_reset = 1'b1;

sync_bus usb_ctrl_bus();

usb usb_ctrl(
    .ctrl_clock_i(cpu_clk),
    .reset_i(usb_reset),

    .ctrl_bus(usb_ctrl_bus),
    .ctrl_intr_o(usb_ctrl_irq),

    .usb_clock_i(usb_clk),
    .usb_data(usb_data)
);

task write_ctl(input [15:0] addr, input [31:0] data);
    usb_ctrl_bus.req_valid <= 1'b1;
    usb_ctrl_bus.req_write <= 1'b1;
    usb_ctrl_bus.req_addr <= addr;
    usb_ctrl_bus.req_data <= data;

    @(posedge cpu_clk);
    while( !usb_ctrl_bus.req_ack )
        @(posedge cpu_clk);

    usb_ctrl_bus.req_valid <= 1'b0;
    usb_ctrl_bus.req_write <= 1'bX;
endtask

initial begin
    // Host CPU simulation
    usb_ctrl_bus.req_valid = 1'b0;

    #10000000 usb_reset = 1'b0;

    #1000;

    write_ctl(0, 8'haa);
    write_ctl(0, 8'hff);
    write_ctl(0, 8'h00);
    write_ctl(0, 8'h12);
    write_ctl(0, 8'h34);

    write_ctl(4, {5'bX, 11'h0f6, 10'bX, 1'b0, 1'b0, 4'b0001 });
end


logic usb_recv_idle, usb_recv_data, usb_recv_data_valid, usb_recv_eop, usb_recv_error;

usb_phy_recv sim_receiver_phy(
    .usb_clk_i(usb_clk),
    .reset_i(usb_reset),
    .usb_data_i(usb_data),
    .recv_low_speed_i(1'b0),

    .idle_o(usb_recv_idle),
    .recv_bit_o(usb_recv_data),
    .recv_bit_valid_o(usb_recv_data_valid),
    .recv_eop_o(usb_recv_eop),
    .recv_error_o(usb_recv_error)
);

logic crc_reset = 1'b1, crc16_valid = 1'b0, crc5_valid = 1'b0;
logic [15:0] crc16_value;
logic [4:0] crc5_value;

localparam CRC_CORRECT_16 = 16'b1000000000001101;
crc#(.CRC_BITS(16), .POLYNOM(16'h8005)) crc16(
    .clock_i(usb_clk),
    .reset_i(crc_reset),
    .bit_valid_i(crc16_valid && usb_recv_data_valid),
    .bit_i(usb_recv_data),
    .init_value_i(16'hffff),

    .crc_o(crc16_value)
);

localparam CRC_CORRECT_5 = 5'b01100;
crc#(.CRC_BITS(5), .POLYNOM(5'b00101)) crc5(
    .clock_i(usb_clk),
    .reset_i(crc_reset),
    .bit_valid_i(crc5_valid && usb_recv_data_valid),
    .bit_i(usb_recv_data),
    .init_value_i(5'b11111),

    .crc_o(crc5_value)
);

task recv_bit(output logic received);
    @(posedge usb_clk iff usb_recv_data_valid || usb_recv_eop || usb_recv_error)

    if( usb_recv_data_valid )
        received = usb_recv_data;
    if( usb_recv_eop )
        received = 1'bZ;
    if( usb_recv_error )
        received = 1'bX;
endtask

task expect_bit(input logic expected, input string bit_type);
    logic received;

    recv_bit(received);
    if( received!==expected ) begin
        $fatal("%t Received unexpected bit %b for bit %s, expected %b", $time(), received, bit_type, expected);
    end
endtask

task recv_bit_verified(input string bit_type, output logic received);
    recv_bit(received);
    if( received!==1'b1 && received!==1'b0 ) begin
        $fatal("%t Received invalid %b for bit %s", $time(), received, bit_type);
    end
endtask

typedef enum logic[3:0] {
    PID_OUT = 4'b0001,
    PID_IN = 4'b1001,
    PID_SOF = 4'b0101,
    PID_SETUP = 4'b1101,

    PID_DATA0 = 4'b0011,
    PID_DATA1 = 4'b1011,

    PID_ACK = 4'b0010,
    PID_NAK = 4'b1010,
    PID_STALL = 4'b1110,

    PID_PRE = 4'b1100
} pid_t;

task recv_packet(output pid_t pid, output logic[7:0]data[]);
    int i;
    logic [3:0] pid_bits;
    logic received;
    logic [7:0] received_byte;

    pid_bits = 4'bX;

    // Wait for IDLE
    @(posedge usb_clk iff usb_recv_idle);

    crc16_valid = 1'b0;
    crc5_valid = 1'b0;
    crc_reset = 1'b1;

    for( i=0; i<7; i++ )
        expect_bit(1'b0, "SYNC");
    expect_bit(1'b1, "SYNC");

    crc_reset = 1'b0;

    // Receive PID
    for( i=0; i<4; i++ ) begin
        recv_bit_verified("PID1", received);
        pid_bits[i] = received;
    end

    for( i=0; i<4; i++ ) begin
        expect_bit(! pid_bits[i], "PID2");
    end

    //pid = pid_bits;
    $cast(pid, pid_bits);
    $display("Received packet %s (%04b)", pid.name(), pid_bits);

    if( pid==PID_DATA0 || pid==PID_DATA1 ) begin
        crc16_valid <= 1'b1;
    end else
        crc5_valid <= 1'b1;

    recv_bit(received_byte[0]);
    while( received_byte[0]===1'b1 || received_byte[0]===1'b0 ) begin
        for( i=1; i<8; ++i ) begin
            recv_bit_verified("Packet content", received_byte[i]);
        end

        $display("%t received data %02x", $time(), received_byte);

        received_byte = 8'bX;
        recv_bit(received_byte[0]);
    end

    if( crc5_valid ) begin
        if( crc5_value == CRC_CORRECT_5 ) begin
            $display("%t CRC5 correct", $time());
        end else begin
            $fatal("%t bad CRC5 %02x", $time(), crc5_value);
        end
    end else begin
        if( crc16_value == CRC_CORRECT_16 ) begin
            $display("%t CRC16 correct", $time());
        end else begin
            $fatal("%t bad CRC16 %04x", $time(), crc16_value);
        end
    end
endtask

initial begin
    // Device simulation
    pid_t pid;
    logic [7:0] data[];

    recv_packet(pid, data);
    
    recv_packet(pid, data);

    $finish();
end

endmodule
