#!/usr/bin/env bash
# Runs inside the xtool dev container: xtool ds anisette against a local xtool-adi server
# (XTL_ANISETTE_URL) and with XTL_ANISETTE=local. Reproduces the phone's trap on Linux.
set -uxo pipefail
apt-get update -qq && apt-get install -y -qq cmake g++ git >/dev/null
Android/build-adi.sh /tmp/adi || exit 1
swift build --product xtool || exit 1
export XTL_ADI_HELPER=/tmp/adi/xtool-adi SWIFT_BACKTRACE=enable=yes,interactive=no
/tmp/adi/xtool-adi serve > /tmp/serve.log 2>&1 &
sleep 1
curl -s http://127.0.0.1:6969/v3/client_info; echo
export HOME=/tmp/home-url; mkdir -p $HOME
XTL_ANISETTE_URL=http://127.0.0.1:6969 .build/debug/xtool ds anisette; echo "url exit $?"
cat /tmp/serve.log
export HOME=/tmp/home-local; mkdir -p $HOME
XTL_ANISETTE=local .build/debug/xtool ds anisette; echo "local exit $?"
XTL_ANISETTE=local XTL_ANISETTE_URL=http://127.0.0.1:6969 .build/debug/xtool ds anisette; echo "local+url exit $?"
cat /tmp/serve.log
export HOME=/tmp/home-public; mkdir -p $HOME
.build/debug/xtool ds anisette; echo "public exit $?"
