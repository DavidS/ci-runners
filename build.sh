#!/bin/bash
# Build the golden runner image. Re-run to refresh the runner, OS packages, Atlas and Go caches
# (GitHub rejects runners that fall more than ~30 days behind).
set -euo pipefail
here=$(dirname "$(readlink -f "$0")")
data=~/.local/share/ci-runners
repo=DavidS/TubeFlow
mkdir -p "$data/dl" && cd "$data"
exec 9>build.lock
flock -n 9 || { echo "another build is running" >&2; exit 1; }

mirror=https://cloud.debian.org/images/cloud/trixie/latest
img=debian-13-generic-amd64.qcow2
curl -fsSL --retry 5 --retry-all-errors -o dl/SHA512SUMS "$mirror/SHA512SUMS"
(cd dl && { grep " $img\$" SHA512SUMS | sha512sum -c --status 2>/dev/null; }) || curl -fSL -o "dl/$img" "$mirror/$img"
(cd dl && grep " $img\$" SHA512SUMS | sha512sum -c -)

read -r url sha < <(gh api repos/actions/runner/releases/latest --jq \
  '.assets[] | select(.name|test("^actions-runner-linux-x64-[0-9.]+tar.gz$")) | .browser_download_url + " " + (.digest|ltrimstr("sha256:"))')

seed=$(mktemp -d)
trap 'rm -rf "$seed" seed.iso golden.tmp.qcow2' EXIT
echo "instance-id: golden-$(date +%s)" > "$seed/meta-data"
# Source of main, used only to warm the Go caches. Trusted input. Fetched with
# gh's token: an SSH agent is not available (or would prompt) under a timer.
gh api "repos/$repo/tarball/main" > "$seed/repo.tar.gz"
cp "$here/warm.sh" "$seed/"
cat > "$seed/user-data" <<CLOUD
#cloud-config
users:
  - name: runner
    shell: /bin/bash
    sudo: ALL=(ALL) NOPASSWD:ALL
package_update: true
packages: [docker.io, docker-cli, git, make, gcc, libc6-dev, curl, jq, unzip, zstd, openssh-client, chromium]
write_files:
  - path: /etc/systemd/system/gha-job.service
    content: |
      [Unit]
      Description=Run one GitHub Actions job, then power off
      After=network-online.target docker.service
      Wants=network-online.target
      [Service]
      ExecStartPre=+-/sbin/modprobe qemu_fw_cfg
      ExecStart=/bin/bash -c 'f=/sys/firmware/qemu_fw_cfg/by_name/opt/jit/raw; sudo test -e \$f || exit 0; cd /home/runner/actions && ./run.sh --jitconfig "\$(sudo cat \$f)"; sudo poweroff'
      User=runner
      [Install]
      WantedBy=multi-user.target
runcmd:
  - set -e
  - usermod -aG docker runner
  - chown runner /usr/local/bin
  - install -d -o runner -g runner /home/runner/actions
  - curl -fsSL -o /tmp/runner.tgz '$url'
  - echo '$sha  /tmp/runner.tgz' | sha256sum -c -
  - tar -xzf /tmp/runner.tgz -C /home/runner/actions
  - chown -R runner:runner /home/runner/actions
  - /home/runner/actions/bin/installdependencies.sh
  - docker pull postgres:19-alpine
  - systemctl enable gha-job.service
  - mount -o ro /dev/disk/by-label/cidata /mnt
  - sudo -iu runner bash /mnt/warm.sh /mnt/repo.tar.gz
  - umount /mnt
  - apt-get clean
  - touch /etc/cloud/cloud-init.disabled
  - echo GOLDEN-OK > /dev/ttyS0
power_state: {mode: poweroff}
CLOUD
genisoimage -quiet -output seed.iso -volid cidata -joliet -rock "$seed/user-data" "$seed/meta-data" "$seed/warm.sh" "$seed/repo.tar.gz"

cp "dl/$img" golden.tmp.qcow2
qemu-img resize -q golden.tmp.qcow2 30G
# Only trusted input runs here, so plain user-mode networking is fine.
timeout 40m qemu-system-x86_64 -enable-kvm -cpu host -smp 8 -m 4G -display none \
  -drive file=golden.tmp.qcow2,if=virtio,discard=unmap -drive file=seed.iso,format=raw,if=virtio,readonly=on \
  -nic user,model=virtio -serial file:build.log
grep -q GOLDEN-OK build.log || { echo "provisioning failed, see $data/build.log" >&2; exit 1; }
grep -ao 'warm: FAILED.*' build.log >&2 || true
mv golden.tmp.qcow2 golden.qcow2
echo "built $data/golden.qcow2"

# The old image is already unlinked; its space is freed once the last VM using it
# exits. Recycle idle runners so that happens now. GitHub refuses to delete a
# busy runner, so this cannot kill a job; busy VMs recycle when their job ends.
gh api "repos/$repo/actions/runners" \
  --jq '.runners[] | select(.status == "online" and (.busy | not)) | "\(.id) \(.name)"' |
while read -r id name; do
  [[ $name =~ ^zion-([0-9]+)- ]] || continue
  n=${BASH_REMATCH[1]}
  if gh api -X DELETE "repos/$repo/actions/runners/$id" >/dev/null 2>&1; then
    systemctl --user restart "gha-vm@$n"
  fi
done
