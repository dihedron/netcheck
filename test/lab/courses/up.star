"""Builds the lab, or completes a partial one (.specs/netcheck-lab-courses.md):
the host's LXD objects, the router nc-fw between the client's and the
servers' networks, the servers on nc-servers and the client nc-client.

nc-fw and nc-servers are reached by SSH as deploy; nc-client has no sudo,
on purpose, so it is reached through LXD (lxd.exec and lxd.file_put)."""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//local", "local")
load("@op//lxd", "lxd")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("@op//user", "user")
load("//courses/settings.star", "OWNER", "cloud_init_done", "ip", "ip6", "lab_params", "outer", "vm_host")

PARAMS = lab_params(
    pems = param.string(default = ""),  # the files of .state/pki, space separated
    consul_version = param.string(default = "1.22.7"),
    consul_sha256 = param.string(default = "fe25cecd8dd3552a8e5b0941cde1d79bb6004eac384aa45679dd1398f947201d"),
)

SERVERS_PACKAGES = ["nginx", "openssh-server", "socat", "openssl", "redis-server", "dnsmasq", "krb5-kdc",
                    "krb5-admin-server", "krb5-user", "ncat", "nftables", "jq"]

def main(ctx):
    p = ctx.params
    key = local.read(src = ".state/id_ed25519.pub").out.content.strip()
    lp = host_lxd(p)
    join([
        spawn(vm, lp, p, "nc-fw", p.fw_cpus, p.fw_memory, "client", ["nftables"], key = key, forward = True, servers_nic = True),
        spawn(vm, lp, p, "nc-servers", p.servers_cpus, p.servers_memory, "servers", SERVERS_PACKAGES, key = key),
        spawn(vm, lp, p, "nc-client", p.client_cpus, p.client_memory, "client", ["libcap2-bin", "iputils-ping", "iproute2", "jq"], probe = True),
    ])
    fw = vm_host(lp, p, "nc-fw", "client")
    srv = vm_host(lp, p, "nc-servers", "servers")
    router(p, fw)
    routes(srv, render("templates/netplan-routes.yaml", dest = p.subnet_client + ".0/24", via = ip(p, "nc-fw", "servers"),
                       dest6 = "fd42:77:77:1::/64", via6 = ip6(p, "nc-fw", "servers")))
    servers(p, srv)
    client(p, lp)

def render(src, **data):
    return template.render(local.read(src = src).out.content, **data)

def host_lxd(p):
    """The storage pool, the client's and the servers' networks and the project."""
    lx = lxd.connect(owner = OWNER)
    pool = {"name": p.pool, "driver": p.pool_driver}
    if p.storage:
        pool["source"] = p.storage
    lxd.storage_pool(lx, **pool)
    for name, subnet, n, domain in [(p.net_client, p.subnet_client, 1, "nclab"), (p.net_servers, p.subnet_servers, 2, "ncsrv")]:
        # fixed IPv6 addresses need DHCPv6 stateful
        lxd.network(lx, name = name, config = {
            "ipv4.address": subnet + ".1/24",
            "ipv4.nat": "true",
            "ipv6.address": "fd42:77:77:%d::1/64" % n,
            "ipv6.nat": "true",
            "ipv6.dhcp.stateful": "true",
            "dns.domain": domain,
        })
    lxd.project(lx, name = p.project, features = {"images": False, "profiles": True})
    return outer(p)

def vm(lp, p, name, cpus, memory, net, packages, key = "", probe = False, forward = False, servers_nic = False):
    """A VM on its network at its addresses, running, cloud-init done."""
    network = p.net_client if net == "client" else p.net_servers
    devices = {
        "root": {"type": "disk", "path": "/", "pool": p.pool},
        "eth0": {"type": "nic", "network": network, "name": "eth0", "ipv4.address": ip(p, name, net), "ipv6.address": ip6(p, name, net)},
    }
    if servers_nic:
        devices["eth1"] = {"type": "nic", "network": p.net_servers, "name": "eth1",
                           "ipv4.address": ip(p, name, "servers"), "ipv6.address": ip6(p, name, "servers")}
    lxd.instance(lp, name = name, type = "virtual-machine", image = p.image, state = "running", wait_agent = True,
        config = {
            "limits.cpu": cpus,
            "limits.memory": memory,
            "cloud-init.user-data": render("templates/vm-user-data.yaml", packages = packages, key = key, probe = probe, forward = forward),
        },
        devices = devices)
    cloud_init_done(lp, name)

