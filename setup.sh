#!/usr/bin/env bash
# Rover Robotics ROS 2 in Docker: host setup.
# The image runs rover_install_scripts_ros2 (setup_rover.sh) at a pinned release; this script
# prepares the host (udev rules, groups, Jetson kernel modules), builds the image and
# installs the service that starts the container at boot.

set -eo pipefail

[ "$(id -u)" -ne 0 ] || { echo "Run ./setup.sh as your normal user, not as root; it uses sudo where needed." >&2; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETTINGS_DIR="$HOME/.config/roverrobotics"
SETTINGS="$SETTINGS_DIR/docker.env"
INSTALLER_REPO=${INSTALLER_REPO:-https://github.com/RoverRobotics/rover_install_scripts_ros2.git}
DEFAULT_INSTALLER_REF=v1.0.2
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
  -r, --robot NAME            pro, zero, mini, miti, max, mega
  -w, --max-wheel 13|15       MAX wheel size
  -g, --gamepad ps4|ps5       controller (default: ps5)
Options passed to setup_rover.sh in the image:
      --with-imu              BNO055 IMU and its service
      --with-lidar            RPLidar S2
      --with-gps              u-blox GPS and its service
      --with-realsense        Intel RealSense SDK and ROS wrapper
      --with-rs-service       start the camera at boot (implies --with-realsense)
      --with-can | --no-can   CAN on a CAN robot (default: on)
      --jp6 | --no-jp6        Jetson: JetPack 6 controller map, or the standard one
      --rmw cyclone|fastdds|zenoh
      --domain-id N           ROS_DOMAIN_ID (default: 42)
Host:
      --no-udev               do not change the host's udev rules and socket buffer limit
      --no-autostart          do not start the container at boot
      --installer-ref REF     rover_install_scripts_ros2 tag or branch (default: $DEFAULT_INSTALLER_REF)
Actions:
      --update                rebuild with the saved settings and the latest driver, then restart;
                              options given with it change the saved settings
  -y, --yes                   no questions; --robot is required unless --update
  -h, --help
EOF
}

no_input() { echo >&2; red "No answer to read. Run with -y and the options instead (see --help)." >&2; exit 1; }

ask_yes_no() {   # ask_yes_no "question" yes|no
    local def="$2" yn
    if [ "$ASSUME_YES" = true ]; then [ "$def" = yes ]; return; fi
    while true; do
        if [ "$def" = yes ]; then read -r -p "$1 [Y/n]: " yn || no_input; yn=${yn:-y}
        else read -r -p "$1 [y/N]: " yn || no_input; yn=${yn:-n}; fi
        case "$yn" in [Yy]*) return 0 ;; [Nn]*) return 1 ;; esac
    done
}

ask_choice() {   # ask_choice "question" default choice...
    local q="$1" def="$2" ans; shift 2
    while true; do
        read -r -p "$q [$(IFS=/; echo "$*")] (default $def): " ans || no_input
        ans=${ans:-$def}
        for c in "$@"; do [ "$ans" = "$c" ] && { echo "$ans"; return; }; done
    done
}

saved() {       # saved NAME: the value from the last setup, or nothing
    if [ -f "$SETTINGS" ]; then
        # shellcheck source=/dev/null
        ( source "$SETTINGS"; echo "${!1}" )
    fi
}
saved_yn() {    # saved_yn NAME default: yes or no, for ask_yes_no
    case "$(saved "$1")" in true) echo yes ;; false) echo no ;; *) echo "$2" ;; esac
}
need_value() {
    if [ $# -lt 2 ] || [ -z "$2" ] || [ "${2#-}" != "$2" ]; then red "Option $1 needs a value (see --help)"; exit 1; fi
}

# ---- arguments ---------------------------------------------------------------------------------
ASSUME_YES=false
UPDATE=false
DISTRO="" ROBOT="" MAX_WHEEL="" GAMEPAD="" RMW="" DOMAIN=""
IMU="" LIDAR="" GPS="" REALSENSE="" RS_SERVICE="" CAN=""
UDEV=true AUTOSTART="" INSTALLER_REF="" JP6=""

# an update starts from the saved settings; the options below then change them
for arg in "$@"; do if [ "$arg" = --update ]; then UPDATE=true; fi; done
if [ "$UPDATE" = true ]; then
    [ -f "$SETTINGS" ] || { red "No saved settings in $SETTINGS. Run ./setup.sh first."; exit 1; }
    # shellcheck source=/dev/null
    source "$SETTINGS"
    # the saved installer release is not reused: an update takes the one this repository is
    # tested with, unless --installer-ref names another
    INSTALLER_REF=""
    # a robot without CAN saves CAN=false; that says nothing about a CAN robot (--update -r mini)
    case "$ROBOT" in pro|zero|mini_2wd) CAN="" ;; esac
