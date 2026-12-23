// Verilator harness that serves helios_qshell_window_adapter over pipes.
//
// Input (stdin), repeated:  u32 length | QShell request record
// Output (stdout), per request:
//   u32 length | correction record (empty if the adapter dropped the request)
//   u32 length | native Helios response bytes of that request
//   u64 cycles from the first request beat to the last correction beat
// All integers are little-endian. The decoder is reset once at start; it
// keeps running between requests, as in hardware.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <vector>

#include "Vhelios_qshell_window_adapter.h"
#include "verilated.h"

namespace {

constexpr int kBeatBytes = 64;
constexpr uint64_t kTimeoutCycles = 2'000'000;

std::unique_ptr<Vhelios_qshell_window_adapter> top;
uint64_t cycles = 0;

void tick() {
    top->aclk = 0;
    top->eval();
    top->aclk = 1;
    top->eval();
    ++cycles;
}

bool read_exact(void* data, size_t count) {
    return fread(data, 1, count, stdin) == count;
}

void write_exact(const void* data, size_t count) {
    if (fwrite(data, 1, count, stdout) != count) std::exit(2);
}

template <typename Wide>
void set_beat(Wide& wide, const std::vector<uint8_t>& bytes, size_t offset) {
    for (int word = 0; word < kBeatBytes / 4; ++word) {
        uint32_t value = 0;
        for (int b = 0; b < 4; ++b) {
            size_t index = offset + word * 4 + b;
            if (index < bytes.size()) value |= uint32_t(bytes[index]) << (8 * b);
        }
        wide[word] = value;
    }
}

template <typename Wide>
void append_bytes(std::vector<uint8_t>& out, const Wide& wide, int words, int count) {
    for (int i = 0; i < count; ++i)
        out.push_back(uint8_t(wide[i / 4] >> (8 * (i % 4))));
    (void)words;
}

}  // namespace

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    top = std::make_unique<Vhelios_qshell_window_adapter>();
    top->aresetn = 0;
    top->in_tvalid = 0;
    top->out_tready = 1;
    for (int i = 0; i < 16; ++i) tick();
    top->aresetn = 1;
    for (int i = 0; i < 16; ++i) tick();

    constexpr int kResponseWords = sizeof(top->native_response) / 4;
    for (;;) {
        uint32_t length;
        if (!read_exact(&length, 4)) break;
        std::vector<uint8_t> request(length);
        if (!read_exact(request.data(), length)) return 1;

        uint64_t start = cycles;
        size_t beats = (length + kBeatBytes - 1) / kBeatBytes;
        for (size_t beat = 0; beat < beats; ++beat) {
            set_beat(top->in_tdata, request, beat * kBeatBytes);
            size_t valid = std::min<size_t>(kBeatBytes, length - beat * kBeatBytes);
            top->in_tkeep = valid == 64 ? ~0ull : ((1ull << valid) - 1);
            top->in_tlast = beat + 1 == beats;
            top->in_tvalid = 1;
            top->aclk = 0;
            top->eval();
            while (!top->in_tready) {
                tick();
                top->aclk = 0;
                top->eval();
                if (cycles - start > kTimeoutCycles) return 3;
            }
            tick();
        }
        top->in_tvalid = 0;

        std::vector<uint8_t> correction;
        uint64_t wait_start = cycles;
        bool done = false;
        while (!done) {
            top->aclk = 0;
            top->eval();
            if (top->out_tvalid && top->out_tready) {
                int count = __builtin_popcountll(top->out_tkeep);
                append_bytes(correction, top->out_tdata, 16, count);
                done = top->out_tlast;
            }
            tick();
            // A dropped request produces no response: give up after a while.
            if (!done && correction.empty() && cycles - wait_start > kTimeoutCycles) break;
        }
        uint64_t elapsed = cycles - start;

        std::vector<uint8_t> native;
        append_bytes(native, top->native_response, kResponseWords,
                     kResponseWords * 4);
        uint32_t out_length = correction.size();
        write_exact(&out_length, 4);
        write_exact(correction.data(), correction.size());
        uint32_t native_length = native.size();
        write_exact(&native_length, 4);
        write_exact(native.data(), native.size());
        write_exact(&elapsed, 8);
        fflush(stdout);
    }
    top->final();
    return 0;
}
