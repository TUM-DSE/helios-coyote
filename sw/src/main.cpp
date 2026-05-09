#include <chrono>
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <string>
#include <vector>

#include <boost/program_options.hpp>

#include <helios/helios_protocol.h>
#include <helios/helios_transport_coyote.h>

int main(int argc, char* argv[]) {
    namespace po = boost::program_options;

    std::string input_hex;
    std::string input_file;
    std::string output_file;
    bool include_start = true;
    bool verbose = false;
    int timeout_ms = 1000;
    constexpr int COYOTE_HOST_STREAM_BEAT_BYTES = 64;
    int rx_window = COYOTE_HOST_STREAM_BEAT_BYTES;

    po::options_description opts("Helios host runner options");
    opts.add_options()
        ("help,h", "Show help")
        ("input-hex", po::value<std::string>(&input_hex), "Measurement bytes as hex string")
        ("input-file", po::value<std::string>(&input_file), "Path to file containing raw measurement bytes")
        ("output-file", po::value<std::string>(&output_file), "Optional output file for raw RX bytes")
        ("no-start", po::bool_switch()->default_value(false), "Do not prepend START_DECODING_MSG")
        ("timeout-ms", po::value<int>(&timeout_ms)->default_value(1000), "Roundtrip timeout in milliseconds")
        ("rx-window", po::value<int>(&rx_window)->default_value(COYOTE_HOST_STREAM_BEAT_BYTES), "Receive DMA window in bytes; current hardware emits one 64-byte Coyote stream beat")
        ("verbose,v", po::bool_switch(&verbose), "Enable verbose logging");

    po::variables_map vm;
    po::store(po::parse_command_line(argc, argv, opts), vm);
    po::notify(vm);

    if (vm.count("help")) {
        std::cout << opts << std::endl;
        return 0;
    }

    include_start = !vm["no-start"].as<bool>();

    if (rx_window > COYOTE_HOST_STREAM_BEAT_BYTES) {
        throw std::runtime_error(
            "rx-window > 64 is not supported by the current one-beat Helios/Coyote response path");
    }

    std::vector<uint8_t> measurement_bytes;
    if (!input_file.empty()) {
        std::ifstream ifs(input_file, std::ios::binary);
        if (!ifs) throw std::runtime_error("Failed to open input file: " + input_file);
        measurement_bytes.assign(std::istreambuf_iterator<char>(ifs), std::istreambuf_iterator<char>());
    } else if (!input_hex.empty()) {
        measurement_bytes = helios::parse_hex_bytes(input_hex);
    } else {
        throw std::runtime_error("Provide either --input-hex or --input-file");
    }

    helios::HeliosDecodeRequest req;
    req.measurement_bytes = measurement_bytes;
    req.include_start_decoding = include_start;

    const auto tx = helios::encode_request(req);
    if (verbose) {
        std::cout << "TX bytes: " << tx.size() << "\n";
        std::cout << "TX[0:64]: " << helios::to_hex_string(tx, 64) << "\n";
    }

    helios::HeliosCoyoteTransport transport;
    const auto rx = transport.roundtrip(
        tx,
        static_cast<std::size_t>(rx_window),
        std::chrono::milliseconds(timeout_ms));

    if (verbose) {
        std::cout << "RX bytes: " << rx.size() << "\n";
        std::cout << "RX[0:64]: " << helios::to_hex_string(rx, 64) << "\n";
    }

    const auto rsp = helios::decode_response(rx);
    std::cout << "iteration_count=" << static_cast<unsigned>(rsp.iteration_count)
              << " cycle_count=" << rsp.cycle_count
              << " correction_bytes=" << rsp.correction_bytes.size() << "\n";

    if (!output_file.empty()) {
        std::ofstream ofs(output_file, std::ios::binary);
        if (!ofs) throw std::runtime_error("Failed to open output file: " + output_file);
        ofs.write(reinterpret_cast<const char*>(rx.data()), static_cast<std::streamsize>(rx.size()));
    }

    return 0;
}
