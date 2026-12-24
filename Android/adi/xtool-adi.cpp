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
//   xtool-adi serve [--host 127.0.0.1] [--port 6969]
//       an anisette v3 server (SideStore/omnisette protocol), for other tools and devices
// Errors go to stderr with exit status 1.
#include <apple_auth/core.hpp>

#include <mbedtls/sha1.h>

#include <arpa/inet.h>
#include <netinet/in.h>
#include <signal.h>
#include <sys/socket.h>
#include <unistd.h>

#include <array>
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <iostream>
#include <sstream>
#include <string>
#include <thread>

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

// XTL_ADI_PLATFORM=windows makes iCloud-for-Windows ADI instead of macOS ADI.
ProfilePlatform platform() {
    const char* value = std::getenv("XTL_ADI_PLATFORM");
    return value && std::string(value) == "windows" ? ProfilePlatform::windows : ProfilePlatform::mac;
}

std::uint32_t now() {
    return static_cast<std::uint32_t>(std::time(nullptr));
}

int provision(const HardwareId& hardware) {
    const auto spim = unbase64(read_line());
    ProvisioningSession session(spim, hardware, now(), platform());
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
    if (profile.platform() != platform()) {
        throw Error(ErrorCode::invalid_data, "Stored provisioning is for another platform");
    }
    std::cout << profile.machine_id_header() << "\n"
              << profile.otp_header(time_counter(std::time(nullptr))) << std::endl;
    return 0;
}


// ---- anisette v3 server ------------------------------------------------------------------
// GET  /v3/client_info              -> {"client_info", "user_agent"}
// POST /v3/get_headers              {"identifier", "adi_pb"} -> {"X-Apple-I-MD", ...}
// WS   /v3/provisioning_session     GiveIdentifier / GiveStartProvisioningData /
//                                   GiveEndProvisioningData / ProvisioningSuccess
// The client keeps adi.pb; the server holds no state and never talks to Apple.

const char* const mac_client_info =
    "<MacBookPro17,1> <Mac OS X;27.2.1;26B131> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"; // as in DeviceInfo.swift

std::array<std::uint8_t, 20> sha1(const void* data, std::size_t size) {
    std::array<std::uint8_t, 20> digest{};
    if (mbedtls_sha1(static_cast<const unsigned char*>(data), size, digest.data()) != 0) {
        throw Error(ErrorCode::internal, "SHA-1 failed");
    }
    return digest;
}

// The client's 16-byte identifier picks the identity; adi.pb is bound to this hardware ID:
// SHA-1 of the identifier as an uppercase UUID string, as xtool's XTL_ANISETTE=local computes
// it, so the same adi.pb works with both.
HardwareId hardware_for(const Bytes& identifier) {
    if (identifier.size() != 16) throw Error(ErrorCode::invalid_argument, "Identifier must be 16 bytes");
    char text[37];
    std::snprintf(text, sizeof text,
                  "%02X%02X%02X%02X-%02X%02X-%02X%02X-%02X%02X-%02X%02X%02X%02X%02X%02X",
                  identifier[0], identifier[1], identifier[2], identifier[3], identifier[4],
                  identifier[5], identifier[6], identifier[7], identifier[8], identifier[9],
                  identifier[10], identifier[11], identifier[12], identifier[13], identifier[14],
                  identifier[15]);
    return sha1(text, 36);
}

std::string json_escape(const std::string& text) {
    std::string out;
    for (char c : text) {
        if (c == '"' || c == '\\') out += '\\';
        if (static_cast<unsigned char>(c) < 0x20) { out += ' '; continue; }
        out += c;
    }
    return out;
}

// Enough JSON for the flat {"key": "string"} objects of this protocol.
std::string json_field(const std::string& json, const std::string& key) {
    const auto at = json.find("\"" + key + "\"");
    if (at == std::string::npos) throw Error(ErrorCode::invalid_argument, "Missing field " + key);
    const auto colon = json.find(':', at + key.size() + 2);
    const auto open = json.find('"', colon);
    const auto close = json.find('"', open + 1);
    if (colon == std::string::npos || open == std::string::npos || close == std::string::npos) {
        throw Error(ErrorCode::invalid_argument, "Invalid field " + key);
    }
    std::string value = json.substr(open + 1, close - open - 1);
    std::string unescaped;
    for (char c : value) if (c != '\\') unescaped += c; // base64 only escapes '/'
    return unescaped;
}

struct Connection {
    int fd;
    std::string pending;

    void send_all(const std::string& data) const {
        std::size_t sent = 0;
        while (sent < data.size()) {
            const auto n = ::send(fd, data.data() + sent, data.size() - sent, MSG_NOSIGNAL);
            if (n <= 0) throw Error(ErrorCode::network, "Connection closed");
            sent += static_cast<std::size_t>(n);
        }
    }

    std::string read_exact(std::size_t size) {
        while (pending.size() < size) {
            char buffer[16384];
            const auto n = ::recv(fd, buffer, sizeof buffer, 0);
            if (n <= 0) throw Error(ErrorCode::network, "Connection closed");
            pending.append(buffer, static_cast<std::size_t>(n));
        }
        auto out = pending.substr(0, size);
        pending.erase(0, size);
        return out;
    }

