# shellcheck shell=bash
# The three VMs: their cloud-init and their network wiring. The client reaches
# the servers' network only through nc-fw, whose second leg is on that network.

vms_status() {
	section "Status"
	lxd list -c ns4 2>/dev/null || info "the lab does not exist"
}
