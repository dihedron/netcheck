# shellcheck shell=bash
# The lab's courses (.specs/netcheck-lab-courses.md): what they need that a
# course cannot make (random values, the SSH key, the PKI, the DTLS server),
# and how lab.sh runs them.

# courses_state makes what the courses read from the state directory.
courses_state() {
	local dir="$LAB_STATE_DIR"
	mkdir -p "$dir" && chmod 0700 "$dir"
	# LXD makes a pool in a directory that exists and is empty
	[[ -z "$LAB_STORAGE_SOURCE" || "$LAB_POOL_DRIVER" != dir ]] || lxc storage show "$LAB_POOL" >/dev/null 2>&1 || mkdir -p "$LAB_STORAGE_SOURCE"
	[[ -f "$dir/id_ed25519" ]] || ssh-keygen -q -t ed25519 -N '' -C netcheck-lab -f "$dir/id_ed25519"
	: >"$dir/known_hosts"
	secret krb-master >/dev/null
	secret krb-user >/dev/null
	pki_up
	(cd "$REPO_DIR" && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -o "$dir/dtlsd" ./test/lab/dtlsd) || die "cannot build dtlsd"
}

# lab_course COURSE [ARGS]: one of the lab's courses, with the settings of
# lab.env, by LAB_SIDEREAL.
lab_course() {
	local course="$1"
	shift
	(cd "$LAB_DIR" && "$LAB_SIDEREAL" course apply -o human "courses/$course" \
		-p project="$LAB_PROJECT" -p pool="$LAB_POOL" -p pool_driver="$LAB_POOL_DRIVER" -p storage="$LAB_STORAGE_SOURCE" \
		-p image="$LAB_IMAGE" -p net_client="$LAB_NET_CLIENT" -p net_servers="$LAB_NET_SERVERS" \
		-p subnet_client="$LAB_SUBNET_CLIENT" -p subnet_servers="$LAB_SUBNET_SERVERS" \
		-p host_client="$LAB_HOST_CLIENT" -p host_servers="$LAB_HOST_SERVERS" -p host_fw="$LAB_HOST_FW" \
		-p client_cpus="$LAB_CLIENT_CPUS" -p client_memory="$LAB_CLIENT_MEMORY" \
		-p servers_cpus="$LAB_SERVERS_CPUS" -p servers_memory="$LAB_SERVERS_MEMORY" \
		-p fw_cpus="$LAB_FW_CPUS" -p fw_memory="$LAB_FW_MEMORY" "$@") || die "course $course failed"
}

# preflight_sidereal: the courses need sidereal 0.3.0 or later and its LXD
# plugin, pinned in sidereal.lock.
preflight_sidereal() {
	local have
	have="$("$LAB_SIDEREAL" version 2>/dev/null | awk 'NF {print $2; exit}')" ||
		die "sidereal not found ($LAB_SIDEREAL): install it, https://github.com/dihedron/sidereal"
	have="${have#v}"
	[[ "$have" == 0.0.0 || "$(printf '%s\n0.3.0\n' "$have" | sort -V | head -1)" == 0.3.0 ]] ||
		die "sidereal $have: the lab needs 0.3.0 or later"
	(cd "$LAB_DIR" && "$LAB_SIDEREAL" plugin list 2>/dev/null | grep -q '^lxd') ||
		die "sidereal's LXD plugin does not answer: (cd test/lab && sidereal plugin install)"
}
