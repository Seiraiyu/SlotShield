#!/bin/sh
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
#
# ci/host/tls-apps-probe.sh: DRAFT, not for main. What do HAProxy 3.4.11 and OpenVPN 2.7.10 really do with the
# provider on the card fake, and what do they log? Input for plan 8.D. It reports, and judges nothing: every
# answer is a line "FACT ...". Only the test's own keys and OpenVPN's published sample keys are used.
set -u
JOB=tls-apps-probe
. "$(dirname "$0")/tls-lib.sh"
fact() { echo "FACT $*"; }
echo "== the machine"
id; nproc; . /etc/os-release; echo "$PRETTY_NAME"
for x in autoreconf libtool pkg-config setpriv unshare gcc make ss; do command -v $x || echo "no $x"; done
fetch() { # name sha256 url
  mkdir -p "$W/$1"
  curl -fsSL --proto '=https' --retry 3 -o "$W/$1.tgz" "$3" && echo "$2  $W/$1.tgz" | sha256sum -c - && tar xzf "$W/$1.tgz" -C "$W/$1" --strip-components=1
}
fetch haproxy 1aa2b702e4a8a9ee59840cfc93ee267df0184b8d8405807c54795ef91972efb7 https://www.haproxy.org/download/3.4/src/haproxy-3.4.11.tar.gz || die error haproxy
fetch openvpn 0584613ade97a5ab67bf3e7b99feaaf6a70d50f8a2600a66cc32ed2458d64d63 https://swupdate.openvpn.org/community/releases/openvpn-2.7.10.tar.gz || die error openvpn
fetch capng c6d1d1bff16023846300bf73b6b06339a1c0753a9c0557500bc3d71e7764f865 https://github.com/stevegrubb/libcap-ng/archive/refs/tags/v1.0.tar.gz || die error capng
tls_setup nginx
J=$(nproc)

echo "== builds"
hap() {
  cd "$W/haproxy" && make -j"$J" TARGET=linux-glibc USE_OPENSSL=1 SSL_INC="$D/ossl/include" SSL_LIB="$D/ossl" LDFLAGS='-Wl,-rpath,\$$ORIGIN/../lib' &&
    cp haproxy "$S/bin/"
}
t0=$(date +%s)
if hap > "$W/hap.log" 2>&1; then fact "haproxy builds in $(($(date +%s) - t0)) s"; else fact "haproxy doesn't build"; tail -n 25 "$W/hap.log"; fi
"$S/bin/haproxy" -vv 2>&1 | sed -n 1,45p
ldd "$S/bin/haproxy"; objdump -p "$S/bin/haproxy" | grep -E 'NEEDED|PATH'
capng() {
  cd "$W/capng" || return 1
  if command -v autoreconf && command -v libtoolize; then ./autogen.sh && ./configure --without-python3 --disable-static && make -j"$J" && cp -L src/.libs/libcap-ng.so.0 "$S/lib/" && mkdir -p "$W/ci" && cp src/cap-ng.h "$W/ci/"
  else echo "BY HAND: no autotools"
    printf '#define HAVE_PTHREAD_H 1\n#define HAVE_SYSCALL_H 1\n#define HAVE_LINUX_SECUREBITS_H 1\n#define HAVE_LINUX_MAGIC_H 1\n#define HAVE_SYS_XATTR_H 1\n#define HAVE_SYS_VFS_H 1\n#define HAVE_SYS_STATFS_H 1\n' > src/config.h
    gcc -O2 -fPIC -shared -D_GNU_SOURCE -Isrc -Wl,-soname,libcap-ng.so.0 -o "$S/lib/libcap-ng.so.0" src/cap-ng.c src/lookup_table.c -lpthread && mkdir -p "$W/ci" && cp src/cap-ng.h "$W/ci/"
  fi
}
if capng > "$W/capng.log" 2>&1; then fact "libcap-ng builds$(grep -q '^BY HAND' "$W/capng.log" && echo ' by hand, no autotools here')"; else fact "libcap-ng doesn't build"; tail -n 25 "$W/capng.log"; fi
ln -sf libcap-ng.so.0 "$S/lib/libcap-ng.so"
ovpn() {
  cd "$W/openvpn" && OPENSSL_CFLAGS="-I$D/ossl/include" OPENSSL_LIBS="-L$D/ossl -lssl -lcrypto" LIBCAPNG_CFLAGS="-I$W/ci" LIBCAPNG_LIBS="-L$S/lib -lcap-ng" \
    ./configure --disable-lzo --disable-lz4 --disable-dco --disable-plugins --disable-unit-tests && LD_RUN_PATH='$ORIGIN/../lib' make -j"$J" && cp src/openvpn/openvpn "$S/bin/"
}
t0=$(date +%s)
if ovpn > "$W/ovpn.log" 2>&1; then fact "openvpn builds in $(($(date +%s) - t0)) s"; else fact "openvpn doesn't build"; tail -n 30 "$W/ovpn.log"; fi
"$S/bin/openvpn" --version | head -n 8
ldd "$S/bin/openvpn"; objdump -p "$S/bin/openvpn" | grep -E 'NEEDED|PATH'
at "built"

