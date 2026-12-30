#!/usr/bin/env bash
# Isolated SSHFS loopback on a disposable hosted Linux runner.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux ]]
work="$(mktemp -d)"
trap 'mountpoint -q "$work/mount" && fusermount3 -u "$work/mount"; if [[ -f "$work/pid" ]]; then sudo kill "$(cat "$work/pid")"; fi; if ! mountpoint -q "$work/mount"; then rm -rf "$work"; fi' EXIT
mkdir "$work"/{mount,first,second}
ssh-keygen -q -t ed25519 -N '' -f "$work/client"
ssh-keygen -q -t ed25519 -N '' -f "$work/host"
printf '[127.0.0.1]:32222 %s\n' "$(cat "$work/host.pub")" > "$work/known_hosts"
sudo mkdir -p /run/sshd
sudo /usr/sbin/sshd -f /dev/null -h "$work/host" -p 32222 \
    -o UsePAM=yes -o ListenAddress=127.0.0.1 -o "PidFile=$work/pid" -o "AllowUsers=$(id -un)" \
    -o "AuthorizedKeysFile=$work/client.pub" -o AuthenticationMethods=publickey \
    -o DisableForwarding=yes -o "Subsystem=sftp internal-sftp" -o "ForceCommand=internal-sftp -R"
for target in first second; do
    sshfs -p 32222 -o "ro,IdentityFile=$work/client,UserKnownHostsFile=$work/known_hosts,StrictHostKeyChecking=yes" \
        "127.0.0.1:$work/$target" "$work/mount"
    if [[ $target == second ]]; then
        python scripts/qualify-space-worker.py "$1" detached "$work/location"
    fi
    python scripts/qualify-space-worker.py "$1" connected "$work/$target" "$work/mount" "$work/location"
    fusermount3 -u "$work/mount"
    python scripts/qualify-space-worker.py "$1" detached "$work/location"
done
