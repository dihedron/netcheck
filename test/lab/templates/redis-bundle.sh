# check: Redis holds the bundle checks/lab.
bundle() {
	printf 'id: from-redis\ndescription: a bundle kept in Redis\nchecks:\n  - name: web\n    address: nc-servers.lab:80\n'
}

check() {
	[ "$(redis-cli -p 6379 get checks/lab)" = "$(bundle)" ]
}

apply() {
	for _ in $(seq 1 20); do redis-cli -p 6379 ping >/dev/null 2>&1 && break; sleep 1; done
	bundle | redis-cli -p 6379 -x set checks/lab >/dev/null
}
