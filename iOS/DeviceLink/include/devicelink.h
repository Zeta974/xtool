#ifndef DEVICELINK_H
#define DEVICELINK_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// iOS 27's cable-free pairing, and the encrypted tunnel a paired device then offers.
//
// Every function here blocks, and may be called from any thread. Functions that can fail
// set `error` to a message when they do. Release strings with `xdl_free`.

typedef struct xdl_host xdl_host;
typedef struct xdl_tunnel xdl_tunnel;

void xdl_free(char *string);

// MARK: - Pairing

/// Makes a new identity for this app to pair with.
///
/// `info` receives JSON: `identifier`, the name to register the Bonjour service
/// `_remotepairing-pairable-host._tcp` under, and `txt`, its TXT record.
xdl_host *xdl_host_create(const char *name, char **info, char **error);
void xdl_host_free(xdl_host *host);

/// Pairs with the device that connected to that service. `on_code` gets the six digits the
/// person has to type on the device. Shut the socket down to cancel; it stays yours to close.
///
/// Returns JSON: `udid`, `name`, `model`, and `pairing`, the pairing file (an XML plist).
char *xdl_host_pair(
    const xdl_host *host, int socket,
    void (*on_code)(const char *code, void *context), void *context,
    char **error
);

// MARK: - Tunnel

/// Opens a tunnel to a device's remote pairing service. Fails, without asking for a new
/// pairing, when the device no longer accepts the pairing file. `refused` is then true.
///
/// `info` receives JSON: `udid`, `version`, and `services`, a dictionary of
/// `{"port": Int, "xpc": Bool}` by service name.
xdl_tunnel *xdl_tunnel_open(
    const char *address, uint16_t port,
    const uint8_t *pairing, size_t pairing_length,
    uint32_t timeout_seconds,
    char **info, bool *refused, char **error
);

/// Connects to a port inside the tunnel and returns a socket for it, or -1. `check_in` does
/// the greeting that lockdown-style services want first.
int xdl_tunnel_connect(const xdl_tunnel *tunnel, uint16_t port, bool check_in, char **error);

/// Closes the tunnel and every connection in it.
void xdl_tunnel_close(xdl_tunnel *tunnel);

#ifdef __cplusplus
}
#endif

#endif
