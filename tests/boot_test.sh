#!/usr/bin/env bash
# Boots the robot image with run_container.sh and checks it. CI only: it starts a container
# whose init is systemd, which is not something to run on a desktop you are using.
set -u
NAME=rover-ros2
FAILED=0
check()     { local what="$1"; shift; if "$@" >/dev/null 2>&1; then echo "PASS: $what"; else echo "FAIL: $what"; FAILED=1; fi; }
check_not() { local what="$1"; shift; if "$@" >/dev/null 2>&1; then echo "FAIL: $what"; FAILED=1; else echo "PASS: $what"; fi; }
in_c()      { docker exec "$NAME" "$@"; }

./run_container.sh > /tmp/container.log 2>&1 &
for _ in $(seq 60); do
    state=$(in_c systemctl is-system-running 2>/dev/null)
    case "$state" in running|degraded) break ;; esac
    sleep 2
done
sleep 20

echo "system state: ${state:-none}"
check "systemd is up in the container" bash -c "[ '$state' = running ] || [ '$state' = degraded ]"
in_c systemctl --failed --no-legend || true

for u in roverrobotics.service can.service can-watchdog.timer rover-bno055.service imu-watchdog.timer \
         rover-ublox.service gps-watchdog.timer; do
    check "$u enabled" in_c systemctl is-enabled --quiet "$u"
done
check "roverrobotics.service is running or restarting" \
    bash -c "docker exec $NAME systemctl is-active roverrobotics.service | grep -qE 'active|activating'"
check "the driver launch started" \
    bash -c "docker exec $NAME journalctl -u roverrobotics.service --no-pager | grep -q roverrobotics_driver"
check "timers run (can-watchdog)" in_c systemctl is-active --quiet can-watchdog.timer

# the container must not reach the host's sessions or kernel settings
check "systemd-logind is masked" bash -c "[ \"\$(docker exec $NAME systemctl is-enabled systemd-logind.service)\" = masked ]"
check "getty is masked" bash -c "[ \"\$(docker exec $NAME systemctl is-enabled getty.target)\" = masked ]"
check_not "cannot write to a host terminal (/dev/tty1)" in_c sh -c 'echo x > /dev/tty1'
check_not "cannot write to the host console (/dev/console)" in_c sh -c 'echo x > /dev/console'
check_not "cannot change a host kernel setting" in_c sh -c 'echo 1 > /proc/sys/net/ipv4/ip_forward'

echo "--- driver log (last 15 lines)"
in_c journalctl -u roverrobotics.service --no-pager -n 15 || true
docker stop "$NAME" >/dev/null 2>&1
echo
if [ "$FAILED" -eq 0 ]; then echo "ALL CHECKS PASSED"; else echo "SOME CHECKS FAILED"; tail -30 /tmp/container.log; fi
exit $FAILED
