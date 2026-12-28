%global upstream @UPSTREAM@
# Keep debug information within the memory budget for the Turso build.
%global rustflags_debuginfo 1

Name:           openergo
Version:        @VERSION@
Release:        1%{?dist}
Summary:        Keyboard and mouse usage tracker and break reminders
# GPL-3.0-only for Openergo, plus statically linked dependencies.
# Select MIT or Apache-2.0 where offered. See LICENSE.dependencies.
License:        GPL-3.0-only AND Apache-2.0 AND BSD-3-Clause AND ISC AND MIT AND MPL-2.0 AND Unicode-3.0 AND Zlib
URL:            https://github.com/wpbrown/openergo
Source0:        %{name}-%{upstream}.tar.gz
Source1:        %{name}-%{upstream}-vendor.tar.zst
ExclusiveArch:  x86_64

BuildRequires:  rust >= 1.90
BuildRequires:  cargo
BuildRequires:  rust-packaging
BuildRequires:  gcc gcc-c++ make
BuildRequires:  pkgconf-pkg-config alsa-lib-devel systemd-devel
BuildRequires:  systemd-rpm-macros
Requires:       systemd systemd-udev kmod
Requires(post): systemd systemd-udev kmod
Requires(preun): systemd
Requires(postun): systemd

%description
Openergo tracks input activity locally and suggests breaks. It can also
generate clicks when the pointer rests, with administrator authorization.
Includes the system service, opt-in user service and command-line monitor.

%prep
%autosetup -n %{name}-%{upstream} -a 1

# Preserve the project rustflags when adding the offline source configuration.
echo >> .cargo/config.toml
cat extra-config.toml >> .cargo/config.toml

%build
export CARGO_NET_OFFLINE=true
export RUSTFLAGS="%{build_rustflags} --cfg tokio_unstable"
rustc --version
cargo build --release --frozen -p openergo-server -p openergo-client -p openergo-cli

%cargo_vendor_manifest
%cargo_license_summary
%{cargo_license} > LICENSE.dependencies

# cfg_block uses license-file instead of an SPDX expression.
sed -i 's/^: cfg_block v0.1.1$/Apache-2.0: cfg_block v0.1.1/' LICENSE.dependencies

%install
make stage DESTDIR="%{buildroot}" PREFIX="%{_prefix}"
install -Dm644 docs/fedora-install.md %{buildroot}%{_docdir}/%{name}/fedora-install.md

%check
for bin in openergo openergo-server openergo-client; do
    LD_BIND_NOW=1 "%{buildroot}%{_bindir}/$bin" --help
done

%post
%systemd_post openergo.socket openergo.service

# RPM handles sysusers. The transaction's deferred udev reload may still
# be pending, and a reload alone misses an existing node.
if [ -d /run/systemd/system ] && systemctl is-active --quiet systemd-udevd.service; then
    systemd-sysusers openergo.conf || exit 1
    if ! udevadm control --reload-rules ||
       ! modprobe uinput ||
       ! udevadm trigger --action=add --subsystem-match=misc --sysname-match=uinput --settle ||
       [ ! -c /dev/uinput ]; then
        echo "openergo: could not prepare /dev/uinput. Dwell clicking may be unavailable." >&2
    fi
fi

%preun
%systemd_preun openergo.socket openergo.service

%postun
%systemd_postun_with_restart openergo.socket openergo.service

%files
%license LICENSE LICENSE.dependencies cargo-vendor.txt
%{_bindir}/openergo
%{_bindir}/openergo-server
%{_bindir}/openergo-client
%{_unitdir}/openergo.service
%{_unitdir}/openergo.socket
%{_userunitdir}/openergo-client.service
%{_udevrulesdir}/70-openergo-uinput.rules
%{_modulesloaddir}/openergo.conf
%{_sysusersdir}/openergo.conf
%config(noreplace) %{_sysconfdir}/openergo.toml
%{_docdir}/%{name}/
%{_mandir}/man1/openergo.1*
%{_mandir}/man1/openergo-client.1*
%{_mandir}/man1/openergo-server.1*

%changelog
* Mon Dec 28 2026 Will Brown <opensource@rebeagle.com> - 0.4.1-1
- Update to 0.4.1.

* Sun Dec 20 2026 Will Brown <opensource@rebeagle.com> - 0.3.2-1
- Package the server, user client and command-line monitor together.
