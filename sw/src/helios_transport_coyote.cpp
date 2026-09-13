#include <helios/helios_transport_coyote.h>

#include <algorithm>
#include <cstring>
#include <iostream>
#include <limits>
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

    if (bytes > std::numeric_limits<uint32_t>::max()) {
        throw std::runtime_error("Requested Coyote buffer exceeds allocation size limit");
    }

    const auto alloc_bytes = static_cast<uint32_t>(bytes);
    src_mem_ = reinterpret_cast<uint8_t*>(thread_.getMem({coyote::CoyoteAllocType::HPF, alloc_bytes}));
    dst_mem_ = reinterpret_cast<uint8_t*>(thread_.getMem({coyote::CoyoteAllocType::HPF, alloc_bytes}));

    if (!src_mem_ || !dst_mem_) {
        throw std::runtime_error("Failed to allocate Coyote buffers");
    }

    capacity_ = bytes;
}

std::vector<uint8_t> HeliosCoyoteTransport::roundtrip(
    const std::vector<uint8_t>& tx_bytes,
    std::size_t rx_window_bytes,
    std::chrono::milliseconds timeout,
    bool trim_trailing_zeros) {

    if (failed_epoch_) {
        throw std::runtime_error("Transport epoch failed; no retry or CTID reuse until operator establishes a fresh hardware/DMA epoch");
    }
    if (trim_trailing_zeros) {
        throw std::runtime_error("Trailing zero correction bytes are payload and must not be trimmed");
    }
    if (tx_bytes.empty()) {
        throw std::runtime_error("TX payload must not be empty");
    }

    if (rx_window_bytes == 0) {
        throw std::runtime_error("RX window must be greater than zero");
    }

    if (tx_bytes.size() > std::numeric_limits<uint32_t>::max()) {
        throw std::runtime_error("TX payload exceeds Coyote LOCAL_TRANSFER size limit");
    }

    if (rx_window_bytes > std::numeric_limits<uint32_t>::max()) {
        throw std::runtime_error("RX window exceeds Coyote LOCAL_TRANSFER size limit");
    }

    const std::size_t alloc_len = std::max(tx_bytes.size(), rx_window_bytes);
    ensure_capacity(alloc_len);

    std::memset(src_mem_, 0, tx_bytes.size());
    std::memset(dst_mem_, 0xa5, rx_window_bytes);
    std::memcpy(src_mem_, tx_bytes.data(), tx_bytes.size());

    coyote::localSg src_sg = {.addr = src_mem_, .len = static_cast<uint32_t>(tx_bytes.size()), .stream = 1};
    coyote::localSg dst_sg = {.addr = dst_mem_, .len = static_cast<uint32_t>(rx_window_bytes), .stream = 1};

    thread_.clearCompleted();
    // A failed invocation/completion does not prove queued hardware DMA drained.
    failed_epoch_ = true;
    thread_.invoke(coyote::CoyoteOper::LOCAL_TRANSFER, src_sg, dst_sg);

    const auto report = [&]() {
        std::cerr << "completion_read=" << thread_.checkCompleted(coyote::CoyoteOper::LOCAL_READ)
                  << " completion_write=" << thread_.checkCompleted(coyote::CoyoteOper::LOCAL_WRITE)
                  << " completion_transfer=" << thread_.checkCompleted(coyote::CoyoteOper::LOCAL_TRANSFER)
                  << " tx_descriptor_bytes=" << tx_bytes.size()
                  << " rx_descriptor_bytes=" << rx_window_bytes << " rx_sentinel=0xa5 RX_RAW_HEX=";
        const char* hex = "0123456789abcdef";
        for (std::size_t i = 0; i < rx_window_bytes; ++i) {
            std::cerr << hex[dst_mem_[i] >> 4] << hex[dst_mem_[i] & 15];
        }
        std::cerr << std::endl;
    };
    const auto t0 = std::chrono::steady_clock::now();
    while (thread_.checkCompleted(coyote::CoyoteOper::LOCAL_TRANSFER) != 1) {
        if (std::chrono::steady_clock::now() - t0 > timeout) {
            report();
            throw std::runtime_error("Timed out waiting for LOCAL_TRANSFER completion; stop requests and establish a fresh hardware/DMA epoch before context reuse. Software unpin/queue-work drain is not hardware DMA cancellation");
        }
        std::this_thread::sleep_for(std::chrono::microseconds(50));
    }

    report();
    failed_epoch_ = false;
    std::vector<uint8_t> rx(dst_mem_, dst_mem_ + rx_window_bytes);

    return rx;
}

} // namespace helios
