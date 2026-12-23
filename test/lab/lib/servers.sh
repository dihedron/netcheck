# shellcheck shell=bash
# The real servers on nc-servers, the router's fault chain, and what the client
# needs to use them (trust, names, Kerberos).

readonly CONSUL_VERSION_DEFAULT=1.22.7
readonly CONSUL_SHA256_DEFAULT=fe25cecd8dd3552a8e5b0941cde1d79bb6004eac384aa45679dd1398f947201d

# secret NAME: a random value kept under the state directory (git-ignored),
# created on first use (LT-1).
secret() {
	local file="$LAB_STATE_DIR/secret-$1"
	[[ -f "$file" ]] || (umask 077 && openssl rand -hex 16 >"$file")
	cat "$file"
}

# vm_push VM SRC DEST: copies a file into a VM.
vm_push() { lxd file push "$2" "$1$3" >/dev/null; }

pki_up() {
	# the certificates live for days: a lab rebuilt weeks later needs new ones
	if [[ ! -f "$LAB_STATE_DIR/pki/server.pem" ]] ||
		! openssl x509 -checkend 86400 -noout -in "$LAB_STATE_DIR/pki/server.pem" >/dev/null; then
		info "generating the lab's certificates"
		rm -rf "$LAB_STATE_DIR/pki"
		(cd "$REPO_DIR" && go run ./test/lab/pki "$LAB_STATE_DIR/pki")
	fi
}
