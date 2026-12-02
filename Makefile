FEDORA           := 44 45
PKG_RELEASE      := 1
KERNEL_BUILDID   := .cix2

NPU_COMMIT       := 31ee26f0b5f768d20d1fea65c2360eed7303a0a1
NPU_SHA256       := 8da8051b10a9775478c922d964e4469b91cfc231085678ec6de30b4cf459040f
VPU_COMMIT       := 51d1ec01c0952d1d3a8b6ef2fc34a0ca84fe9436
VPU_SHA256       := 2ddd8f5c6a31856c02f901d7c60a995ec3e2971eddf02182c65c8a459fed94ad
CIX_LINUX_COMMIT := 3d5f8237c5a84629efb55c2c103806c00f94f161
CIX_LINUX_SHA256 := 7e8ebe413a49dcd5f37f58c03343361b1a00651d1a7b454c3ec985dcd85a7b0b
UMD_VERSION      := 4.0.0
NOE_SHA256       := f1ccf90b807dfb6847e9ec446327fc4a8df6ef366b74af50590bf6691e6b057f
UMD_SHA256       := e16441cc635953c28d05fa704bb6c3c41df32be4c290486f4cbdeaa6afc52a23
KERNEL_44        := 7.3.6-200.fc44
KERNEL_SHA256_44 := 520d423f02999081b8d75f3bd881d95b4b05cfc1e37686ee69223700ac5ae83d
KERNEL_45        := 7.3.6-300.fc45
KERNEL_SHA256_45 := 908347e042ffbdd20c194d52200b4b5d677b4403533397eac94868ddfe3b1152

GITHUB        := https://github.com/cixtech
DEBIAN        := https://archive.cixtech.com/debian/pool/main/c
NPU_URL       := $(GITHUB)/cix_opensource__npu_driver/archive/$(NPU_COMMIT).tar.gz
VPU_URL       := $(GITHUB)/cix_opensource__vpu_driver/archive/$(VPU_COMMIT).tar.gz
CIX_LINUX_URL := $(GITHUB)/cix-linux-main/archive/$(CIX_LINUX_COMMIT).tar.gz
NOE_URL       := $(DEBIAN)/cix-noe-umd/cix-noe-umd_$(UMD_VERSION)_arm64.deb
UMD_URL       := $(DEBIAN)/cix-npu-umd/cix-npu-umd_$(UMD_VERSION)_arm64.deb

sources := build/sources
work    := $(CURDIR)/build/work
ktop    := $(work)/kernel/rpmbuild
spec    := build/work/kernel/rpmbuild/SPECS/kernel.spec

release       = $(shell rpm -E %fedora)
kernel        = $(KERNEL_$(release))
kernel_sha256 = $(KERNEL_SHA256_$(release))
kernel_url    = https://kojipkgs.fedoraproject.org/packages/kernel/$(subst -,/,$(kernel))/src/kernel-$(kernel).src.rpm

kernel_rpmbuild = rpmbuild --define "_topdir $(ktop)" --define "buildid $(KERNEL_BUILDID)" --target aarch64 --nodeps \
	--with cross --with baseonly --without debuginfo --without doc --without selftests --without perf \
	--without tools --without bpftool --without efiuki --without dtbloader --without configchecks

define fetch
echo "$(2)  $(sources)/$(1)" | sha256sum -c --status 2>/dev/null ||
	curl -fsSL --retry 3 --create-dirs -o $(sources)/$(1) $(3)
echo "$(2)  $(sources)/$(1)" | sha256sum -c
endef

SHELL       := /bin/bash
.SHELLFLAGS := -euo pipefail -c
.ONESHELL:
.DELETE_ON_ERROR:
.PHONY: all kernel packages releases test clean

