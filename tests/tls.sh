#!/usr/bin/env bash
# std.tls and std.https against certificates made here: what must work, and what must be refused.
#   tests/tls.sh [yerux-self]     needs openssl, curl and python3 (SKIP without them); Linux x86-64
set -u
cd "$(dirname "$0")/.." || exit 2
if [ "$(uname -s)-$(uname -m)" != Linux-x86_64 ]; then echo "tls: SKIP (Linux x86-64 only)"; exit 0; fi
for tool in openssl curl python3; do
  command -v "$tool" >/dev/null 2>&1 || { echo "tls: SKIP ($tool not found)"; exit 0; }
done
ROOT="$PWD"; source tests/native_bin.sh
Y="${1:-$(native_bin)}" || exit 2
W="$(mktemp -d /tmp/yerux_tls.XXXXXX)" || exit 2
PIDS=()
cleanup() { for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null; done; rm -rf -- "$W"; }
trap cleanup EXIT
passed=0; failed=0
ok() { passed=$((passed + 1)); }
bad() { failed=$((failed + 1)); echo "FAIL $1"; [ -z "${2:-}" ] || printf '%s\n' "$2" | head -n 5; }
# expect NAME PATTERN COMMAND...: the output (both streams) contains PATTERN
expect() {
  local name=$1 want=$2 got; shift 2
  got=$(timeout 30 "$@" 2>&1)
  case "$got" in *"$want"*) ok;; *) bad "$name (wanted: $want)" "$got";; esac
}
free_port() { python3 -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])'; }
wait_port() { # wait until FILE says it is ready
  for _ in $(seq 1 100); do grep -qE '^(ready|ACCEPT)' "$1" 2>/dev/null && return 0; sleep 0.1; done
  return 1
}

# ── certificates ──
cat >"$W/ca.cnf" <<'CNF'
[req]
distinguished_name = name
[name]
[root]
basicConstraints = critical,CA:TRUE
keyUsage = critical,keyCertSign,cRLSign
[ca]
default_ca = own
[own]
new_certs_dir = .
database = index
serial = serial
default_md = sha256
policy = any
unique_subject = no
copy_extensions = none
[any]
commonName = supplied
[leaf]
basicConstraints = CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = serverAuth
subjectAltName = DNS:localhost,DNS:*.apps.test,IP:127.0.0.1
[clientonly]
basicConstraints = CA:FALSE
extendedKeyUsage = clientAuth
subjectAltName = DNS:localhost
[nosan]
basicConstraints = CA:FALSE
extendedKeyUsage = serverAuth
CNF
(
  cd "$W" || exit 1
  : >index; echo 1000 >serial
  authority() {
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout "$1.key" -out "$1.pem" \
      -days 30 -subj "/CN=$1" -config ca.cnf -extensions root
  }
  # leaf NAME SECTION CA [DATES...]
  leaf() {
    local name=$1 section=$2 ca=$3; shift 3
    openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout "$name.key" -out "$name.csr" \
      -subj "/CN=localhost" -config ca.cnf &&
    openssl ca -batch -notext -config ca.cnf -cert "$ca.pem" -keyfile "$ca.key" -in "$name.csr" -out "$name.pem" \
      -extensions "$section" "$@"
  }
  authority ca && authority other &&
  leaf good leaf ca -days 7 &&
  leaf expired leaf ca -startdate 20200101000000Z -enddate 20200102000000Z &&
  leaf future leaf ca -startdate 20900101000000Z -enddate 20900102000000Z &&
  leaf clientonly clientonly ca -days 7 &&
  leaf nosan nosan ca -days 7 &&
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout self.key -out self.pem -days 7 \
    -subj /CN=localhost -config ca.cnf -addext subjectAltName=DNS:localhost &&
  openssl pkey -in good.key -aes256 -passout pass:secret -out locked.key
) >"$W/openssl.log" 2>&1 || { echo "tls: cannot make the test certificates"; tail -n 20 "$W/openssl.log"; exit 1; }

