#!/usr/bin/env bash
# Runs the robot container: systemd inside, host network, and only the device types the robot
# uses. Not privileged: the container cannot reach the host's terminals or sessions, and its
# /dev/console is /dev/null. SYS_ADMIN is for remounting its own cgroup subtree for systemd.
set -eo pipefail

SETTINGS="$HOME/.config/roverrobotics/docker.env"
[ -f "$SETTINGS" ] || { echo "No settings in $SETTINGS. Run ./setup.sh first." >&2; exit 1; }
# shellcheck source=/dev/null
source "$SETTINGS"

IMAGE="${IMAGE:-roverrobotics:$DISTRO}"
NAME=rover-ros2
SHARE="$HOME/rover_share"
mkdir -p "$SHARE"

ARGS=()
# character devices by major number: input 13, video 81, ttyACM 166, ttyUSB 188, USB 189,
# DRM 226; hidraw and iio have dynamic majors, read from the running kernel
for major in 13 81 166 188 189 226 \
             "$(awk '$2=="hidraw"{print $1}' /proc/devices)" \
             "$(awk '$2=="iio"{print $1}' /proc/devices)"; do
    [ -n "$major" ] && ARGS+=(--device-cgroup-rule "c $major:* rmw")
done
if docker info 2>/dev/null | grep -qi 'Runtimes:.*nvidia'; then ARGS+=(--runtime nvidia); fi
if [ -n "$DISPLAY" ] && [ -d /tmp/.X11-unix ]; then
    ARGS+=(-e DISPLAY="$DISPLAY" -e QT_X11_NO_MITSHM=1 -v /tmp/.X11-unix:/tmp/.X11-unix)
    if [ -f "$HOME/.Xauthority" ]; then ARGS+=(-v "$HOME/.Xauthority:/home/rover/.Xauthority:ro"); fi
fi

# sensor on/off switches ('active' under each sensor), kept on the host by setup.sh
ACCESSORIES="$HOME/.config/roverrobotics/accessories.$DISTRO.yaml"
if [ -f "$ACCESSORIES" ]; then
    ARGS+=(-v "$ACCESSORIES:/home/rover/rover_workspace/install/roverrobotics_driver/share/roverrobotics_driver/config/accessories.yaml:ro")
fi

RM=(--rm)
if [ "${ROVER_KEEP_CONTAINER:-}" = 1 ]; then RM=(); fi

docker rm -f "$NAME" >/dev/null 2>&1 || true
exec docker run "${RM[@]}" --name "$NAME" \
    --cgroupns=private \
    --cap-add SYS_ADMIN --security-opt apparmor=unconfined \
    --tmpfs /run --tmpfs /run/lock \
    --cap-add NET_ADMIN --cap-add NET_RAW \
    --network=host \
    --ipc=host \
    -v /dev:/dev \
    -v /dev/null:/dev/console \
    -v /run/udev:/run/udev:ro \
    -v /etc/localtime:/etc/localtime:ro \
    -v "$SHARE:/home/rover/share" \
    "${ARGS[@]}" \
    "$IMAGE"
