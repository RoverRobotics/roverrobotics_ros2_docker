# Changelog

## [2.0.1] - 2026-12-08

The image is built by rover_install_scripts_ros2 `v1.0.2`.

### Fixed
- Declining "Continue?" or a failed build replaced the saved settings, so the robot could fail to
  start at the next boot. They are now saved only after the image is built.
- A failed download during the image build could give an image without the driver or a sensor,
  reported as success. The build now fails.
- With Cyclone DDS (the default on a Jetson), the image did not know the computer's network ports,
  so other computers could not see the robot.
- `--update` ignored most options given with it, and running `./setup.sh` again reset the
  middleware, CAN and domain without asking.
- `--update` no longer builds a controller driver on a Jetson, which changed the button map.
- The container is no longer started next to a native driver that is switched on, also not by
  `./run_container.sh`.
- With Cyclone DDS, programs reading raw camera images got few or none of them. `setup.sh` now raises
  the host's socket buffer limit.
- With Fast DDS, the robot's ROS programs stopped hearing each other when the last user logged out of
  the host. `setup.sh` now turns on lingering.
- With Cyclone DDS, a host with four or more connected network ports could not start any ROS node.
- Without a terminal or answers to read, `./setup.sh` stopped without a message; it now says to use `-y`
  with the options.
- Stopping the container could end in a kill after a `ros2` command had been used in it.
- `./run_container.sh` refuses to start while the boot service runs the robot, and stops the old
  container in order instead of killing it.
- A controller connected after boot could be blocked from the link check that stops the robot.
- The container removed the host's X11 socket files, and could open the host's terminals.
- `setup.sh` reports a failed module build or a container that does not start, checks option values
  before building, keeps sudo alive during the build, works from a path with spaces, refuses to
  run as root, and asks for a reboot only if the udev rules changed.

### Removed
- The Mini 2WD and the Miti 65, as in rover_install_scripts_ros2 v1.0.2.

### Added
- `--no-jp6`: the standard controller map on a Jetson (`--jp6`: the JetPack 6 one). `--with-can`.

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
