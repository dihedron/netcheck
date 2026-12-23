# check: the KDC of LAB.TEST runs, the principal probe has the password in
# $USER_PW, and Apache's keytab holds HTTP/nc-servers.lab. The database's
# master password is $MASTER_PW.
check() {
	[ -f /var/lib/krb5kdc/principal ] || return 1
	systemctl is-active --quiet krb5-kdc || return 1
	klist -k /etc/apache2/http.keytab 2>/dev/null | grep -q 'HTTP/nc-servers.lab@LAB.TEST' || return 1
	# the password works: a ticket for probe, in a cache of our own
	printf '%s\n' "$USER_PW" | KRB5CCNAME=/tmp/krb5cc_lab_check kinit probe@LAB.TEST >/dev/null 2>&1 || return 1
	kdestroy -c /tmp/krb5cc_lab_check 2>/dev/null || true
}

apply() {
	# kdb5_util and kadmin.local read passwords from the terminal, which a
	# course has not: they take them as arguments, inside the VM only
	[ -f /var/lib/krb5kdc/principal ] || kdb5_util create -s -r LAB.TEST -P "$MASTER_PW" >/dev/null
	systemctl enable krb5-kdc >/dev/null 2>&1
	systemctl restart krb5-kdc
	kadmin.local -q "addprinc -pw $USER_PW probe@LAB.TEST" >/dev/null 2>&1 || kadmin.local -q "cpw -pw $USER_PW probe@LAB.TEST" >/dev/null
	kadmin.local -q "getprinc HTTP/nc-servers.lab@LAB.TEST" 2>/dev/null | grep -q '^Principal:' ||
		kadmin.local -q "addprinc -randkey HTTP/nc-servers.lab@LAB.TEST" >/dev/null
	rm -f /etc/apache2/http.keytab
	kadmin.local -q "ktadd -k /etc/apache2/http.keytab HTTP/nc-servers.lab@LAB.TEST" >/dev/null
	chown www-data: /etc/apache2/http.keytab
	chmod 600 /etc/apache2/http.keytab
}
