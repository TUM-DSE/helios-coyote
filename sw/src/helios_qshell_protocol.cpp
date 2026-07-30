#include <helios/helios_qshell_protocol.h>

#include <cstddef>
#include <stdexcept>

namespace helios::qshell {
namespace {

void append_u16_le(std::vector<std::uint8_t>& out, std::uint16_t value) {
    out.push_back(static_cast<std::uint8_t>(value & 0xffu));
    out.push_back(static_cast<std::uint8_t>((value >> 8u) & 0xffu));
}

void append_u32_le(std::vector<std::uint8_t>& out, std::uint32_t value) {
    out.push_back(static_cast<std::uint8_t>(value & 0xffu));
    out.push_back(static_cast<std::uint8_t>((value >> 8u) & 0xffu));
    out.push_back(static_cast<std::uint8_t>((value >> 16u) & 0xffu));
    out.push_back(static_cast<std::uint8_t>((value >> 24u) & 0xffu));
}

std::uint16_t read_u16_le(const std::vector<std::uint8_t>& bytes, std::size_t offset) {
    return static_cast<std::uint16_t>(bytes.at(offset)) |
           static_cast<std::uint16_t>(static_cast<std::uint16_t>(bytes.at(offset + 1)) << 8u);
}

std::uint32_t read_u32_le(const std::vector<std::uint8_t>& bytes, std::size_t offset) {
    return static_cast<std::uint32_t>(bytes.at(offset)) |
           (static_cast<std::uint32_t>(bytes.at(offset + 1)) << 8u) |
           (static_cast<std::uint32_t>(bytes.at(offset + 2)) << 16u) |
           (static_cast<std::uint32_t>(bytes.at(offset + 3)) << 24u);
}

RecordHeader decode_header(const std::vector<std::uint8_t>& bytes) {
    if (bytes.size() < record_header_bytes) {
        throw std::runtime_error("QShell-wrapped Helios response is shorter than its record header");
    }

    RecordHeader header;
    header.context_id = read_u16_le(bytes, 0);
    header.round_id = read_u32_le(bytes, 2);
    header.schema_id = read_u16_le(bytes, 6);
    header.flags = bytes.at(8);
    header.route_id = read_u16_le(bytes, 9);
    header.abi_version = bytes.at(11);
    return header;
}

} // namespace

std::vector<std::uint8_t> encode_request(
    const RecordHeader& header,
    const HeliosDecodeRequest& request) {
    if (header.abi_version != record_abi_version) {
        throw std::runtime_error("Unsupported QShell record ABI for Helios request");
    }

    const auto native_request = helios::encode_request(request);
    std::vector<std::uint8_t> bytes;
    bytes.reserve(record_header_bytes + native_request.size());
    append_u16_le(bytes, header.context_id);
    append_u32_le(bytes, header.round_id);
    append_u16_le(bytes, header.schema_id);
    bytes.push_back(header.flags);
    append_u16_le(bytes, header.route_id);
    bytes.push_back(header.abi_version);
    bytes.insert(bytes.end(), native_request.begin(), native_request.end());
    return bytes;
}

DecodeResponse decode_response(const std::vector<std::uint8_t>& bytes) {
    DecodeResponse response;
    response.header = decode_header(bytes);
    if (response.header.abi_version != record_abi_version) {
        throw std::runtime_error("Unsupported QShell record ABI in Helios response");
    }
    if ((response.header.flags & flag_correction) == 0) {
        throw std::runtime_error("QShell-wrapped Helios response is not marked as a correction");
    }

    const std::vector<std::uint8_t> native_response(
        bytes.begin() + static_cast<std::ptrdiff_t>(record_header_bytes),
        bytes.end());
    response.decoder = helios::decode_response(native_response);
    return response;
}

} // namespace helios::qshell
