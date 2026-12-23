#pragma once
// On Apple platforms OpenSSL is a framework, whose name is case-sensitive when built on Linux.
#if defined(__APPLE__) && __has_include(<OpenSSL/evp.h>)
#include <OpenSSL/crypto.h>
#include <OpenSSL/evp.h>
#include <OpenSSL/rand.h>
#else
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/rand.h>
#endif