for name in server client writer fetch; do
  "$Y" build "tests/tls/$name.yx" -o "$W/$name" >"$W/build.log" 2>&1 || { echo "tls: $name does not build"; cat "$W/build.log"; exit 1; }
done
# only programs that import std.tls depend on the library
printf 'import std.net\nfn main() { print(1) }\n' >"$W/plain.yx"
if "$Y" build "$W/plain.yx" -o "$W/plain" >/dev/null 2>&1 && ! grep -q libssl "$W/plain"; then ok; else bad "a program without std.tls names libssl"; fi

# serve CERT KEY [MODE]: starts the Yerux server; PORT and LOG say where
serve() {
  PORT=$(free_port); LOG="$W/server-$PORT.log"
  "$W/server" "$W/$1.pem" "$W/$2.key" "$PORT" 0 ${3:-} >"$LOG" 2>&1 &
  PIDS+=($!); SERVER=$!
  wait_port "$LOG" || bad "server with $1 did not start" "$(cat "$LOG")"
}
C="$W/client"

# ── what must work ──
serve good good
CURL=(curl -sS --max-time 20 --cacert "$W/ca.pem" --resolve "localhost:$PORT:127.0.0.1")
U="https://localhost:$PORT"
expect "curl GET" "GET /a " "${CURL[@]}" "$U/a"
expect "curl POST" "POST /p hello" "${CURL[@]}" -d hello "$U/p"
expect "curl TLS 1.2" "GET /v " "${CURL[@]}" --tls-max 1.2 "$U/v"
expect "curl by address" "GET /ip " curl -sS --max-time 20 --cacert "$W/ca.pem" "https://127.0.0.1:$PORT/ip"
expect "curl keep-alive" "GET /two " "${CURL[@]}" "$U/one" "$U/two"
expect "curl HEAD" "200" "${CURL[@]}" -I "$U/h"
expect "curl large" "1048576" "${CURL[@]}" -o /dev/null -w '%{size_download}' "$U/big"
expect "client GET" "200 GET /c " "$C" "$PORT" localhost /c "$W/ca.pem"
expect "client POST" "200 POST /c data" "$C" "$PORT" localhost /c "$W/ca.pem" data
expect "client large" "200 1048576 bytes" "$C" "$PORT" localhost /big "$W/ca.pem"
expect "client by address" "200 GET /c " "$C" "$PORT" 127.0.0.1 /c "$W/ca.pem"
expect "client host:port" "200 GET /c " "$C" "$PORT" "localhost:$PORT" /c "$W/ca.pem"

# ── what the client must refuse ──
expect "unknown authority (system store)" "certificate verification failed" "$C" "$PORT" localhost /
expect "unknown authority (another file)" "certificate verification failed" "$C" "$PORT" localhost / "$W/other.pem"
expect "wrong name" "hostname mismatch" "$C" "$PORT" other.test / "$W/ca.pem"
expect "wildcard covers one label" "hostname mismatch" "$C" "$PORT" a.b.apps.test / "$W/ca.pem"
expect "wildcard" "200 " "$C" "$PORT" a.apps.test / "$W/ca.pem"
expect "wrong address" "IP address mismatch" "$C" "$PORT" 127.0.0.2 / "$W/ca.pem"
expect "empty name" "1 to 253 characters" "$C" "$PORT" "[]" / "$W/ca.pem"
expect "leading dot" "start or end with a dot" "$C" "$PORT" .test / "$W/ca.pem"
expect "odd character" "no host name has" "$C" "$PORT" 'local*' / "$W/ca.pem"
expect "path with a space" "invalid method, host or request path" "$C" "$PORT" localhost "/a b" "$W/ca.pem"
expect "missing authority file" "cannot load the authorities" "$C" "$PORT" localhost / "$W/nothing.pem"

