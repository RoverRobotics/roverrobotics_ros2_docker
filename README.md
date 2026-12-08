# Rover Robotics ROS 2 in Docker

## About

- Runs the Rover Robotics ROS 2 driver in a Docker container, for computers whose operating
  system does not match the ROS 2 release you want, for example ROS 2 Jazzy on a JetPack 6
  (Ubuntu 22.04) Jetson.
- The image is built by [rover_install_scripts_ros2](https://github.com/RoverRobotics/rover_install_scripts_ros2)
  at a pinned release, so the container is set up exactly like a robot installed natively: the
  same driver services, CAN setup and watchdogs, controller support, middleware and sensor
  services.

| | |
|---|---|
| **Host** | Ubuntu 22.04 or 24.04: Intel/AMD x86 or NVIDIA Jetson (JetPack 6 or 7) |
| **ROS 2 in the container** | Humble or Jazzy |
| **Robots** | Pro, Zero, Mini, MITI, MAX (13 or 15 in wheels), Mega |
| **Installer release** | rover_install_scripts_ros2 `v1.0.2` |

> [!IMPORTANT]
> Run **one driver per robot**. If this computer also has a native install
> (rover_install_scripts_ros2) that is switched on, `setup.sh` leaves the container off and prints
> the commands to switch over. On a Jetson, test the emergency stop with the wheels off the ground
> before driving.

## Contents

Each section below is collapsed: click ▶ (the "Show …" line under a heading) to expand it.

- [About](#about)
- [New here? Start with this](#new-here-start-with-this)
  - [What you need](#what-you-need)
  - [Step 1: Install everything](#step-1-install-everything)
  - [Step 2: Check that it works](#step-2-check-that-it-works)
  - [Step 3: Everyday commands](#step-3-everyday-commands)
  - [Step 4: Turn on your sensors](#step-4-turn-on-your-sensors)
  - [Where things are](#where-things-are)
- [Quick start](#quick-start)
- [What the setup does](#what-the-setup-does)
  - [On the host](#on-the-host)
  - [In the image](#in-the-image)
- [Everyday use](#everyday-use)
  - [GUI programs](#gui-programs)
- [Sensors](#sensors)
- [Updating](#updating)
- [Troubleshooting](#troubleshooting)
- [How the container is isolated](#how-the-container-is-isolated)
- [Moving from the previous version of this repository](#moving-from-the-previous-version-of-this-repository)
- [Files](#files)
- [License](#license)

## New here? Start with this

<details>
<summary>Show the quick start for first-time users</summary>

This section takes you from a fresh computer to a robot running in Docker, and shows where
everything lives. You do not need to read the rest of this page to get started.

### What you need

- The robot's computer with Ubuntu 22.04 or 24.04, connected to the internet.
- A user that can use `sudo`.
- About 10 minutes, or about 40 minutes on a Jetson with the Intel RealSense camera.

### Step 1: Install everything

Install Docker Engine from Docker's apt repository (https://docs.docker.com/engine/install/ubuntu/),
then:

```bash
sudo usermod -aG docker $USER          # then log out and back in
git clone https://github.com/RoverRobotics/roverrobotics_ros2_docker.git
cd roverrobotics_ros2_docker
./setup.sh
```

`setup.sh` asks for the ROS 2 release, robot, controller and sensors, builds the image and starts
the robot. Reboot once when it finishes.

### Step 2: Check that it works

```bash
systemctl status rover-docker                                   # expect: active (running)
docker exec rover-ros2 systemctl status roverrobotics          # expect: active (running)
```

Then lift the wheels off the ground, press the emergency stop on the controller, and check that
the wheels stop.

### Step 3: Everyday commands

| To do this | Run |
| --- | --- |
| Watch the driver's messages live (Ctrl+C to quit) | `docker exec rover-ros2 journalctl -u roverrobotics -f` |
| Open a shell inside the robot | `docker exec -it -u rover rover-ros2 bash` |
| Restart the driver | `docker exec rover-ros2 systemctl restart roverrobotics` |
| Restart the whole container | `sudo systemctl restart rover-docker` |
| Update to the latest driver | `./setup.sh --update` |
| Change the robot, controller or sensors | `./setup.sh` again |

### Step 4: Turn on your sensors

Set `active: true` under the sensor in `~/.config/roverrobotics/accessories.<distro>.yaml`, then
`sudo systemctl restart rover-docker`. No rebuild is needed; see [Sensors](#sensors).

### Where things are

| Folder or file (on the host) | What it holds |
| --- | --- |
| `~/.config/roverrobotics/docker.env` | Your choices from `setup.sh`, used by `--update` |
| `~/.config/roverrobotics/accessories.<distro>.yaml` | The sensor switches the container reads at start |
| `~/rover_share` | Shared with the container as `/home/rover/share`, for maps, bags and logs |
| `/etc/systemd/system/rover-docker.service` | Starts the container at boot |
| `roverrobotics:<distro>` | The Docker image with the robot software |

</details>

## Quick start

<details>
<summary>Show the install steps and the setup without questions</summary>

1. **Install Docker Engine** from Docker's apt repository:
   https://docs.docker.com/engine/install/ubuntu/
   Then let your user run it, and log out and back in:
   ```bash
   sudo usermod -aG docker $USER
   ```

2. **Clone this repository and run the setup script:**
   ```bash
   git clone https://github.com/RoverRobotics/roverrobotics_ros2_docker.git
   cd roverrobotics_ros2_docker
   ./setup.sh
   ```
   It asks for the ROS 2 release, robot, controller and sensors, then builds the image and
   starts the robot. Building takes 5–10 minutes, longer with RealSense on a Jetson.

3. **Reboot once**, so the udev rules, group changes and any new kernel modules take effect.

The same setup without questions:
```bash
./setup.sh -y -d jazzy -r mini -g ps5 --with-imu
```
`./setup.sh --help` lists every option. With `-y`, anything not on the command line takes its
default; without it, the questions offer your last answers.

</details>

## What the setup does

<details>
<summary>Show what changes on the host and what is in the image</summary>

### On the host

- Installs the udev rules from the installer: stable names for the serial ports
  (`/dev/rover-pro`, `/dev/rover-control`, `/dev/bno055`, `/dev/rplidar`, `/dev/ublox-gps`),
  controller access for the light bar and rumble, and the name `rovercan` for the USB-CAN adapter.
  With a RealSense camera, also `udev/99-rover-realsense.rules`, so the container can open it.
- Adds your user to `dialout` and `plugdev`.
- On a Jetson, offers to build the kernel modules the stock kernel lacks: `gs_usb` for the
  USB-CAN adapter and the PlayStation controller driver.
- Builds the image `roverrobotics:<distro>` and installs `rover-docker.service`, which starts
  the container at boot.
- Saves your choices in `~/.config/roverrobotics/docker.env`, and the sensor switches in
  `~/.config/roverrobotics/accessories.<distro>.yaml` (see [Sensors](#sensors)).

### In the image

`setup_rover.sh` installs and configures, as on a native install:
- the driver workspace, built from the `humble` or `jazzy` branch of roverrobotics_ros2;
- `roverrobotics.service`, which starts the driver and controller;
- for CAN robots, `can.service`, `can-watchdog` and `can-selftest`;
- the selected sensors and their services and watchdogs (BNO055, u-blox GPS, RealSense, RPLidar);
- the middleware (Cyclone DDS on a Jetson, or as chosen) and `ROS_DOMAIN_ID` (default 42).

</details>

## Everyday use

<details>
<summary>Show the everyday commands, the shared folder and GUI programs</summary>

| Task | Command |
|---|---|
| Driver log | `docker exec rover-ros2 journalctl -u roverrobotics -f` |
| Shell inside the robot | `docker exec -it -u rover rover-ros2 bash` |
| Restart the driver | `docker exec rover-ros2 systemctl restart roverrobotics` |
| CAN self-test | `docker exec rover-ros2 can-selftest` |
| Restart the container | `sudo systemctl restart rover-docker` |
| Update to the latest driver | `./setup.sh --update` |
| Change robot, controller or sensors | `./setup.sh` again |

`~/rover_share` on the host is `/home/rover/share` in the container, for maps, bags and logs.

### GUI programs

GUI programs such as RViz open on the host display when the container is started from a
desktop session, or over `ssh -X`. Stop the boot service first:
```bash
sudo systemctl stop rover-docker
./run_container.sh
```

</details>

## Sensors

<details>
<summary>Show how to switch sensors on and off</summary>

The IMU, GPS and lidar start only when switched on with `active: true` under their name
(`bno055`, `ublox_gps_node`, `rplidar`) in `~/.config/roverrobotics/accessories.<distro>.yaml` on
the host. As on a native install, they start switched off. The container reads this file at
start, so no rebuild is needed:

```bash
nano ~/.config/roverrobotics/accessories.jazzy.yaml   # set active: true under the sensor
sudo systemctl restart rover-docker
```
A RealSense camera installed with `--with-rs-service` starts at boot by itself: leave `realsense`
at `active: false`, or two nodes compete for the camera. With `--with-realsense` only, set it to
`active: true` to start the camera with the driver.

`./setup.sh --update` keeps your file. Delete it before an update to get the new defaults.

On a Jetson with a RealSense camera, the SDK is built from source during the image build,
which takes about 30 minutes more.

</details>

## Updating

<details>
<summary>Show how to update the robot software</summary>

```bash
cd roverrobotics_ros2_docker
git pull
./setup.sh --update
```
This rebuilds the image with your saved settings, the latest commit of the driver branch and the
installer release this repository is tested with, then restarts the robot. Options given with
`--update` change the saved settings. To use another installer release, add
`--installer-ref <tag>`. An update never builds kernel modules on the host.

</details>

## Troubleshooting

<details>
<summary>Show common problems and what to check</summary>

| Symptom | Check |
|---|---|
| `Cannot talk to Docker` | Log out and in after `usermod -aG docker`. |
| Driver restarts every few seconds on a CAN robot | Is the robot powered and the adapter plugged in? On the host: `ip link show rovercan`. In the container: `can-selftest`. |
| No `rovercan` on a Jetson | `gs_usb` is missing: run `./setup.sh` again and accept the module build, then reboot. |
| Controller connected but the robot does not respond | Run `./setup.sh` with the other `-g` value, and check the pad driver on a Jetson. |
| Controller buttons are in the wrong place on a Jetson | `./setup.sh --update --no-jp6` (and `--jp6` to go back). Test the emergency stop with the wheels off the ground before driving. |
| Topics not visible from another computer | Same `ROS_DOMAIN_ID` and middleware on both. |
| `setup.sh` warns about a native install | The host also has a native install. Run only one driver per robot: `setup.sh` leaves the container off and prints the commands to switch over. |

More in the installer's documentation:
https://github.com/RoverRobotics/rover_install_scripts_ros2/tree/main/docs

</details>

## How the container is isolated

<details>
<summary>Show what the container can and cannot do on the host</summary>

The container runs systemd so the robot's services behave as on a native install, but it is
**not privileged**:
- it can use only the device types the robot needs: serial ports, input devices, hidraw,
  video, USB and the GPU;
- it has its own terminals and cannot change kernel settings. This protects the host from
  mistakes, not from a hostile program running as root in the container;
- the login manager, consoles, udev, and the network and time services are switched off
  inside the image, so nothing in it acts on the host's sessions, network or clock;
- its `/dev/console` is `/dev/null`, so nothing reaches the host console;
- it has its own cgroup namespace; the `SYS_ADMIN` capability (with AppArmor unconfined) is
  there so systemd can make that private subtree writable at start;
- it shares the host network, which ROS 2 needs, and has network-admin rights to bring the
  CAN interface up.

CI boots the image on every change and checks these points (`tests/boot_test.sh`). The boot
test starts a full systemd container, so run it in CI or on a dedicated machine, not on a
desktop you are using.

</details>

## Moving from the previous version of this repository

<details>
<summary>Show what changed since the version with rover_jazzy_docker.service</summary>

- The container is now `rover-ros2` and the boot service `rover-docker.service`. `setup.sh`
  removes the old `rover_jazzy_docker.service`.
- The driver workspace is built **inside the image**. A `~/rover_workspace` on the host is no
  longer mounted, and changes made there are not used.
- The CAN adapter is `rovercan` (udev rule) instead of `can0`/`can2`.
- `ROS_DOMAIN_ID` is still 42 by default; use `--domain-id` to change it.
- Humble and Jazzy are both supported, and the PS5 controller is the default.

</details>

## Files

<details>
<summary>Show what each file in this repository does</summary>

| File | Purpose |
|---|---|
| `setup.sh` | Host setup, image build and boot service |
| `build_image.sh` | Builds the image from the saved settings |
| `run_container.sh` | Starts the container (used by `rover-docker.service`) |
| `Dockerfile` | Runs `setup_rover.sh` at the pinned installer release |
| `udev/99-rover-realsense.rules` | Host rule giving the container access to a RealSense camera |
| `tests/boot_test.sh` | CI: boots the image and checks the services and isolation |

</details>

## License

Apache 2.0. See [LICENSE](LICENSE).
