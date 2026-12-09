`timescale 1ns / 1ps
`include "decode256_config.vh"
// Parameterized 256-PE Decode array for A[M,K] * B[K,N] = C[M,N].
// M/K/N are logical dimensions. ROWS/COLS describe only the physical array.
module PE_Array_decode_256_shared #(
    parameter int ROWS=1, COLS=256,
    parameter int FINALIZER_LANES=`DECODE256_FINALIZER_LANES,
    parameter int W=`DECODE256_ACC_W, F=`DECODE256_ACC_F,
    parameter int FINALIZER_LATENCY=`DECODE256_FINALIZER_LATENCY,
    parameter int TILE_TAG_W=`DECODE256_TILE_TAG_W,
    parameter int TILE_II=`DECODE256_TILE_II,

    parameter int ROW_TAG_W=(ROWS<=1)?1:$clog2(ROWS),
    parameter int COL_TAG_W=(COLS<=1)?1:$clog2(COLS),

    localparam int TOTAL_PES=ROWS*COLS,
    localparam int TREE_INPUTS=`DECODE256_TREE_INPUTS,
    localparam int GROUPS_PER_ROW=FINALIZER_LANES/ROWS,
    localparam int DESC_ENTRIES=`DECODE256_DESC_ENTRIES,
    localparam int DESC_INDEX_W=(DESC_ENTRIES<=1)?1:$clog2(DESC_ENTRIES),
    localparam int LAUNCH_GAP_W=(TILE_II<=1)?1:$clog2(TILE_II),
    localparam int ACTIVE_ROWS_W=$clog2(ROWS+1),
    localparam int ACTIVE_COLS_W=$clog2(COLS+1)
)(
    input logic clk, rst_n,
    input logic [15:0] a_left [ROWS],
    input logic a_valid_left [ROWS], 
    input logic init_left [ROWS], 
    input logic last_left [ROWS],
    input logic [TILE_TAG_W-1:0] tile_tag_left [ROWS],
    input logic [15:0] b_top [COLS],
    input logic b_valid_top [COLS],

    input logic [15:0] c_seed [ROWS][COLS],

    input logic tile_start,
    input logic [TILE_TAG_W-1:0] tile_start_tag,
    input logic [ROWS-1:0] tile_row_mask,
    input logic [COLS-1:0] tile_col_mask,

    output logic ready, busy, tile_done,
    output logic [TILE_TAG_W-1:0] tile_done_tag,

    output logic [31:0] result [FINALIZER_LANES],

    output logic result_valid [FINALIZER_LANES],

    output logic [ROW_TAG_W-1:0] result_row [FINALIZER_LANES],
    output logic [COL_TAG_W-1:0] result_col [FINALIZER_LANES],
    output logic [TILE_TAG_W-1:0] result_tile [FINALIZER_LANES],
    output logic result_collision [FINALIZER_LANES]
);

logic [15:0] a_link [ROWS][COLS+1], b_link [ROWS+1][COLS];
logic a_valid_link [ROWS][COLS+1], init_link [ROWS][COLS+1];

logic last_link [ROWS][COLS+1], b_valid_link [ROWS+1][COLS];
logic [TILE_TAG_W-1:0] tile_tag_link [ROWS][COLS+1];
logic [W-1:0] raw_s [ROWS][COLS], raw_c [ROWS][COLS];
logic raw_valid [ROWS][COLS];
logic [TILE_TAG_W-1:0] raw_tile [ROWS][COLS];

logic [W-1:0] tree_s [FINALIZER_LANES][TREE_INPUTS];
logic [W-1:0] tree_c [FINALIZER_LANES][TREE_INPUTS];

logic [ROW_TAG_W-1:0] tree_row [FINALIZER_LANES][TREE_INPUTS];
logic [COL_TAG_W-1:0] tree_col [FINALIZER_LANES][TREE_INPUTS];
logic [TILE_TAG_W-1:0] tree_tile [FINALIZER_LANES][TREE_INPUTS];

logic tree_valid [FINALIZER_LANES][TREE_INPUTS];
logic [LAUNCH_GAP_W-1:0] launch_gap;
logic desc_valid [DESC_ENTRIES];
logic [TILE_TAG_W-1:0] desc_tag [DESC_ENTRIES];
logic [8:0] desc_expected [DESC_ENTRIES],desc_received [DESC_ENTRIES];
logic [4:0] desc_matches [DESC_ENTRIES];
logic desc_complete [DESC_ENTRIES];

logic free_found,completion_found;
logic [DESC_INDEX_W-1:0] free_index;
logic [ACTIVE_ROWS_W-1:0] active_rows_comb;
logic [ACTIVE_COLS_W-1:0] active_cols_comb;
logic [TILE_TAG_W-1:0] completion_tag;

