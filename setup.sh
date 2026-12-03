#!/usr/bin/env bash
# Rover Robotics ROS 2 in Docker: host setup.
# The image runs rover_install_scripts_ros2 (setup_rover.sh) at a pinned release; this script
# prepares the host (udev rules, groups, Jetson kernel modules), builds the image and
# installs the service that starts the container at boot.

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETTINGS_DIR="$HOME/.config/roverrobotics"
SETTINGS="$SETTINGS_DIR/docker.env"
INSTALLER_REPO=${INSTALLER_REPO:-https://github.com/RoverRobotics/rover_install_scripts_ros2.git}
DEFAULT_INSTALLER_REF=v1.0.1
INSTALLER_DIR="$SCRIPT_DIR/.installer"
SERVICE=rover-docker.service
OLD_SERVICE=rover_jazzy_docker.service
IMAGE_ACCESSORIES=/home/rover/rover_workspace/install/roverrobotics_driver/share/roverrobotics_driver/config/accessories.yaml

red()    { echo -e "\e[31m$*\e[0m"; }
green()  { echo -e "\e[32m$*\e[0m"; }
yellow() { echo -e "\e[33m$*\e[0m"; }
bold()   { echo -e "\e[1m$*\e[0m"; }

usage() {
    cat <<EOF
Usage: ./setup.sh [options]

With no options, asks for each setting. Settings are saved in $SETTINGS.

Robot:
  -d, --distro humble|jazzy   ROS 2 in the container (default: jazzy)
  -r, --robot NAME            pro, zero, mini_2wd, mini, miti, miti_65, max, mega
  -w, --max-wheel 13|15       MAX wheel size
  -g, --gamepad ps4|ps5       controller (default: ps5)
Options passed to setup_rover.sh in the image:
      --with-imu              BNO055 IMU and its service
      --with-lidar            RPLidar S2
      --with-gps              u-blox GPS and its service
      --with-realsense        Intel RealSense SDK and ROS wrapper
      --with-rs-service       start the camera at boot (implies --with-realsense)
      --no-can                skip CAN on a CAN robot
      --rmw cyclone|fastdds|zenoh
      --domain-id N           ROS_DOMAIN_ID (default: 42)
Host:
      --no-udev               do not install the udev rules on the host
      --no-autostart          do not start the container at boot
      --installer-ref REF     rover_install_scripts_ros2 tag or branch (default: $DEFAULT_INSTALLER_REF)
Actions:
      --update                rebuild with the saved settings and the latest driver, then restart
  -y, --yes                   no questions; --robot is required unless --update
  -h, --help
EOF
}

ask_yes_no() {   # ask_yes_no "question" yes|no
    local def="$2" yn
    if [ "$ASSUME_YES" = true ]; then [ "$def" = yes ]; return; fi
    while true; do
        if [ "$def" = yes ]; then read -r -p "$1 [Y/n]: " yn; yn=${yn:-y}
        else read -r -p "$1 [y/N]: " yn; yn=${yn:-n}; fi
        case "$yn" in [Yy]*) return 0 ;; [Nn]*) return 1 ;; esac
    done
}

ask_choice() {   # ask_choice "question" default choice...
    local q="$1" def="$2" ans; shift 2
    while true; do
        read -r -p "$q [$(IFS=/; echo "$*")] (default $def): " ans
        ans=${ans:-$def}
        for c in "$@"; do [ "$ans" = "$c" ] && { echo "$ans"; return; }; done
    done
}

# ---- arguments ---------------------------------------------------------------------------------
ASSUME_YES=false
UPDATE=false
DISTRO="" ROBOT="" MAX_WHEEL="" GAMEPAD="" RMW="" DOMAIN=""
IMU="" LIDAR="" GPS="" REALSENSE="" RS_SERVICE="" CAN=""
UDEV=true AUTOSTART="" INSTALLER_REF=""

