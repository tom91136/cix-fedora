Name:           cix-nonfree-installer
Version:        %{umd_version}
Release:        %{pkg_release}%{?dist}
Summary:        Installer for the CIX Sky1 VPU driver and proprietary NPU and VPU files
License:        MIT
URL:            https://developer.cixtech.com/userAgreement
Source0:        cix-nonfree-install
Source1:        cix-npu.spec
Source2:        cix-npu.yaml
Source3:        cix-vpu-dkms.spec
BuildArch:      noarch
Requires:       bash bsdtar coreutils curl dnf rpm-build sed

%description
The cix-nonfree-install command downloads the CIX proprietary software and the GPL
VPU driver source from CIX after you accept the CIX agreement, verifies them,
builds RPMs on this machine and installs them. This package contains none of those
downloads.

%install
install -D -m 0755 %{SOURCE0} %{buildroot}%{_bindir}/cix-nonfree-install
install -D -m 0644 -t %{buildroot}%{_datadir}/%{name} %{SOURCE1} %{SOURCE2} %{SOURCE3}

%files
%{_bindir}/cix-nonfree-install
%{_datadir}/%{name}