generate
    if (COLS == 256) begin : G_BALANCED_COL_COUNT
        decode256_col_count_256 u_count(.mask(tile_col_mask), .count(active_cols_comb));
    end else begin : G_SERIAL_COL_COUNT
        always_comb begin
            active_cols_comb = '0;
            for (int c = 0; c < COLS; c++)
                if (tile_col_mask[c])
                    active_cols_comb++;
        end
    end
endgenerate

initial begin
    if(TOTAL_PES!=`DECODE256_TOTAL_PES)
        $error("Decode256 requires exactly 256 PEs");
    if(FINALIZER_LANES!=`DECODE256_FINALIZER_LANES)
        $error("Decode256 requires exactly 16 result trees/finalizers");
    if((FINALIZER_LANES%ROWS)!=0)
        $error("ROWS must divide FINALIZER_LANES");
    if((COLS/GROUPS_PER_ROW)!=TREE_INPUTS)
        $error("Each Decode256 result tree must have exactly 16 PE sources");
    if(COLS>TILE_II)
        $error("Decode256 static mapping requires COLS <= TILE_II");
    if(TILE_II<1)
        $error("TILE_II must be positive");
end

always_comb begin
    free_found=0;
    free_index=0;
    active_rows_comb=0;
    completion_found=0;
    completion_tag='0;
    busy=0;
    for(int r=0;r<ROWS;r++) 
        if(tile_row_mask[r]) 
            active_rows_comb++;
    for(int d=0;d<DESC_ENTRIES;d++) begin
        busy|=desc_valid[d];desc_matches[d]='0;
        if(!desc_valid[d]&&!free_found) begin
            free_found=1;
            free_index=DESC_INDEX_W'(d);
        end
        for(int lane=0;lane<FINALIZER_LANES;lane++)
            if(desc_valid[d]&&result_valid[lane]&&result_tile[lane]==desc_tag[d])
                desc_matches[d]=desc_matches[d]+1'b1;
        desc_complete[d]=desc_valid[d]&&(desc_matches[d]!=0)&&
          (desc_received[d]+desc_matches[d]>=desc_expected[d]);
        if(desc_complete[d]&&!completion_found) begin
            completion_found=1;
            completion_tag=desc_tag[d];
        end
    end
end

assign ready=(launch_gap==0)&&free_found;

always_ff @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        launch_gap<='0;tile_done<=0;tile_done_tag<='0;
        for(int d=0;d<DESC_ENTRIES;d++) begin
            desc_valid[d]<=0;
            desc_tag[d]<='0;
            desc_expected[d]<='0;
            desc_received[d]<='0;
        end
    end else begin
        tile_done<=completion_found;
        if(completion_found) 
            tile_done_tag<=completion_tag;
        if(tile_start&&ready) 
            launch_gap<=LAUNCH_GAP_W'(TILE_II-1);
        else if(launch_gap!=0) 
            launch_gap<=launch_gap-1'b1;
        // Retire each entry locally.  Avoiding a dynamic completion-indexed
        // write removes the result-tag -> descriptor-table feedback path.
        for(int d=0;d<DESC_ENTRIES;d++) begin
            if(desc_complete[d]) begin
                desc_valid[d]<=0;
                desc_received[d]<='0;
            end else if(desc_valid[d]&&desc_matches[d]!=0) begin
                desc_received[d]<=
                desc_received[d]+desc_matches[d];
            end
        end
        // Allocation only uses an entry that was already free before this
        // edge.  At the configured TILE_II the 16-entry table has ample headroom;
        // a full table therefore stalls for one edge instead of creating a
        // completion-to-allocation combinational feedback path.
        if(tile_start&&ready) begin
            desc_valid[free_index]<=1;
            desc_tag[free_index]<=tile_start_tag;
            desc_expected[free_index]<=active_rows_comb*active_cols_comb;
            desc_received[free_index]<='0;
        end
    end
end

generate
for(genvar r=0;r<ROWS;r++) begin:G_LEFT
    assign a_link[r][0]=a_left[r];
     assign a_valid_link[r][0]=a_valid_left[r];
    assign init_link[r][0]=init_left[r]; 
    assign last_link[r][0]=last_left[r];
    assign tile_tag_link[r][0]=tile_tag_left[r];
end

for(genvar c=0;c<COLS;c++) begin:G_TOP
    assign b_link[0][c]=b_top[c]; 
    assign b_valid_link[0][c]=b_valid_top[c];
end