prov() { "$S/bin/slotshield-provstat" "$STATS" 2>/dev/null | grep -vE '=0$' | tr '\n' ' '; }
env_run() { env SS_FAKE_CTL="$CTL" OPENSSL_CONF="$R/conf/openssl.cnf" "$@"; }
hcfg() { # hcfg <threads> [global lines]
  cat "$R/certs/server.crt" "$R/certs/server.key" > "$R/certs/haproxy.pem"
  cat > "$R/conf/haproxy.cfg" <<END
global
  nbthread $1
  log stdout format raw local0
  ssl-default-bind-curves X25519MLKEM768
  ssl-default-bind-options ssl-min-ver TLSv1.3 no-tls-tickets
${2:-}
defaults
  mode http
  timeout connect 5s
  timeout client 10s
  timeout server 10s
frontend f
  bind 127.0.0.1:8443 ssl crt $R/certs/haproxy.pem
  log global
  log-format "HS curve=%[ssl_fc_curve] version=%sslv cipher=%sslc status=%ST"
  error-log-format "HSERR curve=%[ssl_fc_curve] err=%[ssl_fc_err] text=%[ssl_fc_err_str] fc=%[fc_err_str]"
  http-request return status 200 content-type text/plain string ok
END
}
hup() { # hup <policy> <module> [haproxy options]: start it, 2 s
  P=$1 M=$2; shift 2
  conf "$P" "$M"; [ -n "${KEEP:-}" ] || rm -f "$STATS"; ctl new; [ -z "${FAULT:-}" ] || ctl set $FAULT
  : > "$W/h.log"
  # exec, or SERVER is a shell whose death leaves haproxy running, and SO_REUSEPORT lets the old one share the port (run 35306)
  (exec ${NS:-} env SS_FAKE_CTL="$CTL" OPENSSL_CONF="$R/conf/openssl.cnf" "$S/bin/haproxy" "$@" -f "$R/conf/haproxy.cfg") >> "$W/h.log" 2>&1 &
  SERVER=$!
  sleep 2
  if kill -0 $SERVER 2>/dev/null; then fact "haproxy $WHAT: runs after 2 s; provider: $(prov)"; else fact "haproxy $WHAT: gone after 2 s"; fi
}
hdown() { kill -TERM $SERVER 2>/dev/null; sleep 1; kill -KILL $SERVER 2>/dev/null; wait $SERVER 2>/dev/null; SERVER=
  l=$(grep -lz "^$S/bin/haproxy" /proc/[0-9]*/cmdline 2>/dev/null | wc -l); [ "$l" = 0 ] || fact "WRONG: $l haproxy left over"; }
tellh() { fact "haproxy $WHAT: its log, distinct lines:"; sed 's/^/  | /' "$W/h.log" | sort | uniq -c | sort -rn | head -n "${1:-14}"; }

if [ -x "$S/bin/haproxy" ]; then
echo "== haproxy, 4 threads, through the gate"
WHAT="4 threads"; hcfg 4; hup fail "$FAKE"
env_run "$S/bin/haproxy" -c -f "$R/conf/haproxy.cfg"; fact "haproxy -c exits $?"
fact "threads: $(ls /proc/$SERVER/task | wc -l)"
gate "$S/bin/ss-tlsload" -C "$R/certs/ca.crt" -n 400 -P 4 2>&1 | tail -n 3
tellh; fact "haproxy $WHAT: provider: $(prov)"
printf 'GET / HTTP/1.0\r\n\r\n' | timeout 5 "$S/bin/openssl" s_client -connect 127.0.0.1:8443 -groups X25519MLKEM768 -CAfile "$R/certs/ca.crt" -quiet -ign_eof 2>&1 | tail -n 3
timeout 5 "$S/bin/openssl" s_client -connect 127.0.0.1:8443 -groups X25519 < /dev/null 2>&1 | grep -iE 'alert|error|group|handshake' | head -n 4
sleep 1; fact "after one real request and one X25519-only client:"; grep -h 'HS' "$W/h.log" | sort | uniq -c
hdown
for n in 1 4 8 16 32; do
  WHAT="$n threads, default limits"; hcfg $n; hup fail "$FAKE"
  load -n 800 -P $n 2>&1 | tail -n 1; fact "haproxy $WHAT: provider: $(prov)"; hdown
