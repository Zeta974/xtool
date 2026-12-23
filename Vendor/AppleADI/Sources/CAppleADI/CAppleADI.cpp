#include "CAppleADI.h"

#include <apple_auth/core.hpp>

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <new>

using namespace apple_auth;

struct adi_session {
    HardwareId hardware;
    ProvisioningSession session;
};

namespace {

HardwareId hardware_id(const std::uint8_t* bytes) {
    HardwareId result{};
    std::copy_n(bytes, result.size(), result.begin());
    return result;
}

adi_data copy(ByteView bytes) {
    // one byte at least, so that `bytes` is never null on success
    auto* buffer = static_cast<std::uint8_t*>(std::malloc(std::max<std::size_t>(bytes.size(), 1)));
    if (!buffer) {
        throw std::bad_alloc();
    }
    std::copy(bytes.begin(), bytes.end(), buffer);
    return {buffer, bytes.size()};
}

/// Runs `body`, turning exceptions into `error`: none may reach Swift.
template <class Result, class Body> Result guarded(char** error, Body body) {
    *error = nullptr;
    try {
        return body();
    } catch (const std::exception& exception) {
        *error = strdup(exception.what());
    } catch (...) {
        *error = strdup("Unknown error");
    }
    return {};
}

} // namespace

void adi_data_free(adi_data data) {
    std::free(data.bytes);
}

adi_session* adi_provisioning_start(const std::uint8_t* spim, std::size_t spim_count,
                                    const std::uint8_t* hardware, std::uint32_t unix_seconds,
                                    adi_data* cpim, char** error) {
    *cpim = {};
    return guarded<adi_session*>(error, [&] {
        const auto id = hardware_id(hardware);
        auto session = std::make_unique<adi_session>(adi_session{
            id, ProvisioningSession(ByteView(spim, spim_count), id, unix_seconds, ProfilePlatform::mac)});
        *cpim = copy(session->session.request());
        return session.release();
    });
}

adi_data adi_provisioning_finish(adi_session* session, const std::uint8_t* ptm, std::size_t ptm_count,
                                 const std::uint8_t* tk, std::size_t tk_count, char** error) {
    return guarded<adi_data>(error, [&] {
        Block trust_key{};
        if (tk_count != trust_key.size()) {
            throw Error(ErrorCode::invalid_argument, "Trust key must be 16 bytes");
        }
        std::copy_n(tk, trust_key.size(), trust_key.begin());
        const auto profile = session->session.finish(ByteView(ptm, ptm_count), trust_key);
        return copy(profile.export_file(session->hardware, profile.filename()));
    });
}

void adi_session_free(adi_session* session) {
    delete session;
}

adi_data adi_request_otp(const std::uint8_t* adi_pb, std::size_t adi_pb_count,
                         const std::uint8_t* hardware, std::int64_t unix_seconds,
                         adi_data* otp, char** error) {
    *otp = {};
    return guarded<adi_data>(error, [&] {
        const auto profile = Profile::import_file(ByteView(adi_pb, adi_pb_count), hardware_id(hardware), "adi.pb");
        if (profile.platform() != ProfilePlatform::mac) {
            throw Error(ErrorCode::invalid_data, "Stored provisioning is for another platform");
        }
        const auto counter = time_counter(unix_seconds);
        const auto machine_id = profile.machine_id();
        const auto envelope = profile.otp_envelope(counter);
        auto result = copy(machine_id);
        try {
            *otp = copy(envelope);
        } catch (...) {
            adi_data_free(result);
            throw;
        }
        return result;
    });
}
