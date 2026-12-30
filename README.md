# ci-runners

Ephemeral GitHub Actions runners as QEMU/KVM VMs on a Linux workstation. Each VM
takes one job, powers off and is recreated from a golden Debian image. No
libvirt, no root at run time.

These are the scripts as used for one project (TubeFlow). Adapt before use:

| What | Where |
|---|---|
| Repository the runners register with, runner name and label | `run-job.sh` |
| Repository used to warm caches | `build.sh` (`repo=`) |
| Go toolchain, Atlas and cache warming | `warm.sh` |
| VM size | `run-job.sh` (`-smp`, `-m`) |

## Requirements

`qemu-system-x86`, `qemu-utils`, `passt`, `genisoimage`, `curl`, `git`, access to
`/dev/kvm`, and `gh` logged in with admin rights on the repository.

## Use

Clone to `~/Projects/ci-runners` (the unit file expects that path).

```sh
./build.sh
ln -s ~/Projects/ci-runners/gha-vm@.service ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now gha-vm@1 gha-vm@2
loginctl enable-linger   # keep running while logged out
```

Rebuild weekly, so the runner, OS packages, Go and caches stay current (GitHub
stops sending jobs to outdated runners):

```sh
ln -s ~/Projects/ci-runners/ci-runners-build.{service,timer} ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now ci-runners-build.timer
```

Each build replaces the previous image and recycles idle runners. A failed build
keeps the previous image and raises a desktop notification.

## Isolation

The `gh` token stays on the host; a guest only gets a single-use runner config.
`passt --no-map-gw` blocks the host's loopback services, **not** the rest of your
network or host services listening on other addresses. Only run code you are
prepared to give that access, and do not use this for public repositories that
accept pull requests from strangers.

## License

MIT