while [ $# -gt 0 ]; do
    case "$1" in
        -d|--distro)      DISTRO="$2"; shift 2 ;;
        -r|--robot)       ROBOT="$2"; shift 2 ;;
        -w|--max-wheel)   MAX_WHEEL="$2"; shift 2 ;;
        -g|--gamepad)     GAMEPAD="$2"; shift 2 ;;
        --with-imu)       IMU=true; shift ;;
        --with-lidar)     LIDAR=true; shift ;;
        --with-gps)       GPS=true; shift ;;
        --with-realsense) REALSENSE=true; shift ;;
        --with-rs-service) REALSENSE=true; RS_SERVICE=true; shift ;;
        --no-can)         CAN=false; shift ;;
        --rmw)            RMW="$2"; shift 2 ;;
        --domain-id)      DOMAIN="$2"; shift 2 ;;
        --no-udev)        UDEV=false; shift ;;
        --no-autostart)   AUTOSTART=false; shift ;;
        --installer-ref)  INSTALLER_REF="$2"; shift 2 ;;
        --update)         UPDATE=true; ASSUME_YES=true; shift ;;
        -y|--yes)         ASSUME_YES=true; shift ;;
        -h|--help)        usage; exit 0 ;;
        *) red "Unknown option: $1"; usage; exit 1 ;;
    esac
done

if [ "$UPDATE" = true ]; then
    [ -f "$SETTINGS" ] || { red "No saved settings in $SETTINGS. Run ./setup.sh first."; exit 1; }
    # the saved installer release is not reused: an update takes the one this repository is
    # tested with, unless --installer-ref names another
    requested_ref="$INSTALLER_REF"
    # shellcheck source=/dev/null
    source "$SETTINGS"
    INSTALLER_REF="$requested_ref"
fi

# ---- checks ------------------------------------------------------------------------------------
command -v docker >/dev/null || { red "Docker is not installed. See README.md, step 1."; exit 1; }
if ! docker info >/dev/null 2>&1; then
    red "Cannot talk to Docker as $USER. Add yourself to the docker group and log in again:"
    red "    sudo usermod -aG docker $USER"
    exit 1
fi

IS_JETSON=false
[ -f /etc/nv_tegra_release ] && IS_JETSON=true

# ---- questions ---------------------------------------------------------------------------------
if [ "$UPDATE" != true ]; then
    if [ "$ASSUME_YES" = true ]; then
        [ -n "$ROBOT" ] || { red "--robot is required with -y"; exit 1; }
        DISTRO=${DISTRO:-jazzy}; GAMEPAD=${GAMEPAD:-ps5}
    else
        bold "Rover Robotics ROS 2 in Docker: host setup"
        echo
        [ -n "$DISTRO" ]  || DISTRO=$(ask_choice "ROS 2 in the container" jazzy humble jazzy)
        [ -n "$ROBOT" ]   || ROBOT=$(ask_choice "Robot" mini pro zero mini_2wd mini miti miti_65 max mega)
        if [ "$ROBOT" = max ] && [ -z "$MAX_WHEEL" ]; then MAX_WHEEL=$(ask_choice "MAX wheel size (inches)" 13 13 15); fi
        [ -n "$GAMEPAD" ] || GAMEPAD=$(ask_choice "Controller" ps5 ps4 ps5)
        [ -n "$IMU" ]     || { ask_yes_no "BNO055 IMU?" no && IMU=true || IMU=false; }
        [ -n "$LIDAR" ]   || { ask_yes_no "RPLidar S2?" no && LIDAR=true || LIDAR=false; }
        [ -n "$GPS" ]     || { ask_yes_no "u-blox GPS?" no && GPS=true || GPS=false; }
        if [ -z "$REALSENSE" ]; then
            if ask_yes_no "Intel RealSense camera?" no; then
                REALSENSE=true
                ask_yes_no "Start the camera at boot?" yes && RS_SERVICE=true
            else
                REALSENSE=false
            fi
        fi
        if [ -z "$DOMAIN" ]; then
            read -r -p "ROS_DOMAIN_ID (default 42): " DOMAIN
            DOMAIN=${DOMAIN:-42}
        fi
        [ -n "$AUTOSTART" ] || { ask_yes_no "Start the robot at boot?" yes && AUTOSTART=true || AUTOSTART=false; }
    fi
fi

case "$DISTRO" in humble|jazzy) ;; *) red "--distro must be humble or jazzy"; exit 1 ;; esac
case "$ROBOT" in pro|zero|mini_2wd|mini|miti|miti_65|max|mega) ;; *) red "Unknown robot '$ROBOT'"; exit 1 ;; esac
case "$GAMEPAD" in ps4|ps5) ;; *) red "--gamepad must be ps4 or ps5"; exit 1 ;; esac
DOMAIN=${DOMAIN:-42}
AUTOSTART=${AUTOSTART:-true}
INSTALLER_REF=${INSTALLER_REF:-$DEFAULT_INSTALLER_REF}