done
echo "== haproxy, at start"
hcfg 4
WHAT="no slotshield.so, policy fail"; hup fail "$W/none.so"; load -n 4 -P 1 2>&1 | tail -n 1; check_start; fact "provcheck exits $?"; hdown; tellh 6
WHAT="no card, policy fail"; FAULT="open_err 2"; hup fail "$FAKE"; load -n 4 -P 1 2>&1 | tail -n 1; check_start; fact "provcheck exits $?"; hdown; tellh
WHAT="no card, policy software"; hup software "$FAKE"; load -n 4 -P 1 2>&1 | tail -n 1; fact "provider: $(prov)"; hdown; tellh 6; FAULT=
WHAT="a bad setting"; SET="slot_wait_ms = 99999999"; hup fail "$FAKE"; SET=; load -n 4 -P 1 2>&1 | tail -n 1; hdown; tellh 8
WHAT="a broken openssl.cnf"
conf fail "$FAKE"; echo '[broken' >> "$R/conf/openssl.cnf"; (exec env SS_FAKE_CTL="$CTL" OPENSSL_CONF="$R/conf/openssl.cnf" "$S/bin/haproxy" -f "$R/conf/haproxy.cfg") > "$W/h.log" 2>&1 & SERVER=$!; sleep 2
kill -0 $SERVER 2>/dev/null && fact "haproxy $WHAT: runs"; load -n 4 -P 1 2>&1 | tail -n 1; hdown; tellh 6
echo "== haproxy, reload under load"
WHAT="master-worker"; hcfg 4; hup fail "$FAKE" -W
fact "processes: master $SERVER, children: $(kids $SERVER | tr '\n' ' ')"
load -n 3000 -P 4 > "$W/l" 2>&1 & LP=$!
for i in 1 2 3; do sleep 1; kill -USR2 $SERVER; sleep 0.5; fact "reload $i: children: $(kids $SERVER | tr "\n" " ")"; done; wait $LP; tail -n 1 "$W/l"; sleep 1
fact "after 3 reloads: master alive: $(kill -0 $SERVER 2>/dev/null && echo yes || echo no), children: $(kids $SERVER | tr '\n' ' '), provider: $(prov); driver: $(ctl info | tr '\n' ' ')"
hdown; tellh 16
echo "== haproxy, chroot"
mkdir -p "$W/empty"
NS="unshare -r"; WHAT="chroot, as root of a user namespace"; hcfg 4 "  chroot $W/empty"; hup fail "$FAKE"; load -n 4 -P 1 2>&1 | tail -n 1; fact "provider: $(prov)"; hdown; tellh 10; NS=
at "haproxy done"
fi

