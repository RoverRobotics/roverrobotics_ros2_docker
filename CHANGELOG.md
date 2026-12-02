# Changelog

## [2.0.0] - Unreleased

The image is now built by rover_install_scripts_ros2 `v1.0.0`, so it matches a native install.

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

### Removed
- `rover_jazzy_image.sh`, `run_rover_rover_jazzy_con.sh` and `udev/` (replaced by
  `build_image.sh`, `run_container.sh` and the installer's rules).
