# check: $1 holds $2 bytes of "x" (the web server's big files).
check() {
	[ "$(stat -c %s "$1" 2>/dev/null)" = "$2" ]
}

apply() {
	head -c "$2" /dev/zero | tr '\0' 'x' >"$1"
}
