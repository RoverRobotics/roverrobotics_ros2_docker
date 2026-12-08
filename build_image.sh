#!/usr/bin/env bash
# Builds the robot image from the settings ./setup.sh saved.
set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETTINGS="${ROVER_SETTINGS:-$HOME/.config/roverrobotics/docker.env}"
[ -f "$SETTINGS" ] || { echo "No settings in $SETTINGS. Run ./setup.sh first." >&2; exit 1; }
# shellcheck source=/dev/null
source "$SETTINGS"

IMAGE="roverrobotics:$DISTRO"
DRIVER_COMMIT=$(git ls-remote https://github.com/RoverRobotics/roverrobotics_ros2.git "refs/heads/$DISTRO" | cut -c1-12)
INSTALLER_COMMIT=$(git ls-remote "${INSTALLER_REPO:-https://github.com/RoverRobotics/rover_install_scripts_ros2.git}" "$INSTALLER_REF" | head -n1 | cut -c1-12)

mkdir -p "$SCRIPT_DIR/host"
rm -f "$SCRIPT_DIR/host/nv_tegra_release"
if [ -f /etc/nv_tegra_release ]; then cp /etc/nv_tegra_release "$SCRIPT_DIR/host/"; fi

echo "Building $IMAGE (driver $DISTRO @ ${DRIVER_COMMIT:-unknown}, installer $INSTALLER_REF)"
# host network: the installer lists the computer's network ports for Cyclone DDS
docker build --network=host -t "$IMAGE" \
    --build-arg ROS_DISTRO="$DISTRO" \
    --build-arg USER_UID="$(id -u)" \
    --build-arg USER_GID="$(id -g "$(id -un)")" \
    --build-arg INSTALLER_REF="$INSTALLER_REF" \
    --build-arg INSTALLER_COMMIT="${INSTALLER_COMMIT:-unknown}" \
    ${INSTALLER_REPO:+--build-arg INSTALLER_REPO="$INSTALLER_REPO"} \
    --build-arg ROVER_OPTIONS="$ROVER_OPTIONS" \
    --build-arg DRIVER_COMMIT="${DRIVER_COMMIT:-unknown}" \
    "$SCRIPT_DIR"
echo "Built $IMAGE"
