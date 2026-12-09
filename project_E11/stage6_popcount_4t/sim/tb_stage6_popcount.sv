`timescale 1ns / 1ps

module tb_stage6_popcount;
    localparam int II = 256, K = 16, CASES = 5;
    logic clk = 0, rst_n = 0, tile_start;
    logic [15:0] a_left_flat, tile_start_tag, tile_tag_left_flat;
    logic a_valid_left_flat, init_left_flat, last_left_flat, tile_row_mask;
    logic [4095:0] b_top_flat, c_seed_flat = '0;
    logic [255:0] b_valid_top_flat, tile_col_mask;
    wire ready, busy, tile_done;
    wire [15:0] tile_done_tag;
    wire [511:0] result_flat;
    wire [15:0] result_valid_flat, result_collision_flat;
    wire [159:0] result_row_flat, result_col_flat;
    wire [255:0] result_tile_flat;

    logic [255:0] probe, masks [CASES];
    wire [8:0] probe_count;
    int cycles, launched, zero_cycle;
    int entries [CASES], results [CASES], first_result [CASES], done_cycle [CASES];
    bit seen [CASES*256];

    always #5 clk = ~clk;
    decode256_col_count_256 count_probe(.mask(probe), .count(probe_count));

    Decode_systolic_256_flat #(.ROWS(1), .COLS(256), .TILE_II(II)) dut (.*);

    function automatic logic [8:0] serial_count(input logic [255:0] mask);
        logic [8:0] count;
        count = '0;
        for (int i = 0; i < 256; i++)
            if (mask[i])
                count++;
        serial_count = count;
    endfunction

    task automatic check_count(input logic [255:0] mask);
        probe = mask;
        #1ps;
        if (probe_count !== serial_count(mask))
            $fatal(1, "count mismatch mask=%h got=%0d expected=%0d",
                   mask, probe_count, serial_count(mask));
    endtask

    task automatic drive_wave(input int wave);
        int k, tile, phase;
        logic [255:0] column_mask;
        k = wave % II;
        tile = wave / II;
        tile_start = (wave >= 0 && tile < CASES && k == 0);
        tile_start_tag = 16'(tile);
        tile_row_mask = tile_start;
        tile_col_mask = tile_start ? masks[tile] : '0;
        a_valid_left_flat = wave >= 0 && tile < CASES && k < K;
        a_left_flat = a_valid_left_flat ? 16'h3c00 : '0;
        init_left_flat = a_valid_left_flat && k == 0;
        last_left_flat = a_valid_left_flat && k == K-1;
        tile_tag_left_flat = 16'(tile);
        b_top_flat = '0;
        b_valid_top_flat = '0;
        for (int col = 0; col < 256; col++) begin
            phase = wave-col;
            if (phase >= 0 && phase/II < CASES && phase%II < K) begin
                column_mask = masks[phase/II];
                if (column_mask[col]) begin
                    b_valid_top_flat[col] = 1;
                    b_top_flat[col*16 +: 16] = 16'h3c00;
                end
            end
        end
    endtask

    task automatic check_outputs;
        int tag, col;
        logic [255:0] column_mask;
        $display("TRACE %0d %h", cycles, {ready, busy, tile_done, tile_done_tag, result_flat,
                 result_valid_flat, result_collision_flat, result_row_flat,
                 result_col_flat, result_tile_flat});
        if (result_collision_flat !== '0)
            $fatal(1, "result collision at cycle %0d", cycles);
        for (int lane = 0; lane < 16; lane++) begin
            if (result_valid_flat[lane]) begin
                tag = int'(result_tile_flat[16*lane +: 16]);
                col = int'(result_col_flat[10*lane +: 10]);
                if (tag >= CASES || col >= 256)
                    $fatal(1, "out of range tag=%0d col=%0d", tag, col);
                column_mask = masks[tag];
                if (!column_mask[col] || seen[tag*256+col] ||
                    result_row_flat[10*lane +: 10] !== '0 ||
                    result_flat[32*lane +: 32] !== 32'h41800000)
                    $fatal(1, "invalid result tag=%0d col=%0d", tag, col);
                seen[tag*256+col] = 1;
                if (results[tag] == 0)
                    first_result[tag] = cycles;
                results[tag]++;
            end
        end
        if (tile_done) begin
            tag = int'(tile_done_tag);
            if (tag >= CASES-1)
                $fatal(1, "unexpected done tag=%0d", tag);
            if (done_cycle[tag] != 0 || results[tag] != entries[tag])
                $fatal(1, "early or duplicate done tag=%0d", tag);
            done_cycle[tag] = cycles;
        end
    endtask

    initial begin
        logic [255:0] stimulus;
        logic [31:0] rng;
        masks[0] = '1;
        masks[1] = 256'h1 << 255;
        masks[2] = (256'h1 << 37)-1;
        stimulus = '0;
        for (int c = 1; c < 256; c += 37)
            stimulus[c] = 1;
        masks[3] = stimulus;
        masks[4] = '0;
        drive_wave(-1);
        for (int tag = 0; tag < CASES; tag++) begin
            entries[tag] = int'(serial_count(masks[tag]));
            check_count(masks[tag]);
        end
        for (int bit_index = 0; bit_index < 256; bit_index++) begin
            check_count(256'h1 << bit_index);
            check_count(~(256'h1 << bit_index));
        end
        rng = 32'h5a255a25;
        for (int sample = 0; sample < 1024; sample++) begin
            for (int word_index = 0; word_index < 8; word_index++) begin
                rng ^= rng << 13;
                rng ^= rng >> 17;
                rng ^= rng << 5;
                stimulus[32*word_index +: 32] = rng;
            end
            check_count(stimulus);
        end
`ifndef VERILATOR
        stimulus = '1;
        stimulus[5] = 1'bx;
        stimulus[173] = 1'bz;
        check_count(stimulus);
