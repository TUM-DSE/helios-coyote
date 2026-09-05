`timescale 1ns / 1ps

// This PEs are written for Z type ancillas

module processing_unit #(
    parameter ADDRESS_WIDTH = 6,
    parameter NEIGHBOR_COUNT = 12,
    parameter ADDRESS = 0 // M,X,Z, address
) (
    clk,
    reset,
    measurement,
    measurement_out,
    global_stage,

    neighbor_fully_grown,
    neighbor_increase,
    neighbor_is_boundary,
    neighbor_is_error,

    input_data,
    output_data,

    odd,
    root,
    busy
);

`include "../../parameters/parameters.sv"

localparam EXPOSED_DATA_SIZE = ADDRESS_WIDTH + 1 + 1 + 1 + 1 + 3;
localparam ROOT_INDEX_WIDTH = NEIGHBOR_COUNT > 1 ? $clog2(NEIGHBOR_COUNT) : 1;

input clk;
input reset;
input measurement;
output measurement_out;
input [STAGE_WIDTH-1:0] global_stage;

input [NEIGHBOR_COUNT-1:0] neighbor_fully_grown;
output neighbor_increase;
input [NEIGHBOR_COUNT-1:0] neighbor_is_boundary;
output [NEIGHBOR_COUNT-1:0] neighbor_is_error;

input [NEIGHBOR_COUNT*EXPOSED_DATA_SIZE-1:0] input_data;
output [NEIGHBOR_COUNT*EXPOSED_DATA_SIZE-1:0] output_data;

(* EXTRACT_ENABLE = "NO" *) output reg [ADDRESS_WIDTH-1:0] root;
output reg odd;
output reg busy;

wire [NEIGHBOR_COUNT*ADDRESS_WIDTH-1:0] neighbor_root;
wire [NEIGHBOR_COUNT-1:0] neighbor_parent_vector;
wire [NEIGHBOR_COUNT-1:0] parent_odd;
wire [NEIGHBOR_COUNT - 1:0] child_cluster_parity;
wire [NEIGHBOR_COUNT - 1:0] child_touching_boundary;
wire [NEIGHBOR_COUNT - 1:0] child_peeling_complete;
wire [NEIGHBOR_COUNT - 1:0] child_peeling_m;
wire [NEIGHBOR_COUNT-1:0] parent_peeling_parity_completed;

genvar i;
generate
for (i = 0; i < NEIGHBOR_COUNT; i=i+1) begin: input_2d
    assign neighbor_root[(i+1)*ADDRESS_WIDTH-1 : i*ADDRESS_WIDTH] = input_data[i*EXPOSED_DATA_SIZE + ADDRESS_WIDTH-1 : i*EXPOSED_DATA_SIZE];
    assign neighbor_parent_vector[i] = input_data[i*EXPOSED_DATA_SIZE + ADDRESS_WIDTH + 1 -1];
    assign parent_odd[i] = input_data[i*EXPOSED_DATA_SIZE + ADDRESS_WIDTH + 2 -1];
    assign child_cluster_parity[i] = input_data[i*EXPOSED_DATA_SIZE + ADDRESS_WIDTH + 3 -1];
    assign child_touching_boundary[i] = input_data[i*EXPOSED_DATA_SIZE + ADDRESS_WIDTH + 4 -1];
    assign child_peeling_complete[i] = input_data[i*EXPOSED_DATA_SIZE + ADDRESS_WIDTH + 5 -1];
    assign child_peeling_m[i] = input_data[i*EXPOSED_DATA_SIZE + ADDRESS_WIDTH + 6 -1];
    assign parent_peeling_parity_completed[i] = input_data[i*EXPOSED_DATA_SIZE + ADDRESS_WIDTH + 7 -1];
end
endgenerate

(* EXTRACT_ENABLE = "NO" *) reg [NEIGHBOR_COUNT-1:0] parent_vector;
reg [NEIGHBOR_COUNT-1:0] odd_to_children;
reg cluster_parity;
reg cluster_touching_boundary;
reg peeling_complete;
reg peeling_m;
reg peeling_parity_completed;
wire [NEIGHBOR_COUNT-1:0] root_update_capture_candidates;

