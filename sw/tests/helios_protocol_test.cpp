#include <iostream>
#include <vector>

#include <helios/helios_protocol.h>

int main() {
    helios::HeliosDecodeRequest req;
    req.include_start_decoding = true;
    req.measurement_bytes = {0xaa, 0x55, 0x12};

    const auto tx = helios::encode_request(req);
    const std::vector<uint8_t> expected_tx = {0x01, 0x02, 0xaa, 0x55, 0x12};
    if (tx != expected_tx) {
        std::cerr << "encode_request selftest failed\n";
        return 1;
    }

    const std::vector<uint8_t> rx = {0x09, 0x01, 0x23, 0xde, 0xad};
    const auto rsp = helios::decode_response(rx);
    if (rsp.iteration_count != 0x09 || rsp.cycle_count != 0x0123 || rsp.correction_bytes != std::vector<uint8_t>({0xde, 0xad})) {
        std::cerr << "decode_response selftest failed\n";
        return 1;
    }

    std::cout << "helios_protocol_selftest: OK\n";
    return 0;
}
