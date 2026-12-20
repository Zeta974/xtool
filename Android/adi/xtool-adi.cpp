// xtool-adi: local macOS-style anisette (ADI) for xtool, backed by apple-auth's native
// implementation of Apple's Mac ADI (https://github.com/apple-auth/apple-auth, MIT).
// No Apple binaries, no emulation, no third-party server. xtool does the HTTP exchanges
// with Apple; this helper only does the ADI maths.
//
// Protocol (base64 on single lines, hardware ID = 40 hex chars, stable per identity):
//   xtool-adi provision <hw>   stdin: spim         -> stdout: cpim
//                              stdin: ptm SP tk    -> stdout: adi.pb
//   xtool-adi headers <hw>     stdin: adi.pb       -> stdout: X-Apple-I-MD-M LF X-Apple-I-MD
//   xtool-adi version
// Errors go to stderr with exit status 1.
#include <apple_auth/core.hpp>

#include <cstdio>
#include <ctime>
#include <iostream>
#include <sstream>
#include <string>

using namespace apple_auth;

namespace {

int decode_char(char c) {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '+' || c == '-') return 62;
    if (c == '/' || c == '_') return 63;
    return -1;
}

Bytes unbase64(const std::string& text) {
    Bytes out;
    unsigned buffer = 0;
    int bits = 0;
    for (char c : text) {
        if (c == '=' || c == '\r' || c == '\n' || c == ' ') continue;
        const int value = decode_char(c);
        if (value < 0) throw Error(ErrorCode::invalid_argument, "Invalid base64 input");
        buffer = (buffer << 6) | static_cast<unsigned>(value);
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            out.push_back(static_cast<std::uint8_t>((buffer >> bits) & 0xff));
        }
    }
    return out;
}

HardwareId parse_hardware(const std::string& hex) {
    if (hex.size() != 40) throw Error(ErrorCode::invalid_argument, "Hardware ID must be 40 hex characters");
    HardwareId result{};
    for (std::size_t i = 0; i < result.size(); ++i) {
        result[i] = static_cast<std::uint8_t>(std::stoul(hex.substr(i * 2, 2), nullptr, 16));
    }
    return result;
}

std::string read_line() {
    std::string line;
    if (!std::getline(std::cin, line)) throw Error(ErrorCode::invalid_argument, "Unexpected end of input");
    return line;
}

std::uint32_t now() {
    return static_cast<std::uint32_t>(std::time(nullptr));
}

int provision(const HardwareId& hardware) {
    const auto spim = unbase64(read_line());
    ProvisioningSession session(spim, hardware, now(), ProfilePlatform::mac);
    std::cout << base64(session.request()) << std::endl;

    std::istringstream finish(read_line());
    std::string ptm_text, tk_text;
    finish >> ptm_text >> tk_text;
    const auto ptm = unbase64(ptm_text);
    const auto tk = unbase64(tk_text);
    if (tk.size() != 16) throw Error(ErrorCode::invalid_argument, "Trust key must be 16 bytes");
    Block trust_key{};
    std::copy(tk.begin(), tk.end(), trust_key.begin());
    const auto profile = session.finish(ptm, trust_key);
    std::cout << base64(profile.export_file(hardware, profile.filename())) << std::endl;
    return 0;
}

int headers(const HardwareId& hardware) {
    const auto file = unbase64(read_line());
    const auto profile = Profile::import_file(file, hardware, "adi.pb");
    if (profile.platform() != ProfilePlatform::mac) {
        throw Error(ErrorCode::invalid_data, "Stored provisioning is not a Mac profile");
    }
    std::cout << profile.machine_id_header() << "\n"
              << profile.otp_header(time_counter(std::time(nullptr))) << std::endl;
    return 0;
}

} // namespace

int main(int argc, char** argv) {
    try {
        const std::string command = argc > 1 ? argv[1] : "";
        if (command == "version") {
            std::cout << "xtool-adi (apple-auth " << version() << ")" << std::endl;
            return 0;
        }
        if ((command == "provision" || command == "headers") && argc == 3) {
            const auto hardware = parse_hardware(argv[2]);
            return command == "provision" ? provision(hardware) : headers(hardware);
        }
        std::cerr << "usage: xtool-adi provision|headers <hardware-hex> | version" << std::endl;
        return 2;
    } catch (const std::exception& error) {
        std::cerr << "xtool-adi: " << error.what() << std::endl;
        return 1;
    }
}
