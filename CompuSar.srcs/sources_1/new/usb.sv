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

    sync_bus.SLAVE      ctrl_bus,
    output              ctrl_intr_o,

    input               usb_clock_i,
    inout               logic[1:0] usb_data,
    output              usb_reset_o
    );

/*************************** CTRL CPU clock domain ***************************/

assign ctrl_bus.req_ack = ! reset_i;

logic usb_out_full;

logic out_fifo_full_error = 1'b0;

logic cmd_lowspeed_cpu, cmd_data_seq_cpu, cmd_seq_cpu, cmd_seq_cpu_ctrl = 1'b0;
logic [3:0] cmd_pid_cpu;
logic [10:0] cmd_data_size_ctrl = 0;
logic [10:0] cmd_addr_cpu;
logic [9:0] cmd_data_size_cpu;
logic cmd_cdc_valid_cpu = 1'b0, cmd_cdc_ack_cpu;

logic cdc_out_byte_write = 1'b0;
logic [10:0] cdc_out_addr_cpu;
logic [7:0] cdc_out_byte_cpu;

always_ff@(posedge ctrl_clock_i) begin
    ctrl_bus.rsp_valid <= 1'bX;
    cdc_out_byte_write <= 1'b0;

    if( cmd_cdc_valid_cpu && cmd_cdc_ack_cpu ) begin
        cmd_cdc_valid_cpu <= 1'b0;
    end

    if( ctrl_bus.req_valid && ctrl_bus.req_ack ) begin
        if( ctrl_bus.req_write ) begin
            case( ctrl_bus.req_addr )
                16'h0000: begin         // TransactionData
                    cdc_out_byte_write <= 1'b1;
                    cdc_out_addr_cpu <= { cmd_seq_cpu_ctrl, cmd_data_size_ctrl[9:0] };
                    cdc_out_byte_cpu <= ctrl_bus.req_data[7:0];

                    cmd_data_size_ctrl <= cmd_data_size_ctrl + 1;
                    // Check for overflow
                    out_fifo_full_error <=  out_fifo_full_error | cmd_data_size_ctrl[10];
                end
                16'h0004: begin         // TransactionCmd
                    // Only accept the command if the CDC is idle
                    if( !cmd_cdc_valid_cpu && !cmd_cdc_ack_cpu ) begin
                        cmd_pid_cpu <= ctrl_bus.req_data[3:0];
                        cmd_lowspeed_cpu <= ctrl_bus.req_data[4];
                        cmd_data_seq_cpu <= ctrl_bus.req_data[5];
                        cmd_addr_cpu <= ctrl_bus.req_data[26:16];

                        cmd_seq_cpu <= cmd_seq_cpu_ctrl;
                        cmd_seq_cpu_ctrl <= !cmd_seq_cpu_ctrl;
                        cmd_data_size_ctrl <= 0;

                        cmd_cdc_valid_cpu <= 1'b1;
                        cmd_data_size_cpu <= cmd_data_size_ctrl;
                    end else begin
                        // TODO Set some error condition
                    end
                end
            endcase
        end else begin
            // Read request
            case( ctrl_bus.req_addr )
                16'h0000: begin
                    ctrl_bus.rsp_data <= { out_fifo_full_error, 30'h0, !cmd_cdc_valid_cpu && !cmd_cdc_ack_cpu };
                    out_fifo_full_error <= 1'b0;
                end
            endcase

            ctrl_bus.rsp_valid <= 1'b1;
        end
    end
end

/****************************** USB clock domain ******************************/

localparam PID_OUT      = 4'b0001;
localparam PID_IN       = 4'b1001;
localparam PID_SOF      = 4'b0101;
localparam PID_SETUP    = 4'b1101;

localparam PID_DATA0    = 4'b0011;
localparam PID_DATA1    = 4'b1011;

localparam PID_ACK      = 4'b0010;
localparam PID_NAK      = 4'b1010;
localparam PID_STALL    = 4'b1110;

localparam PID_PRE      = 4'b1100;

localparam MAX_DATA_PACKET = 1023;
localparam COMBINED_ADDR_BITS = 11;
localparam NUM_SYNC_BITS = 8;

logic [1:0] usb_data_in, usb_data_out;

logic cmd_lowspeed_usb, cmd_data_seq_usb, cmd_seq_usb;
logic [3:0] cmd_pid_usb;
logic [9:0] cmd_data_size_usb;
logic [10:0] cmd_addr_usb;

logic active_lowspeed_usb, active_data_seq_usb, active_cmd_seq_usb;
logic [3:0] active_pid_usb, packet_pid;
logic [10:0] active_data_size_usb;
logic [COMBINED_ADDR_BITS-1:0] active_addr_usb;

logic cmd_cdc_valid_usb, cmd_cdc_ack_usb = 1'b0;

logic fifo_out_read_valid, fifo_out_read_ready, fifo_out_empty;
logic [7:0] fifo_out_read_data, data_out_buffer;

logic send_data = 1'b0, send_low_speed, send_valid = 1'b0, send_active_cycle, send_idle, send_ack;

logic [15:0] crc16_value;
logic [4:0] crc5_value;
logic crc16_active = 1'b0, crc5_active = 1'b0;

logic cdc_reset_usb;

enum {TR_IDLE, TR_PRE, TR_SOF, TR_TOKEN, TR_DATA, TR_HANDSHAKE} transaction_state = TR_IDLE;
enum {PK_IDLE, PK_SYNC, PK_PID1, PK_PID2, PK_CONTENT, PK_CRC5, PK_CRC16, PK_POST} packet_state = PK_IDLE;

localparam STAGE_COUNTER_BITS = $clog2(MAX_DATA_PACKET)+3;
logic [STAGE_COUNTER_BITS-1:0] stage_counter;

logic [7:0] active_byte, cdc_out_byte_usb;
logic cdc_out_byte_read = 1'b0, active_byte_valid = 1'b0, cdc_out_byte_read_done = 1'b0;

enum {INPUT, OUTPUT} direction;

task handle_pk_idle();
    if( !send_idle )
        return;

    case(transaction_state)
        TR_IDLE: begin
            if( cmd_cdc_valid_usb && !cmd_cdc_ack_usb ) begin
                active_lowspeed_usb <= cmd_lowspeed_usb;
                active_data_size_usb <= cmd_data_size_usb;
                active_addr_usb <= cmd_addr_usb;
                active_data_seq_usb <= cmd_data_seq_usb;
                active_cmd_seq_usb <= cmd_seq_usb;
                active_pid_usb <= cmd_pid_usb;

                cmd_cdc_ack_usb <= 1'b1;

                if( cmd_lowspeed_usb ) begin
                    transaction_state <= TR_PRE;
                    packet_pid <= PID_PRE;
                end else begin
                    transaction_state <= TR_TOKEN;
                    packet_pid <= cmd_pid_usb;
                end

                send_low_speed <= 1'b0;         // Either this is FS, or it's LS and we're sending the PRE at full speed.

                packet_state <= PK_SYNC;
                stage_counter <= 0;
            end
        end
        TR_TOKEN: begin
            transaction_state <= TR_DATA;
            packet_state <= PK_SYNC;
            stage_counter <= 0;
            packet_pid <= active_data_seq_usb ? PID_DATA1 : PID_DATA0;
        end
    endcase
endtask

task handle_pk_sync();
    if( stage_counter<NUM_SYNC_BITS - 1 ) begin
        send_data <= 1'b0;
        send_valid <= 1'b1;
    end else if( stage_counter<NUM_SYNC_BITS ) begin
        send_data <= 1'b1;
        send_valid <= 1'b1;
    end else begin
        packet_state <= PK_PID1;
        stage_counter <= 0;
    end
endtask

task handle_pk_pid1();
    if( stage_counter<4 ) begin
        send_data <= packet_pid[stage_counter];
        send_valid <= 1'b1;
    end else begin
        packet_state <= PK_PID2;
        stage_counter <= 0;
    end
endtask

task handle_pk_pid2();
    if( stage_counter<4 ) begin
        send_data <= ~packet_pid[stage_counter];
        send_valid <= 1'b1;
    end else begin
        stage_counter <= 0;

        case( transaction_state )
            TR_PRE: begin
                packet_state <= PK_POST;
            end
            TR_SOF: packet_state <= PK_CONTENT;
            TR_TOKEN: packet_state <= PK_CONTENT;
            TR_DATA: packet_state <= PK_CONTENT;
            TR_HANDSHAKE: begin
                packet_state <= PK_IDLE;
                transaction_state <= TR_IDLE;
            end
        endcase
    end
endtask

task handle_pk_content();
    if( direction==OUTPUT ) begin
        cdc_out_byte_read_done <= cdc_out_byte_read;

        if( !active_byte_valid )
            cdc_out_byte_read <= 1'b1;

        if( cdc_out_byte_read_done ) begin
            active_byte_valid <= 1'b1;
            active_byte <= cdc_out_byte_usb;
        end

        send_valid <= 1'b1;
        case( transaction_state )
            TR_TOKEN: begin
                if( stage_counter < COMBINED_ADDR_BITS ) begin
                    send_data <= active_addr_usb[stage_counter];
                    crc5_active <= 1'b1;
                end else begin
                    crc5_active <= 1'b0;
                    stage_counter <= 0;
                    packet_state <= PK_CRC5;
                end
            end
            TR_DATA: begin
                if( stage_counter < {active_data_size_usb, 3'b000} )
                    if( active_byte_valid ) begin
                        send_data <= active_byte[stage_counter[2:0]];
                    end else begin
                        // TODO set buffer underrun error. Should never happen
                    end
                else begin
                    stage_counter <= 0;
                    packet_state <= PK_CRC16;
                end
            end
        endcase
    end else begin
    end
endtask

task handle_pk_crc5();
    if( stage_counter < 5 ) begin
        send_valid <= 1'b1;
        send_data <= ~crc5_value[4-stage_counter];
    end else begin
        stage_counter <= 0;
        packet_state <= PK_IDLE;
    end
endtask

task handle_pk_crc16();
    if( stage_counter < 16 ) begin
        send_valid <= 1'b1;
        send_data <= ~crc16_value[~stage_counter[3:0]];
    end else begin
        stage_counter <= 0;
        packet_state <= PK_IDLE;
    end
endtask

task handle_pk_post();
endtask

always_ff@(posedge usb_clock_i) begin
    if( !cmd_cdc_valid_usb && cmd_cdc_ack_usb )
        cmd_cdc_ack_usb <= 1'b0;

    if( send_valid && send_ack ) begin
        stage_counter <= stage_counter+1;
        send_valid <= 1'b0;

        if( stage_counter[2:0]==3'b111 )
            active_byte_valid <= 1'b0;
    end

    cdc_out_byte_read <= 1'b0;

    case( packet_state )
        PK_IDLE: handle_pk_idle();
        PK_SYNC: handle_pk_sync();
        PK_PID1: handle_pk_pid1();
        PK_PID2: handle_pk_pid2();
        PK_CONTENT: handle_pk_content();
        PK_CRC5: handle_pk_crc5();
        PK_CRC16: handle_pk_crc16();
        PK_POST: handle_pk_post();
    endcase
end

always_comb begin
    direction = INPUT;
    case( transaction_state )
        TR_IDLE: ;
        TR_PRE: direction = OUTPUT;
        TR_SOF: direction = OUTPUT;
        TR_TOKEN: direction = OUTPUT;
        TR_DATA: if( active_pid_usb==PID_OUT ) direction = OUTPUT;
        TR_HANDSHAKE: if( active_pid_usb!=PID_IN ) direction = OUTPUT;
    endcase
end

usb_phy_send send(
    .usb_clk_i(usb_clock_i),

    .reset_i(cdc_reset_usb),
    .send_data_i(send_data),
    .send_low_speed_i(send_low_speed),
    .send_valid_i(send_valid),
    .active_cycle_o(send_active_cycle),
    .idle_o(send_idle),
    .send_ack_o(send_ack),

    .usb_data_o(usb_data_out)
);
usb_phy_recv recv();

crc#(.CRC_BITS(16), .POLYNOM(16'b1000000000000101)) crc16(
    .clock_i(usb_clock_i),
    .reset_i(transaction_state == TR_IDLE),
    .bit_valid_i(send_valid && send_ack && crc16_active),
    .bit_i(send_data),
    .init_value_i(16'hffff),

    .crc_o(crc16_value)
);

crc#(.CRC_BITS(5), .POLYNOM(5'b00101)) crc5(
    .clock_i(usb_clock_i),
    .reset_i(transaction_state == TR_IDLE),
    .bit_valid_i(send_valid && send_ack && crc5_active),
    .bit_i(send_data),
    .init_value_i(5'b11111),

    .crc_o(crc5_value)
);

IOBUF usb_data_plus( .O(usb_data_in[0]), .I(usb_data_out[0]), .IO(usb_data[0]), .T(send_idle) );
IOBUF usb_data_minus( .O(usb_data_in[1]), .I(usb_data_out[1]), .IO(usb_data[1]), .T(send_idle) );


/************************************ CDC *************************************/

xpm_cdc_handshake#(
    .WIDTH(28)
) usb_req_cdc(
    .dest_clk(usb_clock_i),
    .dest_out({cmd_seq_usb, cmd_pid_usb, cmd_lowspeed_usb, cmd_data_seq_usb, cmd_data_size_usb, cmd_addr_usb}),
    .dest_req(cmd_cdc_valid_usb),
    .dest_ack(cmd_cdc_ack_usb),

    .src_clk(ctrl_clock_i),
    .src_in({cmd_seq_cpu, cmd_pid_cpu, cmd_lowspeed_cpu, cmd_data_seq_cpu, cmd_data_size_cpu, cmd_addr_cpu}),
    .src_send(cmd_cdc_valid_cpu),
    .src_rcv(cmd_cdc_ack_cpu)
);

xpm_cdc_array_single#(
    .WIDTH(1)
) ctrl_usb_status_cdc(
    .dest_clk(usb_clock_i),
    .dest_out({cdc_reset_usb}),
    .src_clk(ctrl_clock_i),
    .src_in({reset_i})
);

usb_data_buffer cdc_buffer_out(
    .clka(ctrl_clock_i),
    .addra(cdc_out_addr_cpu),
    .dina(cdc_out_byte_cpu),
    .ena(cdc_out_byte_write),
    .wea(1'b1),

    .clkb(usb_clock_i),
    .addrb({active_cmd_seq_usb, stage_counter[STAGE_COUNTER_BITS-1:3]}),
    .doutb(cdc_out_byte_usb),
    .enb(cdc_out_byte_read)
);

endmodule
