# check: Apache listens only on 8081 (nginx has 80), with mod_auth_gssapi and
# the site lab, and no default site.
check() {
	[ "$(cat /etc/apache2/ports.conf)" = "Listen 8081" ] || return 1
	[ -e /etc/apache2/mods-enabled/auth_gssapi.load ] || return 1
	[ -e /etc/apache2/sites-enabled/lab.conf ] || return 1
	[ ! -e /etc/apache2/sites-enabled/000-default.conf ]
}

apply() {
	echo 'Listen 8081' >/etc/apache2/ports.conf
	a2dissite 000-default >/dev/null 2>&1 || true
	a2enmod auth_gssapi >/dev/null
	a2ensite lab >/dev/null
}