# ── what the server must survive ──
expect "body over the limit" "413" "${CURL[@]}" -o /dev/null -w '%{http_code}' -d "$(printf 'x%.0s' $(seq 1 2000))" "$U/p"
expect "streaming handler" "501" "${CURL[@]}" -o /dev/null -w '%{http_code}' "$U/events"
"${CURL[@]}" "$U/boom" >/dev/null 2>&1
"${CURL[@]}" "$U/boom" >/dev/null 2>&1
"${CURL[@]}" "$U/boom" >/dev/null 2>&1
expect "after three panics" "GET /alive " "${CURL[@]}" "$U/alive"
curl -sS --max-time 10 "http://127.0.0.1:$PORT/" >/dev/null 2>&1
printf 'garbage\r\n\r\n' >"/dev/tcp/127.0.0.1/$PORT"
curl -sS --max-time 10 "$U/untrusted" >/dev/null 2>&1
expect "after noise" "GET /still " "${CURL[@]}" "$U/still"
# two silent connections take both workers only until the handshake time runs out (1.5 s)
exec 7<>"/dev/tcp/127.0.0.1/$PORT" 8<>"/dev/tcp/127.0.0.1/$PORT"
start=$(date +%s)
expect "silent peers" "GET /after " "${CURL[@]}" "$U/after"
[ $(($(date +%s) - start)) -le 10 ] && ok || bad "silent peers held the workers too long"
exec 7>&- 8>&-
# a request that trickles in is cut off as a whole, not byte by byte
got=$( (printf 'GET / HTTP/1.1\r\n'; for _ in $(seq 1 12); do sleep 0.3; printf 'x'; done) |
  timeout 20 openssl s_client -quiet -connect "127.0.0.1:$PORT" -CAfile "$W/ca.pem" 2>/dev/null)
case "$got" in *"408"*) ok;; *) bad "slow request" "$got";; esac
if command -v openssl >/dev/null; then
  got=$(echo | timeout 20 openssl s_client -connect "127.0.0.1:$PORT" -tls1_1 -cipher 'DEFAULT@SECLEVEL=0' 2>&1)
  case "$got" in *"BEGIN CERTIFICATE"*) bad "the server spoke TLS 1.1";; *) ok;; esac
fi
kill -0 "$SERVER" 2>/dev/null && ok || bad "the server died" "$(cat "$LOG")"

# ── certificates that must be refused ──
for case in "expired:certificate has expired" "future:certificate is not yet valid" "clientonly:unsuitable certificate purpose"; do
  serve "${case%%:*}" "${case%%:*}"
  expect "${case%%:*} certificate" "${case#*:}" "$C" "$PORT" localhost / "$W/ca.pem"
done
serve self self
expect "self-signed certificate" "self-signed certificate" "$C" "$PORT" localhost /
serve nosan nosan
# a certificate without names is matched by nothing but its common name, which OpenSSL accepts only here
got=$(timeout 20 "$C" "$PORT" other.test / "$W/ca.pem" 2>&1)
case "$got" in *"hostname mismatch"*) ok;; *) bad "certificate without names, other name" "$got";; esac

# ── a certificate that names its host only in the subject's common name ──
serve nosan nosan
expect "common name alone is not a name" "hostname mismatch" "$C" "$PORT" localhost / "$W/ca.pem"

# ── requests sent ahead on a kept connection ──
serve good good
got=$( (printf 'GET /first HTTP/1.1\r\nHost: x\r\n\r\nGET /second HT'; sleep 0.5
  printf 'TP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n'; sleep 1) |
  timeout 20 openssl s_client -quiet -connect "127.0.0.1:$PORT" -CAfile "$W/ca.pem" 2>/dev/null)
case "$got" in *"GET /first "*"GET /second "*) ok;; *) bad "half a pipelined request" "$got";; esac

