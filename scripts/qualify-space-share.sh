#!/usr/bin/env bash
# Isolated SSHFS loopback on a disposable hosted Linux runner.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux ]]
# Keep the authorized key under the runner's home. sshd checks the
# ownership and write permissions of the path back to that directory.
work="$(mktemp -d "$HOME/sd300-share.XXXXXXXX")"
cleanup() {
    status=$?
    if mountpoint -q "$work/mount"; then fusermount3 -u "$work/mount"; fi
    if [[ -s "$work/pid" ]]; then sudo kill "$(cat "$work/pid")"; fi
    if [[ $status -ne 0 && -f "$work/server.log" ]]; then sudo tail -n 40 "$work/server.log"; fi
    if ! mountpoint -q "$work/mount"; then rm -rf "$work"; fi
}
trap cleanup EXIT
mkdir "$work"/{mount,first,second}
ssh-keygen -q -t ed25519 -N '' -f "$work/client"
ssh-keygen -q -t ed25519 -N '' -f "$work/host"
printf '[127.0.0.1]:32222 %s\n' "$(cat "$work/host.pub")" > "$work/known_hosts"
sudo mkdir -p /run/sshd
sudo /usr/sbin/sshd -E "$work/server.log" -o LogLevel=VERBOSE -f /dev/null -h "$work/host" -p 32222 \
    -o UsePAM=yes -o ListenAddress=127.0.0.1 -o "PidFile=$work/pid" -o "AllowUsers=$(id -un)" \
    -o "AuthorizedKeysFile=$work/client.pub" -o AuthenticationMethods=publickey \
    -o DisableForwarding=yes -o "Subsystem=sftp internal-sftp" -o "ForceCommand=internal-sftp -R"
for target in first second; do
    echo "Mounting the $target read-only fixture"
    sshfs -p 32222 -o "ro,BatchMode=yes,IdentitiesOnly=yes,IdentityFile=$work/client,UserKnownHostsFile=$work/known_hosts,StrictHostKeyChecking=yes" \
        "127.0.0.1:$work/$target" "$work/mount"
    if [[ $target == second ]]; then
        python scripts/qualify-space-worker.py "$1" detached "$work/location"
    fi
    python scripts/qualify-space-worker.py "$1" connected "$work/$target" "$work/mount" "$work/location"
    fusermount3 -u "$work/mount"
    python scripts/qualify-space-worker.py "$1" detached "$work/location"
done
