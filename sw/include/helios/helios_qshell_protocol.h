#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

#include <helios/helios_protocol.h>
#include <qshell/qshell_abi_generated.hpp>

namespace helios::qshell {

constexpr std::size_t record_header_bytes = ::qshell::abi::header_bytes;
constexpr std::size_t maximum_record_beats = 16;
constexpr std::size_t record_payload_capacity =
    maximum_record_beats * ::qshell::abi::beat_bytes - record_header_bytes;
constexpr std::uint8_t record_abi_version = ::qshell::abi::version;
constexpr std::uint8_t record_class_syndrome =
    static_cast<std::uint8_t>(::qshell::abi::record_class::syndrome);
constexpr std::uint8_t record_class_correction =
    static_cast<std::uint8_t>(::qshell::abi::record_class::correction);
constexpr std::uint16_t flag_end_of_round = ::qshell::abi::flag_end_of_round;
constexpr std::uint32_t schema_helios_phenom_syndrome =
    ::qshell::abi::schema_helios_phenom_syndrome;
constexpr std::uint32_t schema_helios_sparse_correction =
    ::qshell::abi::schema_helios_sparse_correction;

struct RecordHeader {
  std::uint32_t context_id = 0;
  std::uint32_t round_id = 0;
  std::uint32_t schema_id = schema_helios_phenom_syndrome;
  std::uint16_t flags = flag_end_of_round;
  std::uint32_t source_endpoint_id = 0;
  std::uint32_t destination_endpoint_id = 0;
  std::uint32_t route_capability_id = 0;
  std::uint32_t route_version = 0;
  std::uint32_t record_sequence = 0;
  std::uint8_t abi_version = record_abi_version;
  std::uint8_t record_class = record_class_syndrome;
  std::uint32_t payload_bytes = 0;
};

struct DecodeResponse {
  RecordHeader header;
  HeliosDecodeResponse decoder;
};

std::vector<std::uint8_t> encode_request(const RecordHeader &header,
                                         const HeliosDecodeRequest &request);

DecodeResponse decode_response(const std::vector<std::uint8_t> &bytes,
                               const RecordHeader &expected_request,
                               std::uint32_t expected_decoder_endpoint_id,
                               std::uint32_t expected_route_version);

} // namespace helios::qshell