def router(p, h):
    """nc-fw: its address on the servers' network, no redirects, and the
    nftables chain faults that the tests fill."""
    net = file.content(h, path = "/etc/netplan/60-lab.yaml", mode = "0600", _become = True,
                       data = render("templates/netplan-fw.yaml", ip = ip(p, "nc-fw", "servers"), ip6 = ip6(p, "nc-fw", "servers")))
    if net.changed:
        cmd.query(h, script = "netplan apply 2>/dev/null", _become = True)
    if file.copy(h, src = "templates/sysctl-fw.conf", dest = "/etc/sysctl.d/91-lab-redirects.conf", mode = "0644", _become = True).changed:
        cmd.query(h, script = "sysctl --system >/dev/null", _become = True)
    nft = file.copy(h, src = "templates/nftables.conf", dest = "/etc/nftables.conf", mode = "0755", _become = True)
    service.service(h, name = "nftables", state = "started", enabled = True, _become = True)
    if nft.changed:
        service.restart(h, name = "nftables", _become = True)

def routes(h, netplan):
    """nc-servers: no redirects, and the route to the client's network
    through nc-fw."""
    if file.copy(h, src = "templates/sysctl-hosts.conf", dest = "/etc/sysctl.d/91-lab-redirects.conf", mode = "0644", _become = True).changed:
        cmd.query(h, script = "sysctl --system >/dev/null && ip route flush cache", _become = True)
    if file.content(h, path = "/etc/netplan/61-lab-routes.yaml", mode = "0600", data = netplan, _become = True).changed:
        cmd.query(h, script = "netplan apply 2>/dev/null", _become = True)

def unit(h, name, description, exec, user = ""):
    """A systemd unit of the lab, enabled and started, restarted when it changed."""
    return file.content(h, path = "/etc/systemd/system/%s.service" % name, mode = "0644", _become = True,
                        data = render("templates/lab.service", description = description, exec = exec, user = user)).changed

def started(h, name, changed):
    service.service(h, name = name, state = "started", enabled = True, daemon_reload = True, _become = True)
    if changed:
        service.restart(h, name = name, _become = True)