generate
for (i = 0; i < NEIGHBOR_COUNT; i=i+1) begin: output_2d
    // Keep one physical root copy at each directional output. Every copy and
    // the local root commit from the same registered comparator result on the
    // same edge, so this bounds distribution fanout without adding a cycle.
    (* KEEP = "TRUE", DONT_TOUCH = "TRUE", EXTRACT_ENABLE = "NO" *)
    reg [ADDRESS_WIDTH-1:0] root_to_neighbor_q;
    always@(posedge clk) begin
        if(stage == STAGE_MEASUREMENT_LOADING) begin
            root_to_neighbor_q <= ADDRESS;
        end else if(stage == STAGE_MERGE && root_update_pending) begin
            root_to_neighbor_q <= root_candidate_value;
        end else begin
            root_to_neighbor_q <= root;
        end
    end

    assign root_update_capture_candidates[i] = neighbor_fully_grown[i] &&
        !neighbor_is_boundary[i] &&
        neighbor_root[i*ADDRESS_WIDTH +: ADDRESS_WIDTH] < root_to_neighbor_q;
    assign output_data[i*EXPOSED_DATA_SIZE + ADDRESS_WIDTH-1 : i*EXPOSED_DATA_SIZE] = root_to_neighbor_q;
    assign output_data[i*EXPOSED_DATA_SIZE + ADDRESS_WIDTH + 1 -1]  = parent_vector[i];
    assign output_data[i*EXPOSED_DATA_SIZE + ADDRESS_WIDTH + 2 -1]  = odd_to_children[i];
    assign output_data[i*EXPOSED_DATA_SIZE + ADDRESS_WIDTH + 3 -1]  = cluster_parity;
    assign output_data[i*EXPOSED_DATA_SIZE + ADDRESS_WIDTH + 4 -1]  = cluster_touching_boundary;
    assign output_data[i*EXPOSED_DATA_SIZE + ADDRESS_WIDTH + 5 -1]  = peeling_complete;
    assign output_data[i*EXPOSED_DATA_SIZE + ADDRESS_WIDTH + 6 -1]  = peeling_m;
    assign output_data[i*EXPOSED_DATA_SIZE + ADDRESS_WIDTH + 7 -1]  = peeling_parity_completed;
end
endgenerate

reg [STAGE_WIDTH - 1 : 0] stage;
reg [STAGE_WIDTH - 1 : 0] last_stage;

// stage is always equal to global_stage
always@(posedge clk) begin
    if(reset) begin
        stage <= STAGE_IDLE;
        last_stage <= STAGE_IDLE;
    end else begin
        stage <= global_stage;
        last_stage <= stage;
    end
end

// Load the measurement
reg m;
always@(posedge clk) begin
    if(reset) begin
        m <= 0;
    end else if(stage == STAGE_MEASUREMENT_LOADING) begin
        m <= measurement;
    end
end

assign measurement_out = m;

// Increase growth during the growth stage
assign neighbor_increase = odd && (stage == STAGE_GROW) && (last_stage != STAGE_GROW);

// Root is the minimum of valid neighboring roots. The existing capture cycle
// lives at the comparator midpoint: ordered group winners are registered and
// the remaining levels reduce value, index, and one-hot winner metadata in the
// same order. Parent selection therefore reaches commit as a selected one-hot
// vector instead of a selected-index decode.
wire root_candidate_valid;
wire root_candidate_less_than_root;
wire [ADDRESS_WIDTH - 1 : 0] root_candidate_value;
wire [ROOT_INDEX_WIDTH - 1 : 0] root_candidate_index;
wire [NEIGHBOR_COUNT - 1 : 0] root_candidate_onehot;
reg root_update_hold;
wire root_update_pending = root_candidate_less_than_root;
wire root_update_capture_pending = |root_update_capture_candidates;

min_val_less_8x_with_index #(
    .DATA_WIDTH(ADDRESS_WIDTH),
    .CHANNEL_COUNT(NEIGHBOR_COUNT),
    .INDEX_WIDTH(ROOT_INDEX_WIDTH)
) u_tree_compare_solver (
    .clk(clk),
    .clear(reset || stage != STAGE_MERGE),
    .values(neighbor_root),
    .valids(neighbor_fully_grown & ~neighbor_is_boundary),
    .reference_value(root),
    .result(root_candidate_value),
    .selected_valid(root_candidate_valid),
    .selected_less_than_reference(root_candidate_less_than_root),
    .selected_index(root_candidate_index),
    .output_valids(root_candidate_onehot)
);

// Keep global convergence busy across the cycle in which neighboring units
// capture this unit's newly committed root. The comparator boundary itself is
// cleared outside MERGE, preventing stale candidates from crossing stages.
always@(posedge clk) begin
    if(reset || stage != STAGE_MERGE) begin
        root_update_hold <= 0;
    end else begin
        root_update_hold <= root_update_pending;
    end
end

wire [ADDRESS_WIDTH-1:0] root_next =
    (stage == STAGE_MEASUREMENT_LOADING) ? ADDRESS[ADDRESS_WIDTH-1:0] :
    ((stage == STAGE_MERGE && root_update_pending) ? root_candidate_value : root);
