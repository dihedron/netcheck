# shellcheck shell=bash
# Logging, settings, state and the LXD helpers of the lab.

if [[ -t 2 ]]; then
	C_RED=$'\033[31m' C_GREEN=$'\033[32m' C_YELLOW=$'\033[33m' C_OFF=$'\033[0m'
else
	C_RED='' C_GREEN='' C_YELLOW='' C_OFF=''
fi
section() { printf '\n== %s\n' "$*" >&2; }
info() { printf '   %s\n' "$*" >&2; }
warn() { printf '%swarning:%s %s\n' "$C_YELLOW" "$C_OFF" "$*" >&2; }
die() {
	printf '%serror:%s %s\n' "$C_RED" "$C_OFF" "$*" >&2
	exit 1
}

# load_settings: lab.env, then lab.local.env, then the environment (which wins).
load_settings() {
	local name saved=()
	for name in $(compgen -A variable LAB_); do
		saved+=("$name=${!name}")
	done
	# shellcheck source=../lab.env
	source "$LAB_DIR/lab.env"
	# shellcheck source=/dev/null
	[[ -f "$LAB_DIR/lab.local.env" ]] && source "$LAB_DIR/lab.local.env"
	local pair
	for pair in "${saved[@]}"; do
		printf -v "${pair%%=*}" '%s' "${pair#*=}"
	done
	LAB_STATE_DIR="$LAB_DIR/.state"
	mkdir -p "$LAB_STATE_DIR"
}

# lxd ARGS: lxc in the lab's project.
lxd() { lxc --project "$LAB_PROJECT" "$@"; }
readonly VMS=(nc-fw nc-servers nc-client)

# vm_ip VM NETWORK: the address of the VM on the client's or the servers' network.
vm_ip() {
	case "$1/$2" in
	nc-client/client) echo "$LAB_SUBNET_CLIENT.$LAB_HOST_CLIENT" ;;
	nc-fw/client) echo "$LAB_SUBNET_CLIENT.$LAB_HOST_FW" ;;
	nc-fw/servers) echo "$LAB_SUBNET_SERVERS.$LAB_HOST_FW" ;;
	nc-servers/servers) echo "$LAB_SUBNET_SERVERS.$LAB_HOST_SERVERS" ;;
	*) die "vm_ip: $1 has no address on $2" ;;
	esac
}

# vm_ip6 VM NETWORK: the IPv6 (ULA) address of the VM on the network.
vm_ip6() {
	case "$1/$2" in
	nc-client/client) echo "fd42:77:77:1::$LAB_HOST_CLIENT" ;;
	nc-fw/client) echo "fd42:77:77:1::$LAB_HOST_FW" ;;
	nc-fw/servers) echo "fd42:77:77:2::$LAB_HOST_FW" ;;
	nc-servers/servers) echo "fd42:77:77:2::$LAB_HOST_SERVERS" ;;
	*) die "vm_ip6: $1 has no address on $2" ;;
	esac
}

# vm_run VM COMMAND...: runs a command in the VM as root.
vm_run() {
	local vm="$1"
	shift
	lxd exec "$vm" -- "$@"
}