def servers(p, h):
    """The lab's real servers on nc-servers: nginx, the small TCP, UDP and
    DTLS servers, Redis, Consul, a Kerberos KDC and Apache with SPNEGO."""
    for name in ["apache2", "libapache2-mod-auth-gssapi", "unzip", "curl"]:
        pkg.package(h, name = name, _become = True)
    file.line(h, path = "/etc/hosts", line = ip(p, "nc-servers", "servers") + " nc-servers.lab", match = " nc-servers\\.lab$", _become = True)
    file.directory(h, path = "/etc/lab", mode = "0755", _become = True)
    file.directory(h, path = "/etc/lab/pki", mode = "0755", _become = True)
    pki = [file.copy(h, src = ".state/pki/" + f, dest = "/etc/lab/pki/" + f, mode = "0644", _become = True).changed
           for f in p.pems.split(" ") if f]

    # web: nginx
    www = "/var/www/lab"
    for d in [www, www + "/secure"]:
        file.directory(h, path = d, mode = "0755", _become = True)
    cmd.ensure(h, src = "templates/filler.sh", args = [www + "/big.bin", "262144"], _become = True)
    cmd.ensure(h, src = "templates/filler.sh", args = [www + "/huge.bin", "2097152"], _become = True)  # over the 1 MiB bundle limit
    file.copy(h, src = "templates/bundle.yaml", dest = www + "/bundle.yaml", mode = "0644", _become = True)
    file.copy(h, src = "templates/bundle.yaml", dest = www + "/secure/bundle.yaml", mode = "0644", _become = True)
    file.copy(h, src = "templates/bundle.json", dest = www + "/bundle.json", mode = "0644", _become = True)
    file.content(h, path = www + "/ok", data = "ok\n", mode = "0644", _become = True)
    nginx = [
        file.absent(h, path = "/etc/nginx/sites-enabled/default", _become = True).changed,
        file.copy(h, src = "servers/nginx-lab.conf", dest = "/etc/nginx/conf.d/lab.conf", mode = "0644", _become = True).changed,
    ]
    cmd.query(h, script = "nginx -t 2>&1", _become = True)
    started(h, "nginx", any(nginx + pki))

    # the small servers: 9001 accepts and closes; 9201 accepts and never
    # answers; 9301 speaks, but not SSH; 9101 listens on UDP; 9002 and 9102
    # have nothing; DTLS 1.2 on 4433, our own server
    small = [
        ("tcp-open", "tcp accepts", "/usr/bin/socat 'TCP6-LISTEN:9001,fork,reuseaddr,ipv6-v6only=0' SYSTEM:true"),
        ("tcp-silent", "tcp accepts and says nothing", "/usr/bin/socat 'TCP6-LISTEN:9201,fork,reuseaddr,ipv6-v6only=0' 'SYSTEM:sleep\\ 60'"),
        ("tcp-hello", "tcp that is not ssh", "/usr/bin/socat 'TCP6-LISTEN:9301,fork,reuseaddr,ipv6-v6only=0' 'SYSTEM:echo\\ hello'"),
        ("udp-sink", "udp listens", "/usr/bin/socat -u 'UDP6-RECV:9101,reuseaddr,ipv6-v6only=0' /dev/null"),
    ]
    for name, description, exec in small:
        started(h, "lab-" + name, unit(h, "lab-" + name, description, exec))
    dtlsd = file.copy(h, src = ".state/dtlsd", dest = "/usr/local/bin/dtlsd", mode = "0755", _become = True).changed
    dtls = unit(h, "lab-dtls", "dtls server", "/usr/local/bin/dtlsd -addr :4433 -cert /etc/lab/pki/server.pem -key /etc/lab/pki/server-key.pem")
    started(h, "lab-dtls", dtlsd or dtls or any(pki))

    # many concurrent SSH checks must not hit the default MaxStartups
    if file.copy(h, src = "templates/sshd-lab.conf", dest = "/etc/ssh/sshd_config.d/90-lab.conf", mode = "0644", _become = True).changed:
        service.restart(h, name = "ssh", _become = True)

    # Redis (6379 plain, 6380 TLS) with a bundle
    redis = file.copy(h, src = "servers/redis.conf", dest = "/etc/redis/redis.conf", mode = "0640", _become = "redis").changed
    started(h, "redis-server", redis or any(pki))
    cmd.ensure(h, src = "templates/redis-bundle.sh")

    # Consul (8500 HTTP, 8501 HTTPS) with its bundles
    zipped = "consul_%s_linux_amd64.zip" % p.consul_version
    bin = "/opt/consul-" + p.consul_version
    file.directory(h, path = "/var/cache/netcheck-lab", mode = "0755", _become = True)
    file.download(h, url = "https://releases.hashicorp.com/consul/%s/%s" % (p.consul_version, zipped), sha256 = p.consul_sha256,
                  dest = "/var/cache/netcheck-lab/" + zipped, mode = "0644", _become = True)
    file.directory(h, path = bin, mode = "0755", _become = True)
    file.unpack(h, host_src = "/var/cache/netcheck-lab/" + zipped, dest = bin, creates = bin + "/consul", _become = True)
    consul = [file.link(h, path = "/usr/local/bin/consul", target = bin + "/consul", _become = True).changed]
    user.user(h, name = "consul", system = True, home = "/var/lib/consul", shell = "/usr/sbin/nologin", create_home = False, _become = True)
    file.directory(h, path = "/etc/consul.d", mode = "0755", _become = True)
    file.directory(h, path = "/var/lib/consul", owner = "consul", group = "consul", mode = "0755", _become = True)
    consul.append(file.copy(h, src = "servers/consul.hcl", dest = "/etc/consul.d/lab.hcl", mode = "0644", _become = True).changed)
    consul.append(unit(h, "consul", "Consul", "/usr/local/bin/consul agent -config-dir=/etc/consul.d", user = "consul"))
    started(h, "consul", any(consul + pki))
    cmd.ensure(h, src = "templates/consul-bundles.sh", args = [ip(p, "nc-servers", "servers")])

    # Kerberos: a KDC, and SPNEGO on Apache (8081)
    apache = [file.copy(h, src = "servers/krb5.conf", dest = "/etc/krb5.conf", mode = "0644", _become = True).changed]
    cmd.ensure(h, src = "templates/krb5.sh", _become = True,
               secret_env = {"MASTER_PW": secret("file:.state/secret-krb-master"), "USER_PW": secret("file:.state/secret-krb-user")})
    # the site without its Listen: ports.conf has it
    site = "\n".join([l for l in local.read(src = "servers/apache-lab.conf").out.content.split("\n") if l != "Listen 8081"])
    apache.append(file.content(h, path = "/etc/apache2/sites-available/lab.conf", data = site, mode = "0644", _become = True).changed)
    apache.append(cmd.ensure(h, src = "templates/apache.sh", _become = True).changed)
    cmd.query(h, script = "apache2ctl -t 2>&1", _become = True)
    started(h, "apache2", any(apache))

