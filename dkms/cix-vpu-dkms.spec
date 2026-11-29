Name:           cix-vpu-dkms
Version:        %{vpu_version}
Release:        %{pkg_release}%{?dist}
Summary:        CIX Sky1 VPU kernel module (amvx), built with DKMS
License:        GPL-2.0-only
URL:            https://github.com/cixtech/cix_opensource__vpu_driver
Source0:        vpu.tar.gz
BuildArch:      noarch
Requires:       dkms
Requires(post): dkms
Requires(preun): dkms

%description
The Arm Mali video (amvx) kernel module for CIX Sky1 as a DKMS source tree.

%prep
%setup -q -c -T
tar -xf %{SOURCE0} --strip-components=1
grep -rlZ '\bstrncpy(' driver | xargs -0r sed -i 's/\bstrncpy(/strscpy(/g'

%install
install -d %{buildroot}%{_usrsrc}/cix-vpu-driver-%{version}
cp -a driver Makefile %{buildroot}%{_usrsrc}/cix-vpu-driver-%{version}/
sed 's/#MODULE_VERSION#/%{version}/' debian/cix-vpu-driver-dkms.dkms \
    > %{buildroot}%{_usrsrc}/cix-vpu-driver-%{version}/dkms.conf

%post
/usr/lib/dkms/common.postinst cix-vpu-driver %{version}

%preun
dkms remove -m cix-vpu-driver -v %{version} --all --rpm_safe_upgrade

%files
%{_usrsrc}/cix-vpu-driver-%{version}