# ── limits set to extremes ──
quick() { expect "$1" "200 GET /x " "$C" "$PORT" localhost /x "$W/ca.pem"; }
got=$(timeout 10 "$W/server" "$W/good.pem" "$W/good.key" "$(free_port)" 0 no-read-timeout 2>&1); code=$?
case "$code-$got" in 1-*"read_timeout_ms"*) ok;; *) bad "no read timeout (exit $code)" "$got";; esac
serve good good huge-timeouts
quick "huge timeouts"
serve good good huge-queue
quick "huge queue"

# ── the certificate files gone when a worker is replaced ──
cp "$W/good.pem" "$W/moving.pem"; cp "$W/good.key" "$W/moving.key"
serve moving moving
CURL=(curl -sS --max-time 10 --cacert "$W/ca.pem" --resolve "localhost:$PORT:127.0.0.1")
"${CURL[@]}" "https://localhost:$PORT/x" >/dev/null 2>&1
rm -f -- "$W/moving.pem"
for _ in 1 2 3 4; do "${CURL[@]}" "https://localhost:$PORT/boom" >/dev/null 2>&1; done
sleep 0.5
"${CURL[@]}" "https://localhost:$PORT/x" >/dev/null 2>&1
grep -q "cannot load the certificate" "$LOG" && ok || bad "a replaced worker without its certificate says nothing" "$(cat "$LOG")"
cp "$W/good.pem" "$W/moving.pem"
expect "the files are back" "GET /back " "${CURL[@]}" "https://localhost:$PORT/back"

# peer MODE: starts the other implementation; PORT says where
peer() {
  PORT=$(free_port); LOG="$W/peer-$1.log"
  python3 -I tests/tls/peer.py "$W/good.pem" "$W/good.key" "$PORT" "$1" >"$LOG" 2>&1 &
  PIDS+=($!)
  wait_port "$LOG" || bad "peer $1 did not start" "$(cat "$LOG")"
}
for case in "exact:200 10485760 bytes" "exactchunked:200 10485760 bytes" "exactclosed:200 10485760 bytes" \
    "over:exceeds the 10 MiB limit" "overclosed:exceeds the 10 MiB limit" "bighead:headers are too long" \
    "bothlengths:both Content-Length and Transfer-Encoding" "badname:invalid header" "barelf:invalid header" \
    "manyinterim:too many interim answers" "bigtrailers:trailers are too long"; do
  peer "${case%%:*}"
  expect "answer ${case%%:*}" "${case#*:}" "$C" "$PORT" localhost / "$W/ca.pem"
done
for name in '[127.0.0.1]evil.test' 'localhost:port' '[127.0.0.1]:'; do
  peer closed
  expect "host $name" "invalid method, host or request path" "$C" "$PORT" "$name" / "$W/ca.pem"
done
peer slowread
expect "a write as a whole" "write stopped: " timeout 8 "$W/writer" "$PORT" "$W/ca.pem"

# ── fetch: names, redirects and what must not follow them ──
LOG="$W/redirect.log"
python3 -I tests/tls/redirect.py "$W/good.pem" "$W/good.key" >"$LOG" 2>&1 &
PIDS+=($!)
wait_port "$LOG" || bad "the redirecting peer did not start" "$(cat "$LOG")"
read -r _ PA PB PP DNS <"$LOG"
HA="a.apps.test:$PA"; HB="b.apps.test:$PB"; UA="https://$HA"; UB="https://$HB"
enc() { python3 -I -c 'import sys, urllib.parse; print(urllib.parse.quote_from_bytes(sys.argv[1].encode(), safe=""))' "$1"; }
# go NAME WANTED URL [OPTIONS...]
go() { local name=$1 want=$2 url=$3; shift 3; expect "fetch: $name" "$want" "$W/fetch" "$url" "$W/ca.pem" "$DNS" "$@"; }
# to NAME WANTED CODE LOCATION [OPTIONS...]: fetch from the first origin a redirect to LOCATION
to() { local name=$1 want=$2 code=$3 location=$4; shift 4; go "$name" "$want" "$UA/r?s=$code&to=$(enc "$location")" "$@"; }
SECRETS=(header=Authorization:t header=Cookie:c=1 header=Proxy-Authorization:p header=X-Keep:k)

