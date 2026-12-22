#pragma once
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
#include <stdexcept>
#include <vector>
namespace coyote {
enum class CoyoteAllocType { HPF };
enum class CoyoteOper { LOCAL_READ, LOCAL_WRITE, LOCAL_TRANSFER };
struct allocation { CoyoteAllocType type; uint32_t size; };
struct localSg { void* addr; uint32_t len; int stream; };
inline uint32_t tx_length = 0, rx_length = 0;
inline bool complete = true;
inline bool fail_invoke = false;
inline unsigned invocations = 0;
class cThread {
    std::vector<void*> allocations;
public:
    cThread(int32_t, int) {}
    ~cThread() { for (auto p : allocations) std::free(p); }
    void* getMem(allocation a) { auto p = std::malloc(a.size); allocations.push_back(p); return p; }
    void clearCompleted() {}
    void invoke(CoyoteOper, localSg tx, localSg rx) {
        ++invocations; tx_length = tx.len; rx_length = rx.len;
        if (fail_invoke) throw std::runtime_error("injected invocation failure");
        if (const char* path = std::getenv("MOCK_RX_FILE")) {
            std::ifstream file(path, std::ios::binary);
            std::vector<char> bytes((std::istreambuf_iterator<char>(file)), {});
            if (bytes.size() > rx.len) throw std::runtime_error("fixture exceeds descriptor");
            std::memcpy(rx.addr, bytes.data(), bytes.size());
        } else {
            std::memset(rx.addr, 0, rx.len);
        }
    }
    unsigned checkCompleted(CoyoteOper) { return complete ? 1 : 0; }
};
}
