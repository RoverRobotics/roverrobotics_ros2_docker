#!/usr/bin/env bash
# Boots the robot image with run_container.sh and checks it. CI only: it starts a container
# whose init is systemd, which is not something to run on a desktop you are using.
set -u
NAME=rover-ros2
FAILED=0
# shellcheck source=/dev/null
source "$HOME/.config/roverrobotics/docker.env"
check()     { local what="$1"; shift; if "$@" >/dev/null 2>&1; then echo "PASS: $what"; else echo "FAIL: $what"; FAILED=1; fi; }
check_not() { local what="$1"; shift; if "$@" >/dev/null 2>&1; then echo "FAIL: $what"; FAILED=1; else echo "PASS: $what"; fi; }
in_c()      { docker exec "$NAME" "$@"; }
running()   { [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null)" = true ]; }

ROVER_KEEP_CONTAINER=1 ./run_container.sh > /tmp/container.log 2>&1 &
state=none
for _ in $(seq 90); do
    if running; then
        state=$(in_c systemctl is-system-running 2>/dev/null)
        case "$state" in running|degraded) break ;; esac
    fi
    sleep 2
done
sleep 20
state=$(in_c systemctl is-system-running 2>/dev/null)

echo "system state: $state"
if ! running; then
    echo "FAIL: the container is not running"
    echo "--- docker ps -a"; docker ps -a
    echo "--- container output"; docker logs "$NAME" 2>&1 | tail -40
    echo "--- run_container.sh output"; tail -20 /tmp/container.log
    exit 1
fi

# services that wait for or poll robot hardware keep jobs queued in CI (no robot attached), and
# the boot bookkeeping waits behind them; anything else still pending is a fault
HW_UNITS='roverrobotics.service|can.service|rover-bno055.service|rover-ublox.service|rover-realsense.service'
HW_UNITS+='|can-watchdog.service|imu-watchdog.service|gps-watchdog.service|realsense-watchdog.service'
HW_UNITS+='|systemd-update-utmp-runlevel.service'
echo "--- pending jobs"; in_c systemctl list-jobs --no-legend || true
other_jobs=$(in_c systemctl list-jobs --no-legend 2>/dev/null | awk '{print $2}' | grep -vE "^($HW_UNITS)$" | grep -vE '\.target$')
check "systemd is up in the container (state: $state)" \
    bash -c "[ '$state' = running ] || [ '$state' = degraded ] || { [ '$state' = starting ] && [ -z '$other_jobs' ]; }"
in_c systemctl --failed --no-legend || true

# the units for the options the image was built with (setup.sh drops GPS on Humble)
UNITS="roverrobotics.service"
[ "${CAN:-}" = true ] && UNITS="$UNITS can.service can-watchdog.timer"
[ "${IMU:-}" = true ] && UNITS="$UNITS rover-bno055.service imu-watchdog.timer"
[ "${GPS:-}" = true ] && UNITS="$UNITS rover-ublox.service gps-watchdog.timer"
[ "${RS_SERVICE:-}" = true ] && UNITS="$UNITS rover-realsense.service"
for u in $UNITS; do
    check "$u enabled" in_c systemctl is-enabled --quiet "$u"
done
check "roverrobotics.service is running or restarting" \
    bash -c "docker exec $NAME systemctl is-active roverrobotics.service | grep -qE 'active|activating'"
check "the driver launch started" \
    bash -c "docker exec $NAME journalctl -u roverrobotics.service --no-pager | grep -q roverrobotics_driver"
[ "${CAN:-}" = true ] && check "timers run (can-watchdog)" in_c systemctl is-active --quiet can-watchdog.timer

# isolation from the host
check "systemd-logind is masked" bash -c "[ \"\$(docker exec $NAME systemctl is-enabled systemd-logind.service)\" = masked ]"
check "getty is masked" bash -c "[ \"\$(docker exec $NAME systemctl is-enabled getty.target)\" = masked ]"
check "own cgroup namespace" bash -c "[ \"\$(docker exec $NAME readlink /proc/1/ns/cgroup)\" != \"\$(readlink /proc/self/ns/cgroup)\" ]"
check "time zone follows the host" bash -c "[ \"\$(docker exec $NAME md5sum /etc/localtime | cut -d\" \" -f1)\" = \"\$(md5sum /etc/localtime | cut -d\" \" -f1)\" ]"
check "/dev/console is /dev/null" bash -c "[ \"\$(docker exec $NAME stat -c %t:%T /dev/console)\" = 1:3 ]"
check "a device the robot uses can be opened (/dev/null control)" in_c sh -c 'exec 3</dev/null'
ACC=/home/rover/rover_workspace/install/roverrobotics_driver/share/roverrobotics_driver/config/accessories.yaml
check "sensor switches come from the host file" bash -c "[ \"\$(docker exec $NAME md5sum $ACC | cut -d\" \" -f1)\" = \"\$(md5sum \$HOME/.config/roverrobotics/accessories.$DISTRO.yaml | cut -d\" \" -f1)\" ]"
check "sensor switches are read-only in the container" bash -c "! docker exec $NAME sh -c 'echo >> $ACC'"
check_not "cannot open a host terminal (/dev/tty1)" in_c sh -c 'exec 3</dev/tty1'
check_not "cannot open a host serial console (/dev/ttyS0)" in_c sh -c 'exec 3</dev/ttyS0'
check "own terminals (/dev/pts)" bash -c "[ \"\$(docker exec $NAME stat -c %d /dev/pts)\" != \"\$(stat -c %d /dev/pts)\" ]"
check "Cyclone DDS, when used, lists a real network port" in_c sh -c '[ ! -f /etc/cyclonedds/rover.xml ] || grep NetworkInterface /etc/cyclonedds/rover.xml | grep -qv "\"lo\""'
check_not "cannot change a host kernel setting" in_c sh -c 'echo 1 > /proc/sys/net/ipv4/ip_forward'

# 'ros2' commands leave a daemon that ignores the stop signal
docker exec -u rover "$NAME" bash -c "source /opt/ros/$DISTRO/setup.bash; timeout 30 ros2 topic list" >/dev/null 2>&1

echo "--- driver log (last 15 lines)"
in_c journalctl -u roverrobotics.service --no-pager -n 15 || true
docker stop -t 20 "$NAME" >/dev/null 2>&1
check "the container stops in order (exit code $(docker inspect -f '{{.State.ExitCode}}' "$NAME"))" \
    bash -c "[ \"\$(docker inspect -f '{{.State.ExitCode}}' $NAME)\" != 137 ]"
docker rm -f "$NAME" >/dev/null 2>&1
echo
if [ "$FAILED" -eq 0 ]; then echo "ALL CHECKS PASSED"; else echo "SOME CHECKS FAILED"; fi
exit $FAILED