if [ "$GPS" = true ] && [ "$DISTRO" != jazzy ]; then
    yellow "GPS is supported on ROS 2 Jazzy only; skipping it on $DISTRO."
    GPS=false
fi

IS_CAN_ROBOT=false
case "$ROBOT" in mini|miti|miti_65|max|mega) IS_CAN_ROBOT=true ;; esac
[ "$IS_CAN_ROBOT" = true ] || CAN=false
CAN=${CAN:-true}

ROVER_OPTIONS="--robot $ROBOT --gamepad $GAMEPAD --with-service --domain-id $DOMAIN"
[ -n "$MAX_WHEEL" ]          && ROVER_OPTIONS+=" --max-wheel $MAX_WHEEL"
if [ "$CAN" = true ]; then ROVER_OPTIONS+=" --with-can"; else ROVER_OPTIONS+=" --no-can"; fi
[ "$IMU" = true ]            && ROVER_OPTIONS+=" --with-imu"
[ "$LIDAR" = true ]          && ROVER_OPTIONS+=" --with-lidar"
[ "$GPS" = true ]            && ROVER_OPTIONS+=" --with-gps"
if [ "$RS_SERVICE" = true ]; then ROVER_OPTIONS+=" --with-rs-service"
elif [ "$REALSENSE" = true ]; then ROVER_OPTIONS+=" --with-realsense"
else ROVER_OPTIONS+=" --no-realsense"; fi
[ -n "$RMW" ]                && ROVER_OPTIONS+=" --rmw $RMW"

mkdir -p "$SETTINGS_DIR"
cat > "$SETTINGS" <<EOF
DISTRO=$DISTRO
ROBOT=$ROBOT
MAX_WHEEL=$MAX_WHEEL
GAMEPAD=$GAMEPAD
IMU=$IMU
LIDAR=$LIDAR
GPS=$GPS
REALSENSE=$REALSENSE
RS_SERVICE=$RS_SERVICE
CAN=$CAN
RMW=$RMW
DOMAIN=$DOMAIN
AUTOSTART=$AUTOSTART
INSTALLER_REF=$INSTALLER_REF
ROVER_OPTIONS="$ROVER_OPTIONS"
EOF

echo
bold "Settings (saved in $SETTINGS)"
echo "  ROS 2:         $DISTRO"
echo "  Installer:     rover_install_scripts_ros2 $INSTALLER_REF"
echo "  setup_rover.sh $ROVER_OPTIONS"
echo "  Start at boot: $AUTOSTART"
echo
if [ "$ASSUME_YES" != true ]; then ask_yes_no "Continue?" yes || { echo "Nothing changed."; exit 0; }; fi

# ---- installer at the pinned release (udev rules, Jetson module scripts) -----------------------
rm -rf "$INSTALLER_DIR"
git clone -q --depth 1 -b "$INSTALLER_REF" "$INSTALLER_REPO" "$INSTALLER_DIR"
green "rover_install_scripts_ros2 $INSTALLER_REF ready"

# ---- host: udev rules and groups ---------------------------------------------------------------
REBOOT_FOR=()
if [ "$UDEV" = true ]; then
    for rule in 55-roverrobotics.rules 70-rover-gamepad.rules 99-can-usb.rules; do
        sudo cp "$INSTALLER_DIR/udev/$rule" "/etc/udev/rules.d/$rule"
    done
    # the SDK's own rule lives in the image, but device permissions come from the host
    if [ "$REALSENSE" = true ]; then
        sudo cp "$SCRIPT_DIR/udev/99-rover-realsense.rules" /etc/udev/rules.d/99-rover-realsense.rules
    fi
    sudo udevadm control --reload-rules
    sudo udevadm trigger
    green "udev rules installed (serial ports, controller, CAN adapter as 'rovercan'$([ "$REALSENSE" = true ] && echo ", RealSense"))"
    REBOOT_FOR+=("udev rules")
    for g in dialout plugdev; do
        if ! id -nG "$USER" | grep -qw "$g"; then
            sudo usermod -aG "$g" "$USER" && green "Added $USER to $g" && REBOOT_FOR+=("$g group")
        fi
    done
fi