def client(p, lp):
    """nc-client through LXD: no sudo, no redirects, the route to the
    servers through nc-fw, the servers' names, the lab CA, Kerberos and the
    password of the user probe."""
    c = "nc-client"
    sh = lambda script: ["sh", "-c", script]
    if lxd.exec_query(lp, instance = c, argv = sh("command -v sudo")).out.rc == 0:
        r = lxd.exec(lp, instance = c, argv = sh("SUDO_FORCE_REMOVE=yes DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=600 purge -y sudo >/dev/null 2>&1; ! command -v sudo")).out
        if r.rc != 0:
            fail("nc-client still has sudo")
    if lxd.file_put(lp, instance = c, path = "/etc/sysctl.d/91-lab-redirects.conf", data = local.read(src = "templates/sysctl-hosts.conf").out.content).changed:
        lxd.exec(lp, instance = c, argv = sh("sysctl --system >/dev/null && ip route flush cache"))
    netplan = render("templates/netplan-routes.yaml", dest = p.subnet_servers + ".0/24", via = ip(p, "nc-fw", "client"),
                     dest6 = "fd42:77:77:2::/64", via6 = ip6(p, "nc-fw", "client"))
    if lxd.file_put(lp, instance = c, path = "/etc/netplan/61-lab-routes.yaml", data = netplan, mode = "0600").changed:
        lxd.exec(lp, instance = c, argv = sh("netplan apply 2>/dev/null"))
    for address, name in [(ip(p, "nc-servers", "servers"), "nc-servers.lab"), (p.subnet_servers + ".20", "denied.lab")]:
        line = "%s %s" % (address, name)
        if lxd.exec_query(lp, instance = c, argv = ["grep", "-qx", line, "/etc/hosts"]).out.rc != 0:
            lxd.exec(lp, instance = c, argv = sh("sed -i '/ %s$/d' /etc/hosts && echo '%s' >>/etc/hosts" % (name.replace(".", "\\."), line)))
    # trust: the lab CA only; the system roots stay as they are
    if lxd.file_put(lp, instance = c, path = "/usr/local/share/ca-certificates/lab-ca.crt", data = local.read(src = ".state/pki/lab-ca.pem").out.content).changed:
        lxd.exec(lp, instance = c, argv = ["update-ca-certificates"])
    lxd.file_put(lp, instance = c, path = "/etc/krb5.conf", data = local.read(src = "servers/krb5.conf").out.content)
    if lxd.exec_query(lp, instance = c, argv = ["dpkg", "-s", "krb5-user"]).out.rc != 0:
        r = lxd.exec(lp, instance = c, argv = sh("DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=600 install -y -qq krb5-user >/dev/null")).out
        if r.rc != 0:
            fail("nc-client: cannot install krb5-user: %s" % r.stderr)
    uid = int(lxd.exec_query(lp, instance = c, argv = ["id", "-u", "probe"]).out.stdout.strip())
    gid = int(lxd.exec_query(lp, instance = c, argv = ["id", "-g", "probe"]).out.stdout.strip())
    lxd.file_put(lp, instance = c, path = "/home/probe/.krb5pw", secret_data = secret("file:.state/secret-krb-user"), mode = "0600", uid = uid, gid = gid)
