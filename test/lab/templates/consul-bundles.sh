# check: Consul holds the bundle in its key/value store (checks/lab) and in
# the metadata of the service web1. $1: the service's address.
kv() {
	printf 'id: from-consul-kv\ndescription: a bundle kept in the Consul key/value store\nchecks:\n  - name: web\n    address: nc-servers.lab:80\n'
}
sr() {
	printf 'id: from-consul-sr\nchecks:\n  - name: web\n    address: nc-servers.lab:80'
}

check() {
	[ "$(curl -fsS http://127.0.0.1:8500/v1/kv/checks/lab?raw 2>/dev/null)" = "$(kv)" ] || return 1
	[ "$(curl -fsS http://127.0.0.1:8500/v1/agent/service/web1 2>/dev/null | jq -r '.Meta.netcheck')" = "$(sr)" ]
}

apply() {
	for _ in $(seq 1 60); do curl -fsS http://127.0.0.1:8500/v1/status/leader 2>/dev/null | grep -q : && break; sleep 1; done
	kv | curl -fsS -X PUT --data-binary @- http://127.0.0.1:8500/v1/kv/checks/lab >/dev/null
	curl -fsS -X PUT http://127.0.0.1:8500/v1/agent/service/register --data "$(jq -n --arg b "$(sr)" --arg a "$1" \
		'{Name: "web", ID: "web1", Port: 80, Address: $a, Tags: ["lab"], Meta: {netcheck: $b}}')" >/dev/null
}
