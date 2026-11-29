Name:           cix-npu-dkms
Version:        %{npu_version}
Release:        %{pkg_release}%{?dist}
Summary:        CIX Sky1 NPU kernel module (aipu), built with DKMS
License:        GPL-2.0-only
URL:            https://github.com/cixtech/cix_opensource__npu_driver
Source0:        npu.tar.gz
Source1:        70-cix-npu.rules
BuildArch:      noarch
BuildRequires:  systemd-rpm-macros
Requires:       dkms
Requires(post): dkms
Requires(preun): dkms

%description
The ARM China Zhouyi NPU kernel module for CIX Sky1 as a DKMS source tree,
with the udev rule for /dev/aipu.

%prep
%setup -q -c -T
tar -xf %{SOURCE0} --strip-components=1
sed -i 's/^PACKAGE_VERSION=.*/PACKAGE_VERSION="%{version}"/' driver/dkms.conf

%install
install -d %{buildroot}%{_usrsrc}/aipu-%{version}
cp -a driver/. %{buildroot}%{_usrsrc}/aipu-%{version}/
install -D -m 0644 %{SOURCE1} %{buildroot}%{_udevrulesdir}/70-cix-npu.rules

%post
/usr/lib/dkms/common.postinst aipu %{version}

%preun
dkms remove -m aipu -v %{version} --all --rpm_safe_upgrade

%files
%{_usrsrc}/aipu-%{version}
%{_udevrulesdir}/70-cix-npu.rules