all: kernel packages
	rm -rf build/rpms build/srpms && mkdir -p build/rpms build/srpms
	cp $(ktop)/RPMS/aarch64/kernel-{core,modules,modules-core,modules-extra,devel,devel-matched}-[0-9]*.rpm \
		$(work)/{dkms,nonfree}/RPMS/noarch/*.rpm build/rpms/
	cp $(ktop)/SRPMS/kernel-*.src.rpm build/srpms/

$(spec): Makefile
	[ -n "$(kernel)" ] || { echo "no pinned kernel for Fedora $(release)"; exit 1; }
	$(call fetch,kernel-$(kernel).src.rpm,$(kernel_sha256),$(kernel_url))
	rm -rf $(work)/kernel
	rpm -i --define "_topdir $(ktop)" $(sources)/kernel-$(kernel).src.rpm
	sed -i 's|^\(\s*\)cp --parents tools/build/fixdep.c \(.*\)|&\n\1cp --parents tools/build/Build \2|' $@
	grep -q 'tools/build/Build ' $@
	sed -i 's|^Requires(pre): findutils\\$$|&\nRequires(post): python3\\|' $@
	grep -q '^Requires(post): python3' $@

kernel: $(spec)
	$(call fetch,cix-linux.tar.gz,$(CIX_LINUX_SHA256),$(CIX_LINUX_URL))
	cix=$(work)/kernel/cix ref=$(work)/kernel/ref
	patches=$(ktop)/SOURCES/linux-kernel-test.patch local_config=$(ktop)/SOURCES/kernel-local
	rm -rf $$cix $$ref && mkdir -p $$cix $$ref
	tar -xzf $(sources)/cix-linux.tar.gz -C $$cix --strip-components=1
	ver=$$(rpmspec -q --qf '%{VERSION}\n' --srpm $(spec) | cut -d. -f1,2)
	[ -d $$cix/patches-$$ver ] || { echo "no CIX patches for kernel $$ver"; exit 1; }
	awk 'FNR == 1 { skip = 0 } /^diff --git / { skip = $$4 ~ /dptx\/hdcp\/(dptx_aux_reg|dptx_reg|hdcp2_hw_tx|hdcp2_key_drvn_tx|hdcp2_tx_state)\./ } !skip' \
		$$cix/patches-$$ver/*.patch > $$patches
	cat kernel/patches/*.patch >> $$patches
	if grep -iE '^\+.*confidential and proprietary' $$patches; then echo "unlicensed source in the kernel patches"; exit 1; fi
	awk '/^\+\+\+ / { file = $$2 }
		/^\+.*dma_declare_coherent_memory *\(/ && file != "b/sound/hda/controllers/cix-ipbloq.c" { print file; bad = 1 }
		END { exit bad }' $$patches || { echo "unexpected dma_declare_coherent_memory call in the files above"; exit 1; }
	tar -xJf $(ktop)/SOURCES/linux-*.tar.xz -C $$ref --strip-components=1
	git -C $$ref --work-tree=. apply --whitespace=nowarn $$patches
	cp $$cix/config/config-$$ver.defconfig $$ref/.config
	make -s -C $$ref ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
	symbols=$$(grep -hoE '^\+\s*(menu)?config [A-Z0-9_]+' $$patches | awk '{ print $$NF }' | sort -u | paste -sd'|')
	grep -E "^(CONFIG_($$symbols)=|# CONFIG_($$symbols) is not set)" $$ref/.config > $$local_config
	rm -rf $$ref
	cat kernel/config/*.config >> $$local_config
	$(kernel_rpmbuild) -bp $(spec)
	config=$$(echo $(ktop)/BUILD/kernel-*/kernel-*/linux-*/configs/kernel-*-aarch64.config)
	lost=$$(grep -E '=(y|m)$$' $$local_config | grep -vxFf <(cat $$config) || true)
	[ -z "$$lost" ] || { echo "options changed by Fedora dependencies:" $$lost; exit 1; }
	$(kernel_rpmbuild) -bb --noprep $(spec)
	$(kernel_rpmbuild) -bs $(spec)

packages:
	$(call fetch,npu.tar.gz,$(NPU_SHA256),$(NPU_URL))
	npu_version=$$(tar -xOf $(sources)/npu.tar.gz --wildcards '*/driver/version.mk' |
		sed -n 's/^COMPASS_DRV_BTENVAR_KMD_VERSION ?= //p')
	dkms=$(work)/dkms nonfree=$(work)/nonfree
	rm -rf $$dkms $$nonfree && mkdir -p $$dkms/SOURCES $$nonfree/SOURCES
	cp $(sources)/npu.tar.gz dkms/70-cix-npu.rules $$dkms/SOURCES/
	rpmbuild --define "_topdir $$dkms" --define "pkg_release $(PKG_RELEASE)" --define "npu_version $$npu_version" \
		-bb dkms/cix-npu-dkms.spec
	sed $(foreach v,PKG_RELEASE UMD_VERSION NOE_URL NOE_SHA256 UMD_URL UMD_SHA256 VPU_URL VPU_SHA256,-e 's|@$(v)@|$($(v))|g') \
		nonfree/cix-nonfree-install > $$nonfree/SOURCES/cix-nonfree-install
	if grep -E '@[A-Z0-9_]+@' $$nonfree/SOURCES/cix-nonfree-install; then echo "unset placeholder"; exit 1; fi
	cp userspace/cix-npu.{spec,yaml} dkms/cix-vpu-dkms.spec $$nonfree/SOURCES/
	rpmbuild --define "_topdir $$nonfree" --define "pkg_release $(PKG_RELEASE)" --define "umd_version $(UMD_VERSION)" \
		-bb nonfree/cix-nonfree-installer.spec

releases:
	@echo $(FEDORA)

build/board: tests/board.cpp
	mkdir -p $(@D)
	g++ -std=c++20 -Wall -Wextra -Werror -O2 -o $@ $<

test: build/board
	$<

clean:
	rm -rf build
