# check: /etc/hosts has the line "$1 $2" for the name $2.
check() {
	grep -qx "$1 $2" /etc/hosts
}

apply() {
	sed -i "/ $2\$/d" /etc/hosts
	echo "$1 $2" >>/etc/hosts
}