go "a name" "200 GET /echo?q=1 host=$HA body=" "$UA/echo?q=1#part"
go "an address" "200 GET /echo host=127.0.0.1:$PA" "https://127.0.0.1:$PA/echo"
go "the second address" "200 GET /echo " "https://two.apps.test:$PA/echo"
go "no path" "200 GET / host=$HA" "$UA"
go "wrong name" "hostname mismatch" "https://other.test:$PA/echo"
expect "fetch: unknown authority" "certificate verification failed" "$W/fetch" "$UA/echo" "$W/other.pem" "$DNS"
to "redirect to a wrong name" "hostname mismatch" 302 "https://other.test:{A}/echo"
to "absolute path" "200 GET /echo host=$HA" 301 "/echo"
to "relative path" "200 GET /echo host=$HA" 302 "x/../echo"
to "dot segments" "200 GET /echo host=$HA" 302 "/a/b/../../../echo"
to "query only" "200 GET /echo host=$HA" 302 "?s=302&to=%2Fecho"
to "scheme-relative" "200 GET /echo host=$HB" 302 "//b.apps.test:{B}/echo"
go "chain" "200 GET /echo " "$UA/chain?n=10"
go "one hop too many" "too many redirects" "$UA/chain?n=11"
go "a lower limit" "too many redirects" "$UA/chain?n=3" redirects=2
go "a loop" "too many redirects" "$UA/slow?s=0"
to "redirects off" "302 moved" 302 "/echo" redirects=0
go "no Location" "302 no location" "$UA/nowhere"
go "two Locations" "two Location headers" "$UA/twice"

# the origin
to "same origin keeps credentials" "authorization=t cookie=c=1 proxy-authorization=p x-keep=k" 302 "$UA/echo" "${SECRETS[@]}"
to "another host drops them" "host=b.apps.test:$PA x-keep=k body=" 302 "https://b.apps.test:{A}/echo" "${SECRETS[@]}"
to "another port drops them" "host=a.apps.test:$PB x-keep=k body=" 307 "https://a.apps.test:{B}/echo" "${SECRETS[@]}"
to "they do not come back" "host=$HA x-keep=k body=" 302 "$UB/r?s=302&to=$(enc "$UA/echo")" "${SECRETS[@]}"

# methods and bodies
BODY=(method=POST body=secret header=Content-Type:text/x)
for code in 301 302 303; do
  to "$code turns POST into GET" "200 GET /echo host=$HA body=" "$code" "/echo" "${BODY[@]}"
  to "$code to another origin without the body" "200 GET /echo host=$HB body=" "$code" "$UB/echo" "${BODY[@]}"
done
for code in 307 308; do
  to "$code repeats the body" "200 POST /echo host=$HA content-type=text/x body=secret" "$code" "/echo" "${BODY[@]}"
  to "$code never sends it elsewhere" "request body to another origin" "$code" "$UB/echo" "${BODY[@]}"
done
to "303 turns PUT into GET" "200 GET /echo host=$HA body=" 303 "/echo" method=PUT body=secret
to "302 after PUT is returned" "302 moved" 302 "/echo" method=PUT body=secret
to "307 keeps DELETE" "200 DELETE /echo" 307 "/echo" method=DELETE

# never out of https, and nothing odd
for location in "http://a.apps.test:{P}/x" "HTTP://127.0.0.1:{P}/x" "http:x"; do
  to "downgrade $location" "from https to http" 302 "$location" "${SECRETS[@]}"
done
for location in "" "ftp://a.apps.test/x" "javascript:alert(1)" "https:/echo" "https:echo" ":x" "https://" "//" \
    "https://u:p@b.apps.test/" "https://a.apps.test:0/" "https://a.apps.test:65536/" "https://a.apps.test:x/" \
    "https://[zz]/" "https://[::1]x/" "https://a..test:{A}/" "https://127.1:{A}/" "https://%61.apps.test/" \
    '/\b.apps.test/' "/a b" $'/a\tb' $'/a\x01b' $'/a\x7fb' $'/caf\xc3\xa9' "/$(printf 'a%.0s' $(seq 1 9000))"; do
  to "Location $(printf '%q' "${location:0:40}")" "error: " 302 "$location"
