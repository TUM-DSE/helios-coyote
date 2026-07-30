#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

#include <helios/helios_protocol.h>

namespace helios::qshell {

constexpr std::size_t record_header_bytes = 12;
constexpr std::uint8_t record_abi_version = 1;
constexpr std::uint8_t flag_end_of_round = 0x01;
constexpr std::uint8_t flag_correction = 0x02;
constexpr std::uint8_t flag_error = 0x80;

struct RecordHeader {
    std::uint16_t context_id = 0;
    std::uint32_t round_id = 0;
    std::uint16_t schema_id = 0;
    std::uint8_t flags = flag_end_of_round;
    std::uint16_t route_id = 0;
    std::uint8_t abi_version = record_abi_version;
};

struct DecodeResponse {
    RecordHeader header;
    HeliosDecodeResponse decoder;
};

std::vector<std::uint8_t> encode_request(
    const RecordHeader& header,
    const HeliosDecodeRequest& request);

DecodeResponse decode_response(const std::vector<std::uint8_t>& bytes);

} // namespace helios::qshell
