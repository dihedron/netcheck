"""Destroys the lab: the VMs, the project, the networks and the pool. The
confirmation is a parameter, the name of the project (-p destroy=netcheck-lab);
the owner key keeps the plugin from removing what the lab did not make."""

load("@op//lxd", "lxd")
load("//courses/settings.star", "OWNER", "VMS", "lab_params", "outer")

PARAMS = lab_params(destroy = param.string())

def main(ctx):
    p = ctx.params
    if p.destroy != p.project:
        fail("destroy = %r: give the name of the project, %r, to destroy the lab" % (p.destroy, p.project))
    lp = outer(p)
    join([spawn(lambda n: lxd.instance(lp, name = n, type = "virtual-machine", state = "absent"), n) for n in VMS])
    lx = lxd.connect(owner = OWNER)
    lxd.project(lx, name = p.project, state = "absent")
    lxd.network(lx, name = p.net_client, state = "absent")
    lxd.network(lx, name = p.net_servers, state = "absent")
    lxd.storage_pool(lx, name = p.pool, state = "absent")