`endif
        $display("PASS count vectors=1541 simulator=%s",
`ifdef VERILATOR
                 "Verilator");
`else
                 "XSim plus X/Z vector");
`endif

        repeat (3) @(posedge clk);
        for (int wave = 0; wave < CASES*II+32; wave++) begin
            @(negedge clk);
            rst_n = 1;
            drive_wave(wave);
            #1ps;
            if (tile_start) begin
                if (!ready)
                    $fatal(1, "ready stalled at II boundary wave=%0d", wave);
                launched++;
                if (tile_start_tag == 16'(CASES-1))
                    zero_cycle = wave+1;
            end
            @(posedge clk);
            #1ps;
            cycles++;
            check_outputs();
        end
        for (int tag = 0; tag < CASES; tag++) begin
            if (results[tag] != entries[tag] || (tag < CASES-1 && done_cycle[tag] == 0))
                $fatal(1, "missing results or completion tag=%0d", tag);
            $display("CASE tag=%0d count=%0d results=%0d first=%0d done=%0d",
                     tag, entries[tag], results[tag], first_result[tag], done_cycle[tag]);
        end
        // Original zero-mask semantics: descriptor is allocated but receives
        // no results, so it stays live and does not emit tile_done.
        if (launched != CASES || !busy || !ready ||
            done_cycle[CASES-1] != 0 || cycles-zero_cycle < II)
            $fatal(1, "zero-mask handling differs");
        @(negedge clk);
        drive_wave(-1);
        rst_n = 0;
        @(posedge clk);
        #1ps;
        cycles++;
        check_outputs();
        if (busy || !ready)
            $fatal(1, "reset did not clear zero-mask descriptor");
        $display("PASS Stage6 popcount workload cycles=%0d launched=%0d zero_pending=%0d",
                 cycles, launched, cycles-zero_cycle-1);
        $finish;
    end
endmodule
