#include <helios/helios_transport_coyote.h>

#include <algorithm>
#include <cstring>
#include <stdexcept>
#include <thread>
#include <unistd.h>

namespace helios {

HeliosCoyoteTransport::HeliosCoyoteTransport(int32_t vfpga_id, bool use_hugepages)
    : thread_(vfpga_id, getpid()), src_mem_(nullptr), dst_mem_(nullptr), capacity_(0) {
    (void)use_hugepages;
}

void HeliosCoyoteTransport::ensure_capacity(std::size_t bytes) {
    if (bytes <= capacity_) {
        return;
    }

    src_mem_ = reinterpret_cast<uint8_t*>(thread_.getMem({coyote::CoyoteAllocType::HPF, bytes}));
    dst_mem_ = reinterpret_cast<uint8_t*>(thread_.getMem({coyote::CoyoteAllocType::HPF, bytes}));

    if (!src_mem_ || !dst_mem_) {
        throw std::runtime_error("Failed to allocate Coyote buffers");
    }

    capacity_ = bytes;
}

std::vector<uint8_t> HeliosCoyoteTransport::roundtrip(
    const std::vector<uint8_t>& tx_bytes,
    std::size_t rx_window_bytes,
    std::chrono::milliseconds timeout) {

    if (tx_bytes.empty()) {
        throw std::runtime_error("TX payload must not be empty");
    }

    const std::size_t dma_len = std::max(tx_bytes.size(), rx_window_bytes);
    ensure_capacity(dma_len);

    std::memset(src_mem_, 0, dma_len);
    std::memset(dst_mem_, 0, dma_len);
    std::memcpy(src_mem_, tx_bytes.data(), tx_bytes.size());

    coyote::localSg src_sg = {.addr = src_mem_, .len = static_cast<uint32_t>(dma_len), .stream = 1};
    coyote::localSg dst_sg = {.addr = dst_mem_, .len = static_cast<uint32_t>(dma_len), .stream = 1};

    thread_.clearCompleted();
    thread_.invoke(coyote::CoyoteOper::LOCAL_TRANSFER, src_sg, dst_sg);

    const auto t0 = std::chrono::steady_clock::now();
    while (thread_.checkCompleted(coyote::CoyoteOper::LOCAL_TRANSFER) != 1) {
        if (std::chrono::steady_clock::now() - t0 > timeout) {
            throw std::runtime_error("Timed out waiting for LOCAL_TRANSFER completion");
        }
        std::this_thread::sleep_for(std::chrono::microseconds(50));
    }

    std::vector<uint8_t> rx(dst_mem_, dst_mem_ + dma_len);

    while (!rx.empty() && rx.back() == 0) {
        rx.pop_back();
    }

    return rx;
}

} // namespace helios
