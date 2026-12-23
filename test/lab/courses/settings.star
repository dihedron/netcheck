"""The settings of the lab's courses, as lab.env has them (lab.sh passes them
as parameters), and what the courses share (.specs/netcheck-lab-courses.md)."""

load("@op//lxd", "lxd")

OWNER = "user.netcheck-lab"
VMS = ["nc-fw", "nc-servers", "nc-client"]

def lab_params(**more):
    """The parameters of the lab's courses: lab.sh passes those of lab.env."""
    return params(
        project = param.string(default = "netcheck-lab"),
        pool = param.string(default = "netcheck-lab"),
        pool_driver = param.string(default = "dir"),
        storage = param.string(default = ""),  # the pool's directory; empty: where LXD keeps its own
        image = param.string(default = "ubuntu:24.04"),
        net_client = param.string(default = "nclab"),
        net_servers = param.string(default = "ncsrv"),
        subnet_client = param.string(default = "10.77.0"),
        subnet_servers = param.string(default = "10.78.0"),
        host_client = param.int(default = 10),
        host_servers = param.int(default = 10),
        host_fw = param.int(default = 2),
        client_cpus = param.string(default = "4"),
        client_memory = param.string(default = "4GiB"),
        servers_cpus = param.string(default = "2"),
        servers_memory = param.string(default = "2GiB"),
        fw_cpus = param.string(default = "1"),
        fw_memory = param.string(default = "512MiB"),
        **more
    )

def ip(p, vm, net):
    """A VM's IPv4 address on a network (client or servers)."""
    host = {"nc-client": p.host_client, "nc-servers": p.host_servers, "nc-fw": p.host_fw}[vm]
    return "%s.%d" % (p.subnet_client if net == "client" else p.subnet_servers, host)

def ip6(p, vm, net):
    host = {"nc-client": p.host_client, "nc-servers": p.host_servers, "nc-fw": p.host_fw}[vm]
    return "fd42:77:77:%d::%d" % (1 if net == "client" else 2, host)

def outer(p):
    """The host's LXD, in the lab's project."""
    return lxd.connect(project = p.project, owner = OWNER)

def vm_host(lp, p, vm, net):
    """nc-fw or nc-servers, by SSH as deploy, on the host's bridge of net."""
    key = lxd.file_get(lp, instance = vm, path = "/etc/ssh/ssh_host_ed25519_key.pub").out.content
    return host(vm, address = ip(p, vm, net), user = "deploy", become = "sudo", host_key = key)

def cloud_init_done(lx, name):
    """Waits for cloud-init in an instance; 2 is done, with warnings."""
    r = lxd.exec_query(lx, instance = name, argv = ["cloud-init", "status", "--wait"]).out
    if r.rc not in (0, 2):
        fail("%s: cloud-init status --wait exited %d: %s (lab.sh ssh %s)" % (name, r.rc, r.stdout.strip(), name))

def running(lx, name):
    return json.decode(lxd.info(lx, kind = "instance", name = name).out.json).get("status") == "Running"