done
# nothing of a Location with a line break becomes part of the next request
got=$(timeout 30 "$W/fetch" "$UA/r?s=302&to=%2Fecho%0D%0AX-Injected%3A%201" "$W/ca.pem" "$DNS" 2>&1)
case "$got" in "200 "*x-injected*) bad "header injection through Location" "$got";; "200 GET /echo "*) ok;; *) bad "line break in Location" "$got";; esac
grep -q "plain HTTP reached" "$LOG" && bad "plain HTTP was reached" "$(cat "$LOG")" || ok

# what the caller gives
for url in "http://a.apps.test:$PP/" "a.apps.test/" "https:///x" "https://u@a.apps.test/" "https://a.apps.test./"; do
  go "URL $url" "error: " "$url"
done
go "line break in the URL" "malformed URL" "$UA/echo" inject=url
go "line break in a header" "invalid header" "$UA/echo" inject=header
go "line break in the method" "invalid method" "$UA/echo" inject=method
go "Host from the caller" "are set by the client" "$UA/echo" header=Host:evil.test

# bounds
go "body at the limit" "200 1000 bytes" "$UA/size?n=1000" max_body=1000
go "body over the limit" "exceeds the size limit" "$UA/size?n=1001" max_body=1000
go "ten MiB and a byte" "exceeds the 10 MiB limit" "$UA/size?n=10485761" max_body=99999999
start=$(date +%s)
go "the time is for all the hops" "error: " "$UA/slow?s=0.5" timeout=1500
[ $(($(date +%s) - start)) -le 5 ] && ok || bad "fetch outlived its time"

# ── identities that must not load ──
for case in "good:other:cannot load the private key" "good:locked:cannot load the private key" "nothing:good:cannot load the certificate"; do
  IFS=: read -r cert key want <<<"$case"
  got=$(timeout 20 "$W/server" "$W/$cert.pem" "$W/$key.key" "$(free_port)" 0 2>&1 </dev/null); code=$?
  case "$code-$got" in 1-*"$want"*|1-*"does not match"*) ok;; *) bad "identity $cert/$key (exit $code)" "$got";; esac
done

# ── answers from another implementation ──
for case in "chunked:200 hello, world:0" "interim:200 ok:0" "closed:200 whole:0" "cut:without a close notice:1" \
    "short:shorter than its Content-Length|without a close notice:1" "badchunk:chunk size is invalid:1" \
    "twolengths:invalid Content-Length:1" "noise:malformed status line:1"; do
  IFS=: read -r mode want code <<<"$case"
  PORT=$(free_port); LOG="$W/peer-$mode.log"
  python3 -I tests/tls/peer.py "$W/good.pem" "$W/good.key" "$PORT" "$mode" >"$LOG" 2>&1 &
  PIDS+=($!)
  wait_port "$LOG" || { bad "peer $mode did not start" "$(cat "$LOG")"; continue; }
  got=$(timeout 20 "$C" "$PORT" localhost / "$W/ca.pem" 2>&1); status=$?
  if [ "$status" = "$code" ] && printf '%s' "$got" | grep -qE -- "$want"; then ok; else bad "peer $mode (exit $status)" "$got"; fi
done
PORT=$(free_port)
openssl s_server -accept "127.0.0.1:$PORT" -cert "$W/good.pem" -key "$W/good.key" -www >"$W/s_server.log" 2>&1 &
PIDS+=($!)
wait_port "$W/s_server.log"
expect "client against openssl s_server" "200 " "$C" "$PORT" localhost / "$W/ca.pem"

echo "tls: $passed passed, $failed failed"
[ "$failed" = 0 ]