fi

while [ $# -gt 0 ]; do
    case "$1" in
        -d|--distro)      need_value "$@"; DISTRO="$2"; shift 2 ;;
        -r|--robot)       need_value "$@"; ROBOT="$2"; shift 2 ;;
        -w|--max-wheel)   need_value "$@"; MAX_WHEEL="$2"; shift 2 ;;
        -g|--gamepad)     need_value "$@"; GAMEPAD="$2"; shift 2 ;;
        --with-imu)       IMU=true; shift ;;
        --with-lidar)     LIDAR=true; shift ;;
        --with-gps)       GPS=true; shift ;;
        --with-realsense) REALSENSE=true; shift ;;
        --with-rs-service) REALSENSE=true; RS_SERVICE=true; shift ;;
        --with-can)       CAN=true; shift ;;
        --no-can)         CAN=false; shift ;;
        --jp6)            JP6=true; shift ;;
        --no-jp6)         JP6=false; shift ;;
        --rmw)            need_value "$@"; RMW="$2"; shift 2 ;;
        --domain-id)      need_value "$@"; DOMAIN="$2"; shift 2 ;;
        --no-udev)        UDEV=false; shift ;;
        --no-autostart)   AUTOSTART=false; shift ;;
        --installer-ref)  need_value "$@"; INSTALLER_REF="$2"; shift 2 ;;
        --update)         UPDATE=true; ASSUME_YES=true; shift ;;
        -y|--yes)         ASSUME_YES=true; shift ;;
        -h|--help)        usage; exit 0 ;;
        *) red "Unknown option: $1"; usage; exit 1 ;;
    esac
done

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
        # each answer defaults to the one from the last setup
        [ -n "$DISTRO" ]  || { d=$(saved DISTRO); DISTRO=$(ask_choice "ROS 2 in the container" "${d:-jazzy}" humble jazzy); }
        [ -n "$ROBOT" ]   || { d=$(saved ROBOT); case "$d" in mini_2wd|miti_65) yellow "The $d is no longer supported; choose the robot again."; d="" ;; esac; ROBOT=$(ask_choice "Robot" "${d:-mini}" pro zero mini miti max mega); }
        if [ "$ROBOT" = max ] && [ -z "$MAX_WHEEL" ]; then
            d=$(saved MAX_WHEEL); MAX_WHEEL=$(ask_choice "MAX wheel size (inches)" "${d:-13}" 13 15)
        fi
        [ -n "$GAMEPAD" ] || { d=$(saved GAMEPAD); GAMEPAD=$(ask_choice "Controller" "${d:-ps5}" ps4 ps5); }
        [ -n "$IMU" ]     || { ask_yes_no "BNO055 IMU?" "$(saved_yn IMU no)" && IMU=true || IMU=false; }
        [ -n "$LIDAR" ]   || { ask_yes_no "RPLidar S2?" "$(saved_yn LIDAR no)" && LIDAR=true || LIDAR=false; }
        [ -n "$GPS" ]     || { ask_yes_no "u-blox GPS?" "$(saved_yn GPS no)" && GPS=true || GPS=false; }
        if [ -z "$REALSENSE" ]; then
            if ask_yes_no "Intel RealSense camera?" "$(saved_yn REALSENSE no)"; then
                REALSENSE=true
                ask_yes_no "Start the camera at boot?" "$(saved_yn RS_SERVICE yes)" && RS_SERVICE=true || RS_SERVICE=false
            else
                REALSENSE=false
            fi
        fi
        if [ -z "$DOMAIN" ]; then
            d=$(saved DOMAIN); d=${d:-42}
            read -r -p "ROS_DOMAIN_ID (default $d): " DOMAIN || no_input
            DOMAIN=${DOMAIN:-$d}
        fi
        [ -n "$AUTOSTART" ] || { ask_yes_no "Start the robot at boot?" "$(saved_yn AUTOSTART yes)" && AUTOSTART=true || AUTOSTART=false; }
        # not asked: kept from the last setup, and shown in the summary below
        if [ -z "$RMW" ]; then
            RMW=$(saved RMW)
            if [ "$RMW" = zenoh ] && [ "$DISTRO" != jazzy ]; then
                yellow "Zenoh is supported on ROS 2 Jazzy only; using the default middleware."
                RMW=""
            fi
        fi
        [ -n "$JP6" ] || JP6=$(saved JP6)
        # a robot without CAN saves CAN=false; that says nothing about a CAN robot
        if [ -z "$CAN" ] && [ "$(saved ROBOT)" = "$ROBOT" ]; then CAN=$(saved CAN); fi
    fi
