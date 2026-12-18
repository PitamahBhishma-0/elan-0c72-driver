# Experimental Linux driver patch for ELAN `04f3:0c72`

This patch adds support for the built-in ELAN `04f3:0c72`, USB revision `0161`, to the [Filip Spanne `elanpress` libfprint fork](https://github.com/filip-rs/libfprint/tree/elanpress). It uses the reader's 52 × 150 frames in row order and normalizes them before passing them to the existing matcher. The device path is independent of the desktop environment. Login and screen unlocking depend on the distribution's `fprintd` and PAM configuration.

Hardware investigation, Fedora integration, and on-device testing by [@PitamahBhishma-0](https://github.com/PitamahBhishma-0), with AI assistance for implementation. The existing `elanpress` driver and matcher are credited to their upstream contributors.

## Tested configuration

- Acer Swift `SF314-511`, ELAN `04f3:0c72` revision `0161`, Fedora 44 x86-64.
- The isolated libfprint trial completed 12 reference presses, matched the enrolled finger twice, and rejected a different finger twice.
- Fedora `fprintd` enrollment and verification succeeded. XFCE unlocked with the enrolled finger.
- Other readers, revisions, desktops, and distributions need their own testing. These checks demonstrate basic function on one laptop. The false-acceptance rate and spoof resistance are unmeasured.

## Quick start on Fedora 44

### 1. Check your reader

Run `lsusb -d 04f3:0c72`. This guide is for that exact USB ID on Fedora 44 x86-64. The installer also checks for USB revision `0161`.

### 2. Build and test

```sh
sudo dnf install git-core podman usbutils fprintd fprintd-pam
git clone https://github.com/PitamahBhishma-0/elan-0c72-driver.git
cd elan-0c72-driver
bash build-fedora.sh --trial
```

The first build downloads a Fedora container and build tools. Run the build as your regular user. It asks for `sudo` only when it starts the hardware trial. Follow the prompts and lift your finger between presses. Expect two matches with the enrolled finger and two rejections with a different finger. The trial discards its enrollment data when it exits.

### 3. Enable and enroll

After the trial passes, run these commands from the repository directory:

```sh
sudo bash fedora-fingerprint.sh enable .elan-0c72-build/libfprint-2.so.2.0.0
fprintd-enroll -f right-index-finger
fprintd-verify -f right-index-finger
```

Use the finger you selected for each of the 12 enrollment presses, lifting it fully between scans. After `verify-match`, test your desktop's lock screen before logging out. Your password remains available through the distribution's existing PAM configuration.

The installer puts the private library in `/usr/local/lib64/elan-0c72/` and adds a `fprintd` systemd drop-in. Fedora's packaged library and PAM files remain in place. This build exposes the `elanpress` driver to `fprintd`. A second reader that requires any other libfprint driver will need a build with that driver included. Failed device detection triggers rollback of the installation changes.

### 4. Uninstall

From the source bundle directory, run:

```sh
sudo bash ./fedora-fingerprint.sh disable
```

This removes the managed `fprintd` override and private library, then restores the service configuration. Enrollment files remain in Fedora's fingerprint storage. If you want to erase enrollment data as well, remove the enrolled fingerprint through your desktop's fingerprint settings before uninstalling the driver.

## Build details

The rootless build fetches the pinned `elanpress` commit, applies the patch, and compiles only the `elanpress` driver and hardware trial with Meson. See [Containerfile](Containerfile) for the build dependencies and [container-build.sh](container-build.sh) for the Meson commands.

## Sharing and privacy

This bundle contains the source patch, trial program, and Fedora setup helper. Fedora's normal enrollment through this driver stores processed fingerprint images in its local fingerprint enrollment data. Keep that data, raw scans, and USB capture logs private. The Acer Windows package is distributed by Acer and is outside the scope of this source bundle.

The patch, test program, and setup helper are available under `LGPL-2.1-or-later`. The base driver and matcher retain their upstream copyright and license notices. See [COPYING](COPYING) and the [pinned upstream commit](https://github.com/filip-rs/libfprint/commit/157f5d68a5a9abe610a0841165fcd814ba4c3b3d).