    std::string read_until(const std::string& marker) {
        while (pending.find(marker) == std::string::npos) {
            if (pending.size() > 1 << 20) throw Error(ErrorCode::invalid_data, "Request too large");
            char buffer[16384];
            const auto n = ::recv(fd, buffer, sizeof buffer, 0);
            if (n <= 0) throw Error(ErrorCode::network, "Connection closed");
            pending.append(buffer, static_cast<std::size_t>(n));
        }
        const auto end = pending.find(marker) + marker.size();
        auto out = pending.substr(0, end);
        pending.erase(0, end);
        return out;
    }

    void respond(int status, const std::string& body) const {
        std::ostringstream out;
        out << "HTTP/1.1 " << status << (status == 200 ? " OK" : " Error") << "\r\n"
            << "Content-Type: application/json\r\nContent-Length: " << body.size()
            << "\r\nConnection: close\r\n\r\n" << body;
        send_all(out.str());
    }

    void ws_send(const std::string& text) const {
        std::string frame(1, '\x81');
        if (text.size() < 126) {
            frame += static_cast<char>(text.size());
        } else {
            frame += static_cast<char>(126);
            frame += static_cast<char>((text.size() >> 8) & 0xff);
            frame += static_cast<char>(text.size() & 0xff);
        }
        send_all(frame + text);
    }

    std::string ws_receive() {
        while (true) {
            const auto head = read_exact(2);
            const int opcode = head[0] & 0x0f;
            std::uint64_t size = static_cast<std::uint8_t>(head[1]) & 0x7f;
            const bool masked = head[1] & 0x80;
            if (size == 126) {
                const auto ext = read_exact(2);
                size = (std::uint64_t(std::uint8_t(ext[0])) << 8) | std::uint8_t(ext[1]);
            } else if (size == 127) {
                const auto ext = read_exact(8);
                size = 0;
                for (char c : ext) size = (size << 8) | std::uint8_t(c);
            }
            if (size > (1 << 20)) throw Error(ErrorCode::invalid_data, "Frame too large");
            const auto mask = masked ? read_exact(4) : std::string(4, '\0');
            auto payload = read_exact(static_cast<std::size_t>(size));
            for (std::size_t i = 0; i < payload.size(); ++i) payload[i] ^= mask[i % 4];
            if (opcode == 0x8) throw Error(ErrorCode::network, "WebSocket closed");
            if (opcode == 0x9) { // ping
                std::string pong = "\x8a";
                pong += static_cast<char>(payload.size());
                send_all(pong + payload);
                continue;
            }
            if (opcode == 0x1 || opcode == 0x2) return payload;
        }
    }
};

std::string header_value(const std::string& request, const std::string& name) {
    std::istringstream lines(request);
    std::string line;
    while (std::getline(lines, line)) {
        const auto colon = line.find(':');
        if (colon == std::string::npos) continue;
        std::string key = line.substr(0, colon);
        for (auto& c : key) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
        if (key != name) continue;
        auto value = line.substr(colon + 1);
        while (!value.empty() && (value.front() == ' ')) value.erase(0, 1);
        while (!value.empty() && (value.back() == '\r' || value.back() == ' ')) value.pop_back();
        return value;
    }
    return "";
}

void provisioning_session(Connection& connection, const std::string& request) {
    const auto key = header_value(request, "sec-websocket-key");
    if (key.empty()) throw Error(ErrorCode::invalid_argument, "Not a WebSocket request");
    const auto accept_source = key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
    const auto accept = sha1(accept_source.data(), accept_source.size());
    connection.send_all("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n"
                        "Connection: Upgrade\r\nSec-WebSocket-Accept: " +
                        base64(accept) + "\r\n\r\n");
    try {
        connection.ws_send(R"({"result":"GiveIdentifier"})");
        const auto identifier = unbase64(json_field(connection.ws_receive(), "identifier"));
        const auto hardware = hardware_for(identifier);
        connection.ws_send(R"({"result":"GiveStartProvisioningData"})");
        const auto spim = unbase64(json_field(connection.ws_receive(), "spim"));
        ProvisioningSession session(spim, hardware, now(), platform());
        connection.ws_send(R"({"result":"GiveEndProvisioningData","cpim":")" +
                           base64(session.request()) + "\"}");
        const auto finish = connection.ws_receive();
        const auto ptm = unbase64(json_field(finish, "ptm"));
        const auto tk = unbase64(json_field(finish, "tk"));
        if (tk.size() != 16) throw Error(ErrorCode::invalid_argument, "Trust key must be 16 bytes");
        Block trust_key{};
        std::copy(tk.begin(), tk.end(), trust_key.begin());
        const auto profile = session.finish(ptm, trust_key);
        connection.ws_send(R"({"result":"ProvisioningSuccess","adi_pb":")" +
                           base64(profile.export_file(hardware, profile.filename())) + "\"}");
    } catch (const Error& error) {
        if (error.code() == ErrorCode::network) throw;
        connection.ws_send(R"({"result":"NonStandard-ProvisioningError","message":")" +
                           json_escape(error.what()) + "\"}");
    }
}

