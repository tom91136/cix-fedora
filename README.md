# cix-fedora

[![build](https://github.com/tom91136/cix-fedora/actions/workflows/build.yml/badge.svg)](https://github.com/tom91136/cix-fedora/actions/workflows/build.yml)
[![License](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Fedora packages for the CIX Sky1 SoC (aarch64).

**Requires Fedora on a CIX Sky1 board, one of the releases listed in the [Makefile](Makefile)**

Features

 * A Fedora kernel with the [CIX patches](https://github.com/cixtech/cix-linux-main)
 * Reserves the audio memory pools that the firmware leaves in system RAM
 * NPU kernel module (`aipu`) through DKMS
 * An installer for the VPU kernel module (`amvx`), the proprietary NPU libraries, and the VPU firmware
 * Upgrades stay on the CIX kernel, as the repository has a higher priority than Fedora's

The following packages are provided:

 * `kernel-*.cix`, the patched kernel
 * `cix-npu-dkms`, the NPU driver
 * `cix-nonfree-installer`, the installer described below

## How to use

On the board, add the repository, install, and reboot:

```bash
sudo dnf config-manager addrepo --from-repofile=https://tom91136.github.io/cix-fedora/cix-fedora.repo
sudo dnf install 'kernel-core-*.cix*' 'kernel-modules-*.cix*' 'kernel-devel-matched-*.cix*' \
    cix-npu-dkms cix-nonfree-installer
sudo cix-nonfree-install
sudo reboot
```

## The installer

The packages here contain no proprietary software and no VPU driver. `cix-nonfree-install` asks you to accept the
[CIX agreement](https://developer.cixtech.com/userAgreement), then downloads from CIX, builds on the board, and
installs:

 * `cix-npu-umd`, proprietary
 * `cix-vpu-firmware`, proprietary
 * `cix-vpu-dkms`, the VPU driver under GPL-2.0

## How to build

Prerequisites:

 * x86_64 Fedora, one of the releases listed in the `Makefile`; the kernel is cross-compiled
 * `make`, `rpm-build`, `curl`, `dnf5-plugins`, `systemd-rpm-macros`, `gcc-aarch64-linux-gnu`, and
   `binutils-aarch64-linux-gnu`

Clone the project and then in project root:

```bash
sudo dnf install make rpm-build curl dnf5-plugins systemd-rpm-macros \
    gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu
spec=build/work/kernel/rpmbuild/SPECS/kernel.spec
make "$spec" && sudo dnf builddep "$spec"
make
```

The RPMs are written to `build/rpms`. To build everything but the kernel, run `make packages`. Versions and checksums
are at the top of the `Makefile`.

## Testing

On CI, the workflow installs the packages, builds the DKMS modules, and boots the kernel under QEMU with the CIX and
`aipu` modules loaded. The board test is only compiled there.

To test on a board, make sure `make` and `gcc-c++` are installed, then in project root:

```bash
make build/board
sudo make test
```

This takes about eight minutes and checks that the audio memory pool is reserved, that the codec answers, that memory
held while the audio controller is busy does not change, and the kernel log. Boot with `page_poison=1` to also catch
writes into free memory.

## Release process

1. Edit the versions at the top of the `Makefile`, as `dnf` only upgrades what has a new version:
   * kernel: if the CIX commit or `kernel/` changed but the Fedora kernel version did not, raise `KERNEL_BUILDID`
     (`.cix`, then `.cix2`)
   * other packages: if the upstream version did not change, raise `PKG_RELEASE`
   * a new Fedora release: add it to `FEDORA` with its `KERNEL_` pins
2. Push `main` and make sure the workflow passes.
3. Tag with a new `v` name and push the tag:
   ```bash
   git tag v<Maj>.<Min>.<Patch>
   git push --tags
   gh run watch
   ```
4. The `publish` job signs the RPMs and creates the release, then `deploy` updates the repository.
5. Verify on a board with `sudo dnf upgrade --refresh`.

If only `deploy` fails, run `gh run rerun --failed`. If `publish` fails after the release exists, run
`gh release delete v<Maj>.<Min>.<Patch>` first.

Before the first release:

1. Create the signing key, keep a backup, and store it as a secret:
   ```bash
   gpg --batch --passphrase '' --quick-generate-key 'cix-fedora packages' rsa4096 sign never
   gpg --armor --export-secret-keys 'cix-fedora packages' | gh secret set RPM_SIGNING_KEY
   ```
2. Under Settings, Pages, set the source to GitHub Actions.
3. Under Settings, Environments, `github-pages`, allow `v*` tags.

## Licence

The packaging and original code here are under the MIT licence, see [LICENSE](LICENSE). The patches in `kernel/patches`
and the [CIX patches](https://github.com/cixtech/cix-linux-main) in the kernel are under the kernel's GPL-2.0. The
[NPU driver](https://github.com/cixtech/cix_opensource__npu_driver) is GPL-2.0, as is the
[VPU driver](https://github.com/cixtech/cix_opensource__vpu_driver).
