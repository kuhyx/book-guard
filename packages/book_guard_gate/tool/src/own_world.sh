#!/bin/bash
# own_world.sh OWN REAL PROGRAM...: runs PROGRAM where the home REAL is read only
# and where the key of the lock apps is that of the folder OWN; none there, none here.
# It becomes the program, so a signal to this process reaches it.
set -euo pipefail
own="$1" real="$2"
shift 2
mount --rbind "$real" "$real"
mount -o remount,ro,bind "$real"
if [[ -e "$own/hmac.key" ]]; then
    mount --bind "$own/hmac.key" /etc/workout-locker/hmac.key
else
    mount -t tmpfs none /etc/workout-locker
fi
exec "$@"