fi

case "$DISTRO" in humble|jazzy) ;; *) red "--distro must be humble or jazzy"; exit 1 ;; esac
case "$ROBOT" in
    pro|zero|mini|miti|max|mega) ;;
    mini_2wd|miti_65) red "The $ROBOT is no longer supported. Choose another robot: ./setup.sh --update -r <robot>, or stay on v2.0.0"; exit 1 ;;
    *) red "Unknown robot '$ROBOT'"; exit 1 ;;
esac
case "$GAMEPAD" in ps4|ps5) ;; *) red "--gamepad must be ps4 or ps5"; exit 1 ;; esac
DOMAIN=${DOMAIN:-42}
AUTOSTART=${AUTOSTART:-true}
[ "$ROBOT" = max ] || MAX_WHEEL=""
if [ "$ROBOT" = max ]; then
    case "$MAX_WHEEL" in 13|15) ;; *) red "The MAX needs --max-wheel 13 or --max-wheel 15"; exit 1 ;; esac
fi
case "$RMW" in ""|cyclone|fastdds|zenoh) ;; *) red "--rmw must be cyclone, fastdds or zenoh"; exit 1 ;; esac
if [ "$RMW" = zenoh ] && [ "$DISTRO" != jazzy ]; then red "Zenoh is supported on ROS 2 Jazzy only"; exit 1; fi
if ! [[ "$DOMAIN" =~ ^[0-9]{1,3}$ ]] || [ "$((10#$DOMAIN))" -gt 101 ]; then red "--domain-id must be a number from 0 to 101"; exit 1; fi
INSTALLER_REF=${INSTALLER_REF:-$DEFAULT_INSTALLER_REF}

if [ "$GPS" = true ] && [ "$DISTRO" != jazzy ]; then
    yellow "GPS is supported on ROS 2 Jazzy only; skipping it on $DISTRO."
    GPS=false
fi

IS_CAN_ROBOT=false
case "$ROBOT" in mini|miti|max|mega) IS_CAN_ROBOT=true ;; esac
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
[ "$JP6" = false ]           && ROVER_OPTIONS+=" --no-jp6"
[ "$JP6" = true ]            && ROVER_OPTIONS+=" --jp6"

echo
bold "Settings"
echo "  ROS 2:         $DISTRO"
echo "  Installer:     rover_install_scripts_ros2 $INSTALLER_REF"
echo "  setup_rover.sh $ROVER_OPTIONS"
echo "  Start at boot: $AUTOSTART"
echo
if [ "$ASSUME_YES" != true ]; then ask_yes_no "Continue?" yes || { echo "Nothing changed."; exit 0; }; fi

# Saved only once the image is built: run_container.sh and --update read this file, so it must
# describe an image that exists.
KEEPALIVE=""
cleanup() { rm -f "$SETTINGS.new"; if [ -n "$KEEPALIVE" ]; then kill "$KEEPALIVE" 2>/dev/null || true; fi; }
trap cleanup EXIT
mkdir -p "$SETTINGS_DIR"
cat > "$SETTINGS.new" <<EOF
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
UDEV=$UDEV
JP6=$JP6
INSTALLER_REF=$INSTALLER_REF
ROVER_OPTIONS="$ROVER_OPTIONS"
EOF

# the build can outlast sudo's password timeout, and the service is installed after it
if [ "$UDEV" = true ] || [ "$AUTOSTART" = true ]; then
    # sudo -v can ask for a password even where every command is allowed without one
    sudo -n true 2>/dev/null || sudo -v
    ( while sleep 60; do sudo -n true || true; done ) >/dev/null 2>&1 &
    KEEPALIVE=$!
fi

# ---- installer at the pinned release (udev rules, Jetson module scripts) -----------------------
rm -rf "$INSTALLER_DIR"
git clone -q --depth 1 -b "$INSTALLER_REF" "$INSTALLER_REPO" "$INSTALLER_DIR"
green "rover_install_scripts_ros2 $INSTALLER_REF ready"

