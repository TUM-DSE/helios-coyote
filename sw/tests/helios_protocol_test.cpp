#include <iostream>
#include <vector>

#include <helios/helios_protocol.h>
#include <helios/helios_qshell_protocol.h>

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

    helios::qshell::RecordHeader header;
    header.context_id = 0x1234;
    header.round_id = 0x89abcdef;
    header.schema_id = 0x4567;
    header.flags = helios::qshell::flag_end_of_round;
    header.route_id = 0x7777;

    const auto qshell_tx = helios::qshell::encode_request(header, req);
    const std::vector<uint8_t> expected_qshell_tx = {
        0x34, 0x12,
        0xef, 0xcd, 0xab, 0x89,
        0x67, 0x45,
        0x01,
        0x77, 0x77,
        0x01,
        0x01, 0x02, 0xaa, 0x55, 0x12,
    };
    if (qshell_tx != expected_qshell_tx) {
        std::cerr << "QShell encode_request selftest failed\n";
        return 1;
    }

    const std::vector<uint8_t> qshell_rx = {
        0x34, 0x12,
        0xef, 0xcd, 0xab, 0x89,
        0x67, 0x45,
        0x03,
        0x77, 0x77,
        0x01,
        0x09, 0x01, 0x23, 0xde, 0xad,
    };
    const auto qshell_rsp = helios::qshell::decode_response(qshell_rx);
    if (qshell_rsp.header.context_id != header.context_id ||
        qshell_rsp.header.round_id != header.round_id ||
        qshell_rsp.header.schema_id != header.schema_id ||
        qshell_rsp.header.flags != 0x03 ||
        qshell_rsp.header.route_id != header.route_id ||
        qshell_rsp.decoder.iteration_count != 0x09 ||
        qshell_rsp.decoder.cycle_count != 0x0123 ||
        qshell_rsp.decoder.correction_bytes != std::vector<uint8_t>({0xde, 0xad})) {
        std::cerr << "QShell decode_response selftest failed\n";
        return 1;
    }

    std::cout << "helios_protocol_selftest: OK\n";
    return 0;
}
