#include <helios/helios_transport_coyote.h>
#include <iostream>
#include <stdexcept>

int main() {
    using namespace std::chrono_literals;
    helios::HeliosCoyoteTransport transport;
    const std::vector<uint8_t> request(95, 0);
    auto response = transport.roundtrip(request, 258, 1ms);
    if (coyote::tx_length != 95 || coyote::rx_length != 258 || response.size() != 258 || response.back() != 0)
        throw std::runtime_error("exact descriptor length/trailing-zero retention failed");
    auto invokes = coyote::invocations;
    try {
        transport.roundtrip(request, 258, 1ms, true);
        throw std::logic_error("trim accepted");
    } catch (const std::runtime_error&) {}
    if (invokes != coyote::invocations) throw std::runtime_error("trim rejection submitted DMA");
    coyote::complete = false;
    try {
        transport.roundtrip(request, 258, 0ms);
        throw std::logic_error("timeout accepted");
    } catch (const std::runtime_error&) {}
    invokes = coyote::invocations;
    coyote::complete = true;
    try {
        transport.roundtrip(request, 258, 1ms);
        throw std::logic_error("failed epoch reused");
    } catch (const std::runtime_error&) {}
    if (invokes != coyote::invocations) throw std::runtime_error("failed epoch submitted DMA");
    helios::HeliosCoyoteTransport failed_invocation;
    coyote::fail_invoke = true;
    try {
        failed_invocation.roundtrip(request, 258, 1ms);
        throw std::logic_error("invocation failure accepted");
    } catch (const std::runtime_error&) {}
    invokes = coyote::invocations;
    coyote::fail_invoke = false;
    try {
        failed_invocation.roundtrip(request, 258, 1ms);
        throw std::logic_error("failed invocation reused");
    } catch (const std::runtime_error&) {}
    if (invokes != coyote::invocations) throw std::runtime_error("failed invocation submitted DMA");
    std::cout << "exact DMA geometry, zero retention, timeout/invocation retry rejection PASS\n";
}