if [ -x "$S/bin/openvpn" ]; then
echo "== openvpn"
KEYS=$W/openvpn/sample/sample-keys
env_run "$S/bin/openvpn" --show-groups 2>&1 | grep -i mlkem
ocfg() { # ocfg <server|client> <our port> <the other's> <reneg>
  if [ "$1" = server ]; then c="tls-server\ndh none\ntls-auth $KEYS/ta.key 0"; else c="tls-client\nremote-cert-tls server\ntls-auth $KEYS/ta.key 1"; fi
  printf "lport $2\nrport $3\nremote 127.0.0.1\nlocal 127.0.0.1\nproto udp4\ndev null\nverb 4\nreneg-sec $4\nhand-window 2\ntls-groups X25519MLKEM768\ntls-version-min 1.3\ncipher AES-256-GCM\nping 1\nca $KEYS/ca.crt\ncert $KEYS/$1.crt\nkey $KEYS/$1.key\n$c\n" > "$R/conf/$1.ovpn"
}
ovpn_run() { # ovpn_run <what> <policy> <module> <seconds> <card at the client too: 0|1>
  WHAT=$1; ocfg server 16000 16001 5; ocfg client 16001 16000 0
  conf "$2" "$3"; rm -f "$STATS" "$STATS.c"; ctl new; [ -z "${FAULT:-}" ] || ctl set $FAULT
  sed "s|$STATS|$STATS.c|" "$R/conf/openssl.cnf" > "$R/conf/client.cnf"; "$B/ss-fakectl" "$CTL.c" new
  env_run timeout -s TERM "$4" "$S/bin/openvpn" --config "$R/conf/server.ovpn" > "$W/os.log" 2>&1 & a=$!
  if [ "$5" = 1 ]; then env SS_FAKE_CTL="$CTL.c" OPENSSL_CONF="$R/conf/client.cnf" timeout -s TERM "$4" "$S/bin/openvpn" --config "$R/conf/client.ovpn" > "$W/oc.log" 2>&1
  else env OPENSSL_CONF=/dev/null timeout -s TERM "$4" "$S/bin/openvpn" --config "$R/conf/client.ovpn" > "$W/oc.log" 2>&1; fi
  fact "openvpn $WHAT: client exits $?"; wait $a; fact "openvpn $WHAT: server exits $?"
  for x in s c; do fact "openvpn $WHAT: $x: handshakes logged: $(grep -c 'key agreement' "$W/o$x.log"), groups: $(grep -o 'key agreement: [^,]*' "$W/o$x.log" | sort | uniq -c | tr '\n' ' ')"; done
  fact "openvpn $WHAT: server's provider: $(prov)"
  [ "$5" = 0 ] || fact "openvpn $WHAT: client's provider: $("$S/bin/slotshield-provstat" "$STATS.c" | grep -vE '=0$' | tr '\n' ' ')"
  fact "driver: $(ctl info | tr '\n' ' ')"
}
tello() { sed 's/^/  | /' "$W/o$1.log" | grep -vE 'OPTIONS|^  \|  +[a-z_]+ = ' | cut -c1-260 | head -n "${2:-40}"; }
ovpn_run "card at the server" fail "$FAKE" 32 0; tello s 400 | grep -vE "OPTIONS" | tail -n +150 | head -n 30
grep -hE 'Control Channel|Initialization Sequence|TLS: ' "$W/oc.log" | cut -c1-260 | head -n 12
ovpn_run "card at both ends" fail "$FAKE" 32 1
grep -hE 'Control Channel' "$W/oc.log" | head -n 2
ovpn_run "no slotshield.so" fail "$W/none.so" 6 0; grep -niE 'provider|openssl' "$W/os.log" | head -n 5
FAULT="open_err 2"; ovpn_run "no card, policy fail" fail "$FAKE" 8 0; tello s 600 | grep -iE 'slotshield|error|fail|alert' | head -n 12
ovpn_run "no card, policy software" software "$FAKE" 6 0; FAULT=
WHAT="broken openssl.cnf"; conf fail "$FAKE"; echo '[broken' >> "$R/conf/openssl.cnf"
env_run timeout 3 "$S/bin/openvpn" --config "$R/conf/server.ovpn" > "$W/os.log" 2>&1; fact "openvpn $WHAT: exits $? (124: it ran)"; tello s 12
if [ "$(id -u)" = 0 ]; then
  echo "chroot $W/empty" > "$W/ch"; ocfg server 16000 16001 3; cat "$W/ch" >> "$R/conf/server.ovpn"; mkdir -p "$W/empty/tmp"
  conf fail "$FAKE"; rm -f "$STATS"; ctl new
  env_run timeout 8 "$S/bin/openvpn" --config "$R/conf/server.ovpn" > "$W/os.log" 2>&1 & a=$!
  env OPENSSL_CONF=/dev/null timeout 7 "$S/bin/openvpn" --config "$R/conf/client.ovpn" > "$W/oc.log" 2>&1; wait $a
  fact "openvpn chroot: handshakes $(grep -c 'key agreement' "$W/os.log"), provider: $(prov)"; tello s 60 | grep -iE 'chroot|slotshield|error' | head
  chmod 711 "$W" "$S" "$S/bin" "$S/lib"
  if command -v setpriv; then setpriv --reuid 65534 --regid 65534 --clear-groups "$S/bin/openvpn" --version | head -n 1; fi
fi
at "openvpn done"
fi
out pass