# ---- host: Jetson kernel modules ---------------------------------------------------------------
if [ "$IS_JETSON" = true ]; then
    if [ "$CAN" = true ] && ! modinfo gs_usb >/dev/null 2>&1; then
        yellow "This Jetson has no gs_usb module, so the USB-CAN adapter will not work."
        if ask_yes_no "Build it now (jetson/setup_jetson_can.sh)?" yes; then
            "$INSTALLER_DIR/jetson/setup_jetson_can.sh" && REBOOT_FOR+=("gs_usb module")
        fi
    fi
    if ! modinfo hid_playstation >/dev/null 2>&1 && ! modinfo hid_sony >/dev/null 2>&1; then
        yellow "This Jetson has no PlayStation controller driver."
        if ask_yes_no "Build it now (jetson/setup_jetson_gamepad.sh --install)?" yes; then
            "$INSTALLER_DIR/jetson/setup_jetson_gamepad.sh" --install && REBOOT_FOR+=("controller module")
        fi
    fi
fi

# ---- host: a native install of the driver would fight the container for the robot --------------
if systemctl is-enabled --quiet roverrobotics.service 2>/dev/null || systemctl is-active --quiet roverrobotics.service 2>/dev/null; then
    yellow "This computer also has a native roverrobotics.service (from rover_install_scripts_ros2)."
    yellow "Two drivers on one robot send conflicting commands. Turn the native one off before driving:"
    yellow "    sudo systemctl disable --now roverrobotics.service"
elif [ -f /etc/systemd/system/roverrobotics.service ]; then
    yellow "Note: a native roverrobotics.service exists but is disabled; keep it that way while the container runs the robot."
fi

# ---- image ---------------------------------------------------------------------------------------
"$SCRIPT_DIR/build_image.sh"

# ---- sensor settings, kept on the host so switching a sensor needs no rebuild -------------------
ACCESSORIES="$SETTINGS_DIR/accessories.$DISTRO.yaml"
if [ ! -s "$ACCESSORIES" ]; then
    # through a temporary file, so a failed read does not leave an empty one behind
    docker run --rm --entrypoint cat "roverrobotics:$DISTRO" "$IMAGE_ACCESSORIES" > "$ACCESSORIES.new"
    mv "$ACCESSORIES.new" "$ACCESSORIES"
    green "Sensor settings in $ACCESSORIES"
else
    green "Keeping your sensor settings in $ACCESSORIES"
fi

# ---- service -------------------------------------------------------------------------------------
if [ -f "/etc/systemd/system/$OLD_SERVICE" ]; then
    sudo systemctl disable --now "$OLD_SERVICE" >/dev/null 2>&1 || true
    sudo rm -f "/etc/systemd/system/$OLD_SERVICE"
    green "Removed the old $OLD_SERVICE"
fi

if [ "$AUTOSTART" = true ]; then
    sudo tee "/etc/systemd/system/$SERVICE" >/dev/null <<EOF
[Unit]
Description=Rover Robotics ROS 2 container
Requires=docker.service
After=docker.service network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$USER
ExecStart=$SCRIPT_DIR/run_container.sh
ExecStop=/usr/bin/docker stop rover-ros2
TimeoutStopSec=30
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
    sudo systemctl daemon-reload
    sudo systemctl enable "$SERVICE" >/dev/null
    sudo systemctl restart "$SERVICE"
    green "$SERVICE installed and started"
elif [ -f "/etc/systemd/system/$SERVICE" ]; then
    sudo systemctl disable --now "$SERVICE" >/dev/null 2>&1 || true
    sudo rm -f "/etc/systemd/system/$SERVICE"
    sudo systemctl daemon-reload
    green "Removed $SERVICE (start at boot turned off)"
fi

echo
bold "Done."
echo "  Driver logs:        docker exec rover-ros2 journalctl -u roverrobotics -f"
echo "  Shell in the robot: docker exec -it -u rover rover-ros2 bash"
echo "  Sensors on or off:  set 'active' in $ACCESSORIES,"
echo "                      then: sudo systemctl restart $SERVICE (or rerun ./run_container.sh)"
echo "  Update later:       ./setup.sh --update"
[ "$AUTOSTART" = true ] || echo "  Start by hand:      ./run_container.sh"
if [ ${#REBOOT_FOR[@]} -gt 0 ]; then
    changed=$(printf '%s, ' "${REBOOT_FOR[@]}")
    yellow "Reboot once so these take effect: ${changed%, }."
fi
