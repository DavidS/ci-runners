#!/bin/bash
# Boot a throwaway VM, run exactly one job in it, delete it. systemd restarts us.
# The guest only ever sees a single-use runner config, never the gh token.
set -euo pipefail
n=$1
data=~/.local/share/ci-runners
repo=DavidS/TubeFlow
# --no-map-gw keeps job code away from the host's loopback services.
command -v passt >/dev/null || { echo "passt is required: sudo apt install passt" >&2; exit 1; }

disk=$data/job-$n.qcow2 jit=$data/job-$n.jit
trap 'rm -f "$disk" "$jit"' EXIT
(umask 077; gh api -X POST "repos/$repo/actions/runners/generate-jitconfig" \
  -f name="zion-$n-$(date +%s)" -F runner_group_id=1 -f 'labels[]=self-hosted' -f 'labels[]=tubeflow-vm' \
  --jq .encoded_jit_config | tr -d '\n' > "$jit")
# ponytail: a VM idle across a golden rebuild keeps the old image until restarted.
qemu-img create -q -f qcow2 -b "$data/golden.qcow2" -F qcow2 "$disk"
qemu-system-x86_64 -enable-kvm -cpu host -smp 6 -m 4G -display none \
  -drive file="$disk",if=virtio,discard=unmap -fw_cfg name=opt/jit,file="$jit" \
  -netdev '{"type":"passt","id":"n0","param":[{"str":"--no-map-gw"}]}' -device virtio-net-pci,netdev=n0 \
  -serial file:"$data/job-$n.log"
