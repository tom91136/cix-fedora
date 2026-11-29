%global debug_package %{nil}
%global __os_install_post %{nil}

Name:           cix-npu-umd
Version:        %{umd_version}
Release:        %{pkg_release}%{?dist}
Summary:        CIX Sky1 NPU user-mode driver
License:        LicenseRef-CIX-Proprietary
URL:            https://archive.cixtech.com/debian
Source0:        cix-noe-umd.deb
Source1:        cix-npu-umd.deb
Source2:        vpu.tar.gz
Source3:        cix-npu.yaml
ExclusiveArch:  aarch64
BuildRequires:  bsdtar
Requires:       cix-npu-dkms

%description
libnoe and libaipudrv for the ARM China Zhouyi NPU on CIX Sky1, with a CDI
spec (cix.com/npu=all) that hands the device and these libraries to
containers. The matching libnoe Python wheel is in /usr/share/cix/pypi.

%package -n cix-vpu-firmware
Summary:        CIX Sky1 VPU firmware
License:        LicenseRef-CIX-Proprietary
BuildArch:      noarch

%description -n cix-vpu-firmware
Firmware for the Arm Mali video codec (amvx) on CIX Sky1.

%prep
%setup -q -c -T
for d in %{SOURCE0} %{SOURCE1}; do bsdtar -xOf "$d" 'data.tar*' | bsdtar -xf -; done
bsdtar -xf %{SOURCE2} --strip-components=1 '*/firmware-binaries'

%install
install -d %{buildroot}/usr/share/cix/lib %{buildroot}%{_libdir}/pkgconfig
cp -r usr/share/cix/include usr/share/cix/pypi %{buildroot}/usr/share/cix/
for f in usr/share/cix/lib/lib*.so.*.*.*; do
    n=${f##*/}
    install -m 0755 "$f" %{buildroot}/usr/share/cix/lib/
    ln -s "$n" %{buildroot}/usr/share/cix/lib/"${n%.*.*}"
    ln -s "$n" %{buildroot}/usr/share/cix/lib/"${n%%.so.*}.so"
done
for f in usr/lib/aarch64-linux-gnu/pkgconfig/cix-*.pc; do
    sed 's|/usr/lib/aarch64-linux-gnu|%{_libdir}|g' "$f" > %{buildroot}%{_libdir}/pkgconfig/"${f##*/}"
done
install -d %{buildroot}/etc/ld.so.conf.d
echo /usr/share/cix/lib > %{buildroot}/etc/ld.so.conf.d/cix-npu.conf
install -D -m 0644 %{SOURCE3} %{buildroot}/etc/cdi/cix-npu.yaml
install -d %{buildroot}/usr/lib/firmware
install -m 0644 firmware-binaries/*.fwb %{buildroot}/usr/lib/firmware/

%post -p /sbin/ldconfig
%postun -p /sbin/ldconfig

%files
/usr/share/cix
%{_libdir}/pkgconfig/cix-*.pc
/etc/ld.so.conf.d/cix-npu.conf
%config(noreplace) /etc/cdi/cix-npu.yaml

%files -n cix-vpu-firmware
/usr/lib/firmware/*.fwb