void get_headers(Connection& connection, const std::string& body) {
    try {
        const auto identifier = unbase64(json_field(body, "identifier"));
        const auto file = unbase64(json_field(body, "adi_pb"));
        const auto profile = Profile::import_file(file, hardware_for(identifier), "adi.pb");
        if (profile.platform() != ProfilePlatform::mac) {
            throw Error(ErrorCode::invalid_data, "Provisioning is not a Mac profile");
        }
        // The routing info is not in adi.pb; like other v3 servers, answer the usual value.
        connection.respond(200, R"({"result":"Headers","X-Apple-I-MD":")" +
                                    profile.otp_header(time_counter(std::time(nullptr))) +
                                    R"(","X-Apple-I-MD-M":")" + profile.machine_id_header() +
                                    R"(","X-Apple-I-MD-RINFO":"17106176"})");
    } catch (const Error& error) {
        if (error.code() == ErrorCode::network) throw;
        connection.respond(200, R"({"result":"GetHeadersError","message":")" +
                                    json_escape(error.what()) + "\"}");
    }
}

void handle(int fd) {
    Connection connection{fd, {}};
    try {
        const auto request = connection.read_until("\r\n\r\n");
        std::istringstream first(request);
        std::string method, path;
        first >> method >> path;
        const auto query = path.find('?');
        if (query != std::string::npos) path.erase(query);
        while (path.size() > 1 && path.back() == '/') path.pop_back();
        std::string body;
        if (const auto length = header_value(request, "content-length"); !length.empty()) {
            body = connection.read_exact(std::stoul(length));
        }
        std::cerr << method << " " << path << std::endl;
        if (path == "/v3/provisioning_session") {
            provisioning_session(connection, request);
        } else if (path == "/v3/client_info") {
            connection.respond(200, std::string(R"({"result":"GetClientInfo","client_info":")") +
                                        mac_client_info + R"(","user_agent":"akd/1.0 CFNetwork/3896.200.61 Darwin/27.2.0"})");
        } else if (path == "/v3/get_headers") {
            get_headers(connection, body);
        } else if (path == "/" || path == "/health") {
            connection.respond(200, R"({"result":"xtool-adi anisette v3 server, macOS ADI"})");
        } else {
            connection.respond(404, R"({"result":"NotFound"})");
        }
    } catch (const std::exception& error) {
        std::cerr << "connection: " << error.what() << std::endl;
    }
    ::close(fd);
}

int serve(const std::string& host, int port) {
    ::signal(SIGPIPE, SIG_IGN);
    const int listener = ::socket(AF_INET, SOCK_STREAM, 0);
    if (listener < 0) throw Error(ErrorCode::network, std::strerror(errno));
    const int yes = 1;
    ::setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof yes);
    sockaddr_in address{};
    address.sin_family = AF_INET;
    address.sin_port = htons(static_cast<std::uint16_t>(port));
    if (::inet_pton(AF_INET, host.c_str(), &address.sin_addr) != 1) {
        throw Error(ErrorCode::invalid_argument, "Invalid host address " + host);
    }
    if (::bind(listener, reinterpret_cast<sockaddr*>(&address), sizeof address) != 0 ||
        ::listen(listener, 16) != 0) {
        throw Error(ErrorCode::network, std::string("Cannot listen: ") + std::strerror(errno));
    }
    std::cerr << "xtool-adi: anisette v3 server (macOS ADI) on http://" << host << ":" << port
              << std::endl;
    while (true) {
        const int fd = ::accept(listener, nullptr, nullptr);
        if (fd < 0) continue;
        timeval timeout{60, 0};
        ::setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout);
        std::thread(handle, fd).detach();
    }
}

} // namespace

int main(int argc, char** argv) {
    try {
        const std::string command = argc > 1 ? argv[1] : "";
        if (command == "version") {
            std::cout << "xtool-adi (apple-auth " << version() << ")" << std::endl;
            return 0;
        }
        if (command == "serve") {
            std::string host = "127.0.0.1";
            int port = 6969;
            for (int i = 2; i + 1 < argc; i += 2) {
                const std::string option = argv[i];
                if (option == "--host") host = argv[i + 1];
                else if (option == "--port") port = std::stoi(argv[i + 1]);
                else throw Error(ErrorCode::invalid_argument, "Unknown option " + option);
            }
            return serve(host, port);
        }
        if ((command == "provision" || command == "headers") && argc == 3) {
            const auto hardware = parse_hardware(argv[2]);
            return command == "provision" ? provision(hardware) : headers(hardware);
        }
        std::cerr << "usage: xtool-adi provision|headers <hardware-hex> | serve [--host H] [--port P] | version"
                  << std::endl;
        return 2;
    } catch (const std::exception& error) {
        std::cerr << "xtool-adi: " << error.what() << std::endl;
        return 1;
    }
}
