#!/usr/bin/env bash
# Tests for sparky-cert-renew: a local TLS server, stub firewall and runuser. No root.
set -uo pipefail
here=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
tmp=$(mktemp -d); server=""
trap '[[ -n $server ]] && kill $server 2>/dev/null; rm -rf "$tmp"' EXIT
port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
mkdir "$tmp/bin"
mk() { openssl req -x509 -newkey rsa:2048 -nodes -days "$2" -keyout "$tmp/$1.key" -out "$tmp/$1.crt" -subj "/CN=$3" -addext "subjectAltName=DNS:$3" 2>/dev/null; }
mk good 90 llm.test; mk old 5 llm.test; mk other 90 other.test
serve() {
  [[ -n $server ]] && { kill $server; wait $server 2>/dev/null; }
  openssl s_server -accept "127.0.0.1:$port" -cert "$tmp/$1.crt" -key "$tmp/$1.key" -quiet >/dev/null 2>&1 </dev/null & server=$!
  sleep 0.5
}
cat > "$tmp/fw" <<'S'
#!/usr/bin/env bash
echo "fw $*" >> "$LOG"
[[ $1 == status ]] && echo "egress window: ${WINDOW:-closed}"
exit 0
S
printf '#!/usr/bin/env bash\necho "restart $*" >> "$LOG"\n' > "$tmp/bin/runuser"
chmod +x "$tmp/fw" "$tmp/bin/runuser"
export LOG="$tmp/log" PATH="$tmp/bin:$PATH" LITELLM_HOST=llm.test DOCKER_USER=$(id -un) ADDR="127.0.0.1:$port" FIREWALL="$tmp/fw" TRIES=1 SLEEP=0
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass+1)); echo "ok   - $1"; else fail=$((fail+1)); echo "FAIL - $1"; fi; }
run() { : > "$LOG"; "$here/sparky-cert-renew" >"$tmp/out" 2>&1; rc=$?; }

serve good; run
check "a good certificate: nothing opened or restarted" '(( rc == 0 )) && [[ ! -s $LOG ]]'
serve old; run
check "near expiry: opens, restarts, closes"            'grep -q "^fw open 10" "$LOG" && grep -q "restart .*docker restart traefik" "$LOG" && [[ $(tail -1 "$LOG") == "fw close" ]]'
check "still old afterwards: fails"                     '(( rc == 1 )) && grep -q "NOT renewed" "$tmp/out"'
WINDOW="OPEN (expires 1h)" run
check "someone else's window is left alone"             '! grep -qE "^fw (open|close)" "$LOG" && grep -q restart "$LOG"'
serve other; run
check "certificate for another name counts as due"      'grep -q restart "$LOG"'
echo; echo "$pass passed, $fail failed"; (( fail == 0 ))