for(genvar r=0;r<ROWS;r++) begin:G_ROW
  for(genvar c=0;c<COLS;c++) begin:G_COL
    PE_fmac_accum #(
      .W(W),
      .F(F),
      .TILE_TAG_W(TILE_TAG_W)
    ) u_pe(
      .clk(clk),
      .rst_n(rst_n),
      .a_left(a_link[r][c]),
      .a_valid_left(a_valid_link[r][c]),
      .init_left(init_link[r][c]),
      .last_left(last_link[r][c]),
      .tile_tag_left(tile_tag_link[r][c]),
      .b_top(b_link[r][c]),
      .b_valid_top(b_valid_link[r][c]),
      .c_seed(c_seed[r][c]),
      .a_right(a_link[r][c+1]),
      .a_valid_right(a_valid_link[r][c+1]),
      .init_right(init_link[r][c+1]),
      .last_right(last_link[r][c+1]),
      .tile_tag_right(tile_tag_link[r][c+1]),
      .b_bottom(b_link[r+1][c]),
      .b_valid_bottom(b_valid_link[r+1][c]),
      .acc_s(raw_s[r][c]),
      .acc_c(raw_c[r][c]),
      .acc_valid(raw_valid[r][c]),
      .acc_tile_tag(raw_tile[r][c]));

    // r=pe_index/COLS 和 c=pe_index%COLS。
    // 这些方程构成从所有 256 个 PE 到 16x16 输入的双射。
    localparam int TREE_LANE=r+ROWS*(c%GROUPS_PER_ROW);
    localparam int TREE_SLOT=c/GROUPS_PER_ROW;
    assign tree_s[TREE_LANE][TREE_SLOT]=raw_s[r][c];
    assign tree_c[TREE_LANE][TREE_SLOT]=raw_c[r][c];
    assign tree_row[TREE_LANE][TREE_SLOT]=ROW_TAG_W'(r);
    assign tree_col[TREE_LANE][TREE_SLOT]=COL_TAG_W'(c);
    assign tree_tile[TREE_LANE][TREE_SLOT]=raw_tile[r][c];
    assign tree_valid[TREE_LANE][TREE_SLOT]=raw_valid[r][c];
  end
end

for(genvar lane=0;lane<FINALIZER_LANES;lane++) begin:G_TREE
    logic [W-1:0] selected_s,selected_c;
    logic [ROW_TAG_W-1:0] selected_row,row_pipe[FINALIZER_LATENCY];
    logic [COL_TAG_W-1:0] selected_col,col_pipe[FINALIZER_LATENCY];
    logic [TILE_TAG_W-1:0] selected_tile,tile_pipe[FINALIZER_LATENCY];
    logic selected_valid;
    PE_result_tree_tagged_16 #(
      .W(W),.ROW_TAG_W(ROW_TAG_W),
      .COL_TAG_W(COL_TAG_W),
      .TILE_TAG_W(TILE_TAG_W)
    ) u_tree(
      .clk(clk),
      .rst_n(rst_n),
      .s_in(tree_s[lane]),
      .c_in(tree_c[lane]),
      .row_in(tree_row[lane]),
      .col_in(tree_col[lane]),
      .tile_in(tree_tile[lane]),
      .valid_in(tree_valid[lane]),

      .s_out(selected_s),
      .c_out(selected_c),
      .row_out(selected_row),
      .col_out(selected_col),
      .tile_out(selected_tile),
      .valid_out(selected_valid),
      .collision(result_collision[lane]));

    FMAC_finalizer #(
      .W(W),.F(F)
    ) u_finalizer(
      .clk(clk),
      .rst_n(rst_n),
      .acc_s_in(selected_s),
      .acc_c_in(selected_c),
      .in_valid(selected_valid),

      .sum(result[lane]),
      .out_valid(result_valid[lane]));


    always_ff @(posedge clk or negedge rst_n) begin
      if(!rst_n) 
        for(int d=0;d<FINALIZER_LATENCY;d++) begin
            row_pipe[d]<='0; 
            col_pipe[d]<='0;
            tile_pipe[d]<='0; 
        end
      else begin 
        row_pipe[0]<=selected_row; 
        col_pipe[0]<=selected_col;
        tile_pipe[0]<=selected_tile;

        for(int d=1;d<FINALIZER_LATENCY;d++) begin
          row_pipe[d]<=row_pipe[d-1]; 
          col_pipe[d]<=col_pipe[d-1];
          tile_pipe[d]<=tile_pipe[d-1]; 
          end
      end
    end
    
    assign result_row[lane]=row_pipe[FINALIZER_LATENCY-1];
    assign result_col[lane]=col_pipe[FINALIZER_LATENCY-1];
    assign result_tile[lane]=tile_pipe[FINALIZER_LATENCY-1];
end
endgenerate

endmodule
