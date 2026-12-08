ARG ROS_DISTRO=jazzy
FROM ros:${ROS_DISTRO}-ros-base

ARG ROS_DISTRO
ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    systemd systemd-sysv dbus udev kmod \
    sudo git wget curl ca-certificates \
    iproute2 usbutils bash-completion nano x11-apps \
 && rm -rf /var/lib/apt/lists/*

# the robot user, with the host user's IDs so files in the shared folder keep their owner
ARG USERNAME=rover
ARG USER_UID=1000
ARG USER_GID=1000
RUN existing=$(getent passwd "$USER_UID" | cut -d: -f1); \
    if [ -n "$existing" ] && [ "$existing" != "$USERNAME" ]; then userdel -r "$existing" 2>/dev/null || userdel "$existing"; fi; \
    existing_group=$(getent group "$USER_GID" | cut -d: -f1); \
    if [ -n "$existing_group" ] && [ "$existing_group" != "$USERNAME" ]; then groupdel "$existing_group" 2>/dev/null || true; fi; \
    getent group "$USERNAME" >/dev/null || groupadd -g "$USER_GID" "$USERNAME"; \
    id "$USERNAME" >/dev/null 2>&1 || useradd -m -s /bin/bash -u "$USER_UID" -g "$USER_GID" "$USERNAME"; \
    getent group plugdev >/dev/null || groupadd plugdev; \
    usermod -aG dialout,plugdev,video "$USERNAME"; \
    echo "$USERNAME ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/90-rover && chmod 0440 /etc/sudoers.d/90-rover

# the host's L4T release, when the host is a Jetson: the installer reads it to pick
# the Jetson code paths (RealSense from source, JetPack 6 pad map, Cyclone DDS)
COPY host/ /tmp/host/
RUN if [ -f /tmp/host/nv_tegra_release ]; then cp /tmp/host/nv_tegra_release /etc/nv_tegra_release; fi; rm -rf /tmp/host

ARG INSTALLER_REPO=https://github.com/RoverRobotics/rover_install_scripts_ros2.git
ARG INSTALLER_REF=v1.0.2
# setup_rover.sh options: robot, controller, sensors, services, middleware, domain
ARG ROVER_OPTIONS="--robot mini --gamepad ps5 --with-service"
# commits of the driver branch and the installer; a new one invalidates the cache from here on
ARG DRIVER_COMMIT=unknown
ARG INSTALLER_COMMIT=unknown

USER ${USERNAME}
WORKDIR /home/${USERNAME}
ENV USER=${USERNAME}
RUN git clone --depth 1 -b "${INSTALLER_REF}" "${INSTALLER_REPO}" rover_install_scripts_ros2 \
 && echo "driver ${DRIVER_COMMIT} installer ${INSTALLER_COMMIT}" > /home/${USERNAME}/.rover_driver_commit \
 && cd rover_install_scripts_ros2 \
 && sudo apt-get update \
 && ROVER_IN_CONTAINER=1 ./setup_rover.sh -y --distro "${ROS_DISTRO}" --no-udev --no-jetpack ${ROVER_OPTIONS} \
 && need() { [ -d "$1" ] || { echo "ERROR: $1 is missing: part of the install failed (see above). Run the build again." >&2; exit 1; }; } \
 && need ~/rover_workspace/install/roverrobotics_driver \
 && case " ${ROVER_OPTIONS} " in *" --with-imu "*)    need ~/rover_workspace/install/bno055 ;; esac \
 && case " ${ROVER_OPTIONS} " in *" --with-lidar "*)  need ~/rover_workspace/install/rplidar_ros ;; esac \
 && case " ${ROVER_OPTIONS} " in *" --with-gps "*)    need "/opt/ros/${ROS_DISTRO}/share/ublox_gps" ;; esac \
 && case " ${ROVER_OPTIONS} " in *" --rmw cyclone "*) need "/opt/ros/${ROS_DISTRO}/share/rmw_cyclonedds_cpp" ;; esac \
 && sudo rm -rf /var/lib/apt/lists/*

USER root
# Units that would act on the host through shared devices, network or kernel settings are off.
# DefaultTimeoutStopSec: 'ros2' commands leave a daemon that ignores the stop signal, and docker
# would kill the whole container while systemd waits for it. The driver has its own, longer limit.
RUN for u in systemd-logind.service getty.target getty@.service serial-getty@.service \
             console-getty.service systemd-vconsole-setup.service \
             systemd-udevd.service systemd-udevd-control.socket systemd-udevd-kernel.socket \
             systemd-udev-trigger.service systemd-udev-settle.service systemd-hwdb-update.service \
             systemd-sysctl.service systemd-modules-load.service systemd-binfmt.service \
             systemd-networkd.service systemd-networkd.socket systemd-networkd-wait-online.service \
             systemd-resolved.service systemd-timesyncd.service systemd-firstboot.service \
             systemd-remount-fs.service avahi-daemon.service avahi-daemon.socket wpa_supplicant.service; do \
        ln -sf /dev/null "/etc/systemd/system/$u"; \
    done \
 && mkdir -p /etc/systemd/system.conf.d \
 && printf '[Manager]\nDefaultTimeoutStopSec=5s\n' > /etc/systemd/system.conf.d/rover.conf \
 && systemctl set-default multi-user.target

# Docker mounts the cgroup tree read-only; systemd needs its own (namespaced) subtree writable.
# -v /dev:/dev brings in the host's terminals, so the container gets its own /dev/pts.
# The Cyclone DDS config lists the network ports there were at build time: list today's instead, by the
# installer's own rule (at most 3: with more, Cyclone cannot start any ROS node).
RUN printf '%s\n' '#!/bin/sh' \
      'mount -o remount,rw /sys/fs/cgroup 2>/dev/null || echo "rover-init: cgroup stays read-only" >&2' \
      'mount -t devpts -o newinstance,ptmxmode=0666,mode=0620,gid=5 devpts /dev/pts || echo "rover-init: host terminals stay visible" >&2' \
      'f=/etc/cyclonedds/rover.xml' \
      'lib=$(ls /home/*/rover_install_scripts_ros2/lib/middleware.sh 2>/dev/null)' \
      '# an installer older than v1.0.2 does not order or limit the ports: keep the list from the build' \
      'grep -q "first 3" "$lib" 2>/dev/null || lib=""' \
      'if [ -f $f ] && [ -n "$lib" ] && ports=$(bash -c ". $lib && network_interfaces" | head -n 3) && [ -n "$ports" ]; then' \
      '  sed -i "/presence_required/d" $f' \
      '  for n in $ports; do sed -i "s|^ *</Interfaces>|        <NetworkInterface name=\"$n\" presence_required=\"false\"/>\n&|" $f; done' \
      'fi' \
      'exec /lib/systemd/systemd "$@"' > /usr/local/sbin/rover-init \
 && chmod +x /usr/local/sbin/rover-init

ENV container=docker
STOPSIGNAL SIGRTMIN+3
CMD ["/usr/local/sbin/rover-init"]
