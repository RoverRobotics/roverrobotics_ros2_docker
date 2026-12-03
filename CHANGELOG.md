# Changelog

## [2.0.0] - 2026-12-03

The image is now built by rover_install_scripts_ros2 `v1.0.1`, so it matches a native install.

### Changed
- `setup_rover.sh` runs inside the image: driver workspace, `roverrobotics.service`, CAN
  services and watchdogs, sensor services, middleware and `ROS_DOMAIN_ID`.
- Host udev rules and Jetson kernel module builds come from the same installer release.
- The workspace is built into the image instead of being mounted from the host.
- Container `rover-ros2`, boot service `rover-docker.service` (replaces `rover_jazzy_docker.service`).
- CAN adapter named `rovercan` by udev, instead of `can0` / `can2`.
- The container is no longer privileged: device access by type, no host terminals, consoles,
  kernel settings or sessions.

### Added
- ROS 2 Humble as well as Jazzy.
- PS5 controller (default) and the JetPack 6 controller map on Jetson hosts.
- Options for every robot, sensor, middleware and domain; settings saved for `./setup.sh --update`.
- CI: ShellCheck, and a build and boot test for Humble and Jazzy.
- Sensor switches in `~/.config/roverrobotics/accessories.<distro>.yaml` on the host, read by the
  container at start: turning a sensor on or off no longer needs a rebuild.
- `INSTALLER_REPO` environment variable, to build from another copy of the installer.

### Fixed
- Files in `~/rover_share` took the `docker` group when the image was built from a shell started
  with `newgrp docker`; the image now uses the login group.
- The container used UTC instead of the host's time zone, so its log times did not match the host.
- `setup.sh` asked for a reboot even when it changed nothing on the host (`--no-udev`); it now
  names what changed, and says nothing if nothing did.
- `setup.sh` warns when the host also has a native `roverrobotics.service`, which would drive the
  robot alongside the container.
- The container could not open a RealSense camera: Intel's udev rule was only in the image, and
  device permissions come from the host. `setup.sh` now installs a host rule (`plugdev`, 0660).
- `./setup.sh --update` kept the installer release saved at the first setup; it now uses the one
  this repository is tested with.

### Removed
- `rover_jazzy_image.sh`, `run_rover_rover_jazzy_con.sh` and the old `udev/` rules (replaced by
  `build_image.sh`, `run_container.sh` and the installer's rules).