wire [NEIGHBOR_COUNT-1:0] parent_vector_next =
    (stage == STAGE_MEASUREMENT_LOADING) ? {NEIGHBOR_COUNT{1'b0}} :
    ((stage == STAGE_MERGE && root_update_pending) ? root_candidate_onehot : parent_vector);

always@(posedge clk) begin
    root <= root_next;
    parent_vector <= parent_vector_next;
end

// Calculate the sub-tree parity and sub_tree touching boundary

wire next_cluster_parity = (^(neighbor_parent_vector & child_cluster_parity)) ^ m;
wire next_cluster_touching_boundary = (|(neighbor_parent_vector & child_touching_boundary)) | (|neighbor_is_boundary);

always@(posedge clk) begin
    if(stage == STAGE_MEASUREMENT_LOADING) begin
        cluster_parity <= measurement;
        cluster_touching_boundary <= 0;
    end else begin
        if (stage == STAGE_MERGE) begin
            cluster_parity <= next_cluster_parity;
            cluster_touching_boundary <= next_cluster_touching_boundary;
        end
    end
end

// Calculate cluster odd if you are the root.
// If not pass parents odd data
// This function also passes odd infomration to children for peeling purposes
always@(posedge clk) begin
    if(stage == STAGE_MEASUREMENT_LOADING) begin
        odd <= measurement;
        odd_to_children <= (measurement ? 12'hfff : 0);
    end else begin
        if (stage == STAGE_MERGE) begin
            if(|parent_vector) begin
                odd <= |(parent_vector & parent_odd);
                odd_to_children <= (|(parent_vector & parent_odd) ? 12'hfff  : 0);
            end else begin
                odd <= next_cluster_parity & !next_cluster_touching_boundary;
                odd_to_children <= ((next_cluster_parity & !next_cluster_touching_boundary) ? 12'hfff  : 0);
            end
        end else if(stage == STAGE_PEELING) begin
            if(~(|parent_vector)) begin
                if(!next_cluster_parity) begin // The cluster has even number of vertices
                    odd <= 0;
                    odd_to_children <= 0;
                end else begin // The cluster has odd number of vertices
                    if(|neighbor_is_boundary) begin // I am the boundary
                        odd <= 1;
                        odd_to_children <= 0;
                    end else begin // I am not the boundary
                        odd <= 1;
                        casex (neighbor_parent_vector & child_touching_boundary)
                            12'b1xxxxxxxxxxx: odd_to_children <= 12'b100000000000;
                            12'b01xxxxxxxxxx: odd_to_children <= 12'b010000000000;
                            12'b001xxxxxxxxx: odd_to_children <= 12'b001000000000;
                            12'b0001xxxxxxxx: odd_to_children <= 12'b000100000000;
                            12'b00001xxxxxxx: odd_to_children <= 12'b000010000000;
                            12'b000001xxxxxx: odd_to_children <= 12'b000001000000;
                            12'b0000001xxxxx: odd_to_children <= 12'b000000100000;
                            12'b00000001xxxx: odd_to_children <= 12'b000000010000;
                            12'b000000001xxx: odd_to_children <= 12'b000000001000;
                            12'b0000000001xx: odd_to_children <= 12'b000000000100;
                            12'b00000000001x: odd_to_children <= 12'b000000000010;
                            12'b000000000001: odd_to_children <= 12'b000000000001;
                            // Default case
                            default: odd_to_children <= 12'b000000000000;
                        endcase
                    end
                end
            end else begin
                if(|(parent_vector & parent_odd)) begin //My parent is odd
                    if(|neighbor_is_boundary) begin // I am the boundary
                        odd <= 1;
                        odd_to_children <= 0;
                    end else begin // I am not the boundary
                        odd <= 0;
                        casex (neighbor_parent_vector & child_touching_boundary)
                            12'b1xxxxxxxxxxx: odd_to_children <= 12'b100000000000;
                            12'b01xxxxxxxxxx: odd_to_children <= 12'b010000000000;
                            12'b001xxxxxxxxx: odd_to_children <= 12'b001000000000;
                            12'b0001xxxxxxxx: odd_to_children <= 12'b000100000000;
                            12'b00001xxxxxxx: odd_to_children <= 12'b000010000000;
                            12'b000001xxxxxx: odd_to_children <= 12'b000001000000;
                            12'b0000001xxxxx: odd_to_children <= 12'b000000100000;
                            12'b00000001xxxx: odd_to_children <= 12'b000000010000;
                            12'b000000001xxx: odd_to_children <= 12'b000000001000;
                            12'b0000000001xx: odd_to_children <= 12'b000000000100;
                            12'b00000000001x: odd_to_children <= 12'b000000000010;
                            12'b000000000001: odd_to_children <= 12'b000000000001;
                            // Default case
                            default: odd_to_children <= 12'b000000000000;
                        endcase
                    end
                end else begin  //My parent is not odd
                    odd <= 0;
                    odd_to_children <= 0;
                end
            end
        end
    end
end

// Peeling logic.

// Calculate peeling_parity complete
always@(posedge clk) begin
    if(reset) begin
        peeling_parity_completed <= 0;
    end else begin
        if (stage == STAGE_MEASUREMENT_LOADING) begin
            peeling_parity_completed <= 0;
        end else if(stage == STAGE_PEELING) begin
            if(~(|parent_vector)) begin
                peeling_parity_completed <= 1;
            end else begin
                peeling_parity_completed <= |(parent_vector & parent_peeling_parity_completed);
            end
        end
    end
end

// Calculate peeling complete
wire some_child_is_not_peeling_complete = (|(neighbor_parent_vector & (~child_peeling_complete))) || ~peeling_parity_completed;

always@(posedge clk) begin
    if(reset) begin
        peeling_complete <= 0;
    end else begin
        if (stage == STAGE_MEASUREMENT_LOADING) begin
            peeling_complete <= 0;
        end else begin
            if(stage == STAGE_PEELING) begin
                peeling_complete <= !some_child_is_not_peeling_complete;
            end
        end
    end
end

// If peeling complete, absorb children's m while marking the errors
always@(posedge clk) begin
    if(reset) begin
        peeling_m <= 0;
    end else begin
        if (stage == STAGE_PEELING && last_stage != STAGE_PEELING) begin
            peeling_m <= m;
        end else begin
            if(stage == STAGE_PEELING && !some_child_is_not_peeling_complete) begin
                peeling_m <= m ^ (^(neighbor_parent_vector & child_peeling_m)) ^ odd;
            end
        end
    end
end

reg [NEIGHBOR_COUNT-1:0] neighbor_is_error_internal;
reg [NEIGHBOR_COUNT-1:0] neighbor_is_error_border;
always@(*) begin
    if(stage == STAGE_PEELING && !some_child_is_not_peeling_complete) begin
        neighbor_is_error_internal = neighbor_parent_vector & child_peeling_m;
    end else begin
        neighbor_is_error_internal = 12'b0;
    end
end

always@(*) begin
    if(stage == STAGE_PEELING && !some_child_is_not_peeling_complete && odd) begin
        casex (neighbor_is_boundary)
            12'b1xxxxxxxxxxx: neighbor_is_error_border = 12'b100000000000;
            12'b01xxxxxxxxxx: neighbor_is_error_border = 12'b010000000000;
            12'b001xxxxxxxxx: neighbor_is_error_border = 12'b001000000000;
            12'b0001xxxxxxxx: neighbor_is_error_border = 12'b000100000000;
            12'b00001xxxxxxx: neighbor_is_error_border = 12'b000010000000;
            12'b000001xxxxxx: neighbor_is_error_border = 12'b000001000000;
            12'b0000001xxxxx: neighbor_is_error_border = 12'b000000100000;
            12'b00000001xxxx: neighbor_is_error_border = 12'b000000010000;
            12'b000000001xxx: neighbor_is_error_border = 12'b000000001000;
            12'b0000000001xx: neighbor_is_error_border = 12'b000000000100;
            12'b00000000001x: neighbor_is_error_border = 12'b000000000010;
            12'b000000000001: neighbor_is_error_border = 12'b000000000001;
            default: neighbor_is_error_border = 12'b000000000000; // Default case
        endcase
    end else begin
        neighbor_is_error_border = 12'b0;
    end
end

assign neighbor_is_error = neighbor_is_error_internal | neighbor_is_error_border;

// Calculate busy
always@(posedge clk) begin
    if(reset) begin
        busy <= 0;
    end else begin
        if (stage == STAGE_MERGE) begin
            if( root_update_capture_pending || root_update_pending || root_update_hold ||
                 next_cluster_parity != cluster_parity ||
                 next_cluster_touching_boundary != cluster_touching_boundary ||
                 (|(parent_vector) & (|(parent_vector & parent_odd) != odd)) ||
                 (~|(parent_vector) && ((next_cluster_parity & !next_cluster_touching_boundary) != odd))
            )  begin
                busy <= 1;
            end else begin
                busy <= 0;
            end
        end else if (stage == STAGE_PEELING) begin
            // busy <= !peeling_complete;
            busy <= some_child_is_not_peeling_complete;
        end
    end
end
            

endmodule