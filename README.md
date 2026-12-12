# openstack-kolla-helper-scripts

Small helper scripts I use to operate an OpenStack cloud deployed with Kolla-Ansible.

## maintmode.sh

Evacuates a compute node before maintenance (e.g. an OS upgrade):

1. Lists orphaned VMs (no host) so you can sort them out first.
2. Disables `nova-compute` on the node so no new VMs are scheduled there.
3. Live-migrates `ACTIVE`/`PAUSED` VMs, cold-migrates `SHUTOFF` VMs (and confirms the resize).
4. Skips everything else and reports it, then lists what's left on the node.

It runs as a **dry run by default** and only prints what it would do.

```bash
source /etc/kolla/admin-openrc.sh
./maintmode.sh compute01            # dry run
DRY_RUN=0 ./maintmode.sh compute01  # for real
```

Output is also written to `/tmp/evacuate_<host>_<timestamp>.log`.

Requirements: `python-openstackclient`, `jq`, admin credentials.

After the maintenance, re-enable the node:

```bash
openstack compute service set --enable compute01 nova-compute
```

Background: [Upgrading Rocky Linux 9 to 10 in place](https://www.roksblog.de/rocky-linux-9-to-10-in-place-upgrade/)

## License

MIT