# ---- host: udev rules and groups ---------------------------------------------------------------
REBOOT_FOR=()
PROBLEMS=()
install_file() {   # install_file source target: copy if different; sets CHANGED
    if ! cmp -s "$1" "$2"; then sudo cp "$1" "$2"; CHANGED=true; fi
}
if [ "$UDEV" = true ]; then
    CHANGED=false
    for rule in 55-roverrobotics.rules 70-rover-gamepad.rules 99-can-usb.rules; do
        install_file "$INSTALLER_DIR/udev/$rule" "/etc/udev/rules.d/$rule"
    done
    # the SDK's own rule lives in the image, but device permissions come from the host
    if [ "$REALSENSE" = true ]; then
        install_file "$SCRIPT_DIR/udev/99-rover-realsense.rules" /etc/udev/rules.d/99-rover-realsense.rules
    fi
    if [ "$CHANGED" = true ]; then
        sudo udevadm control --reload-rules
        sudo udevadm trigger
        green "udev rules installed (serial ports, controller, CAN adapter as 'rovercan'$([ "$REALSENSE" = true ] && echo ", RealSense"))"
        REBOOT_FOR+=("udev rules")
    else
        green "udev rules already installed"
    fi
    # with Ubuntu's 208 KB limit, readers of raw camera images get nothing (Cyclone DDS)
    CHANGED=false
    # (an older --installer-ref does not have the file)
    sysctl_conf="$INSTALLER_DIR/files/etc/sysctl.d/60-rover-ros.conf"
    if [ -f "$sysctl_conf" ]; then install_file "$sysctl_conf" /etc/sysctl.d/60-rover-ros.conf; fi
    if [ "$CHANGED" = true ]; then sudo sysctl -q -p /etc/sysctl.d/60-rover-ros.conf || true; fi
    # run_container.sh allows hidraw (controller) and iio (camera IMU) by their device number,
    # which exists only once these modules are loaded
    : > "$SETTINGS_DIR/modules.new"
    for m in hid industrialio; do
        # built into the kernel: always there, nothing to load
        if [[ "$(modinfo -n "$m" 2>/dev/null)" == /* ]]; then echo "$m" >> "$SETTINGS_DIR/modules.new"; sudo modprobe "$m" || true; fi
    done
    [ ! -s "$SETTINGS_DIR/modules.new" ] || install_file "$SETTINGS_DIR/modules.new" /etc/modules-load.d/rover-docker.conf
    rm -f "$SETTINGS_DIR/modules.new"
    for g in dialout plugdev; do
        if ! id -nG "$USER" | grep -qw "$g"; then
            sudo usermod -aG "$g" "$USER" && green "Added $USER to $g" && REBOOT_FOR+=("$g group")
        fi
    done
fi

# Ubuntu deletes a user's shared memory when their last login ends, the container's (same user ID)
# included: with Fast DDS the robot's ROS programs would then stop hearing each other
if { [ "$UDEV" = true ] || [ "$AUTOSTART" = true ]; } && [ ! -e "/var/lib/systemd/linger/$USER" ]; then
    sudo loginctl enable-linger "$USER" ||
        PROBLEMS+=("the robot can stop working when you log out; run: sudo loginctl enable-linger $USER")
fi

# ---- host: Jetson kernel modules ---------------------------------------------------------------
if [ "$IS_JETSON" = true ]; then
    if [ "$UPDATE" = true ]; then
        # an update does not build kernel modules: a new controller driver changes the button map
        if [ "$CAN" = true ] && ! modinfo gs_usb >/dev/null 2>&1; then
            PROBLEMS+=("this Jetson has no gs_usb module, so the USB-CAN adapter will not work; run ./setup.sh without --update to build it")
        fi
    elif [ "$CAN" = true ] && ! modinfo gs_usb >/dev/null 2>&1; then
        yellow "This Jetson has no gs_usb module, so the USB-CAN adapter will not work."
        if ask_yes_no "Build it now (jetson/setup_jetson_can.sh)?" yes; then
            if "$INSTALLER_DIR/jetson/setup_jetson_can.sh"; then REBOOT_FOR+=("gs_usb module")
            else PROBLEMS+=("the gs_usb module was not built: the USB-CAN adapter will not work"); fi
        fi
    fi
    if [ "$UPDATE" != true ] && ! modinfo hid_playstation >/dev/null 2>&1 && ! modinfo hid_sony >/dev/null 2>&1; then
        yellow "This Jetson has no PlayStation controller driver."
        if ask_yes_no "Build it now (jetson/setup_jetson_gamepad.sh --install)?" yes; then
            if "$INSTALLER_DIR/jetson/setup_jetson_gamepad.sh" --install; then REBOOT_FOR+=("controller module")
            else PROBLEMS+=("the controller module was not built"); fi
        fi
    fi
    if [ "$JP6" != false ] && { modinfo hid_playstation || modinfo hid_sony; } >/dev/null 2>&1; then
        yellow "This Jetson has a PlayStation controller driver, and the image uses the JetPack 6 button map."
        yellow "With that driver the emergency stop can be on another button. Before driving, lift the wheels"
        yellow "off the ground and test it. If it is wrong: ./setup.sh --update --no-jp6 (and back with --jp6)"
    fi
fi

# ---- host: a native install would fight the container for the robot and its sensors -------------
NATIVE=()
UNITS=(roverrobotics.service rover-bno055.service rover-realsense.service rover-ublox.service
       imu-watchdog.timer realsense-watchdog.timer gps-watchdog.timer)
# both Zenoh routers would use the same port
if [ "$RMW" = zenoh ]; then UNITS+=(rover-zenohd.service); fi
for u in "${UNITS[@]}"; do
    if systemctl is-enabled --quiet "$u" 2>/dev/null || systemctl is-active --quiet "$u" 2>/dev/null; then NATIVE+=("$u"); fi
done
NATIVE_DRIVER=false
if [[ " ${NATIVE[*]} " == *" roverrobotics.service "* ]]; then NATIVE_DRIVER=true; fi
if [ "$NATIVE_DRIVER" = true ]; then
    yellow "This computer also has a native install (rover_install_scripts_ros2) that is switched on."
    yellow "Two drivers on one robot send conflicting commands, so the container will not be started."
fi

# ---- image ---------------------------------------------------------------------------------------
ROVER_SETTINGS="$SETTINGS.new" "$SCRIPT_DIR/build_image.sh"
mv "$SETTINGS.new" "$SETTINGS"
green "Settings saved in $SETTINGS"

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
    # quoted, with % doubled, for systemd: the path may contain spaces
    RUN="${SCRIPT_DIR//%/%%}/run_container.sh"
    sudo tee "/etc/systemd/system/$SERVICE" >/dev/null <<EOF
[Unit]
Description=Rover Robotics ROS 2 container
Requires=docker.service
After=docker.service network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$USER
ExecStart="$RUN"
ExecStop=/usr/bin/docker stop -t 20 rover-ros2
TimeoutStopSec=30
Restart=on-failure
# run_container.sh: a native driver is on
RestartPreventExitStatus=3
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
    sudo systemctl daemon-reload
    if [ "$NATIVE_DRIVER" = true ]; then
        sudo systemctl disable --now "$SERVICE" >/dev/null 2>&1 || true
        PROBLEMS+=("$SERVICE is installed but off, because of the native install. To run the robot from Docker:
      sudo systemctl disable --now ${NATIVE[*]}
      sudo systemctl enable --now $SERVICE")
    else
        sudo systemctl enable "$SERVICE" >/dev/null
        sudo systemctl restart "$SERVICE"
        sleep 10
        if [ "$(docker inspect -f '{{.State.Running}}' rover-ros2 2>/dev/null)" = true ]; then
            green "$SERVICE installed and started"
        else
            PROBLEMS+=("the container did not start; see: journalctl -u $SERVICE -n 30")
        fi
    fi
elif [ -f "/etc/systemd/system/$SERVICE" ]; then
    sudo systemctl disable --now "$SERVICE" >/dev/null 2>&1 || true
    sudo rm -f "/etc/systemd/system/$SERVICE"
    sudo systemctl daemon-reload
    green "Removed $SERVICE (start at boot turned off)"
fi

if [ "$NATIVE_DRIVER" = true ] && [ -n "$(docker ps -q -f name='^rover-ros2$')" ]; then
    PROBLEMS+=("a container started by hand is running next to the native driver. Stop one of them:
      docker stop -t 20 rover-ros2")
elif [ "$NATIVE_DRIVER" = true ] && [ "$AUTOSTART" != true ]; then
    PROBLEMS+=("turn the native install off before you start the container:
      sudo systemctl disable --now ${NATIVE[*]}")
elif [ "$NATIVE_DRIVER" != true ] && [ ${#NATIVE[@]} -gt 0 ]; then
    PROBLEMS+=("services of a native install are still on and can take the sensors or the Zenoh port from the container. Turn them off:
      sudo systemctl disable --now ${NATIVE[*]}")
fi
if [ "$NATIVE_DRIVER" != true ] && [ "$AUTOSTART" != true ] && [ -n "$(docker ps -q -f name='^rover-ros2$')" ]; then
    yellow "The running container still uses the old image. Restart it: ./run_container.sh"
fi

echo
if [ ${#PROBLEMS[@]} -eq 0 ]; then bold "Done."; else
    red "Finished, but this needs your attention:"
    for problem in "${PROBLEMS[@]}"; do red "  - $problem"; done
fi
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
[ ${#PROBLEMS[@]} -eq 0 ]
