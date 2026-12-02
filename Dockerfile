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
ARG INSTALLER_REF=v1.0.1
# setup_rover.sh options: robot, controller, sensors, services, middleware, domain
ARG ROVER_OPTIONS="--robot mini --gamepad ps5 --with-service"
# commit of the driver branch; a new commit invalidates the cache from here on
ARG DRIVER_COMMIT=unknown

USER ${USERNAME}
WORKDIR /home/${USERNAME}
ENV USER=${USERNAME}
RUN git clone --depth 1 -b "${INSTALLER_REF}" "${INSTALLER_REPO}" rover_install_scripts_ros2 \
 && echo "driver ${DRIVER_COMMIT}" > /home/${USERNAME}/.rover_driver_commit \
 && cd rover_install_scripts_ros2 \
 && sudo apt-get update \
 && ROVER_IN_CONTAINER=1 ./setup_rover.sh -y --distro "${ROS_DISTRO}" --no-udev --no-jetpack ${ROVER_OPTIONS} \
 && sudo rm -rf /var/lib/apt/lists/*

USER root
# units that would act on the host through shared devices, network or kernel settings
RUN for u in systemd-logind.service getty.target getty@.service serial-getty@.service \
             console-getty.service systemd-vconsole-setup.service \
             systemd-udevd.service systemd-udevd-control.socket systemd-udevd-kernel.socket \
             systemd-udev-trigger.service systemd-udev-settle.service systemd-hwdb-update.service \
             systemd-sysctl.service systemd-modules-load.service systemd-binfmt.service \
             systemd-networkd.service systemd-networkd.socket systemd-networkd-wait-online.service \
             systemd-resolved.service systemd-timesyncd.service systemd-firstboot.service \
             systemd-remount-fs.service; do \
        ln -sf /dev/null "/etc/systemd/system/$u"; \
    done \
 && systemctl set-default multi-user.target

# Docker mounts the cgroup tree read-only; systemd needs its own (namespaced) subtree writable
RUN printf '%s\n' '#!/bin/sh' \
      'mount -o remount,rw /sys/fs/cgroup 2>/dev/null || echo "rover-init: cgroup stays read-only" >&2' \
      'exec /lib/systemd/systemd "$@"' > /usr/local/sbin/rover-init \
 && chmod +x /usr/local/sbin/rover-init

ENV container=docker
STOPSIGNAL SIGRTMIN+3
CMD ["/usr/local/sbin/rover-init"]
