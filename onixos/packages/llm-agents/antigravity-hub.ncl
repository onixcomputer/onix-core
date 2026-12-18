# Native Zero-Nix Mantle recipe for Google Antigravity Desktop (`antigravity`).
#
# Extracts upstream `Antigravity.tar.gz` into `$out/share/antigravity`, patches
# Electron + crashpad + bundled shared libraries with pinned GTK3/Wayland/Mesa/
# NSS/PipeWire/libsecret/libglvnd RPATHs, installs desktop/icon metadata, and
# wraps `$out/bin/antigravity` with full GIO/GDK-Pixbuf/GSettings/LD_LIBRARY_PATH
# runtime wiring so Electron launches cleanly under niri (zero Nix required).
#
# Build directly on zero-Nix OnixOS without Nix:
#   mantle --nix-compat build onixos/packages/llm-agents/antigravity-hub.ncl
let L = import "lib.ncl" in
let meta = (import "versions.ncl").packages."antigravity-hub" in
let fod_name = "antigravity-hub-%{meta.version}-src.tar.gz" in
let src = L.fetchurl {
  name = fod_name,
  url = meta.url,
  hash = meta.hash,
}
in
let tc = L.toolchain in

let gtk3 = "/nix/store/r6azrvmzvvmcx9k74crac9kpqirnr9qf-gtk+3-3.24.52" in
let dconf_lib = "/nix/store/hpj1833w18rih4aaaykq4s0r27jq7zlz-dconf-0.49.0-lib" in
let librsvg = "/nix/store/vk1sjjryqz8k7d6q4fw2hfbfn0lz6vpc-librsvg-2.62.3" in
let gsettings_schemas = "/nix/store/cwaxgdj59phlv6hc6rfqfd7m3hdxvjly-gsettings-desktop-schemas-50.1" in

let electron_lib_pkgs = [
  "/nix/store/4kj51k0kzrbwx5m4h3fpjkkl5wc2gdbd-alsa-lib-1.2.16.1",
  "/nix/store/f071zdsvhigzjm4c4xk4chvpfmkl0cvd-at-spi2-core-2.60.6",
  "/nix/store/3jf4p2dcb16lvj1q6jc595qwn6gf8ppk-cairo-1.18.4",
  "/nix/store/w8r5qi0wrca9ia83z3q0dvhp15xx3jsn-cups-2.4.19-lib",
  "/nix/store/xj28m1zm1qn3a0zjlvwcz0v4jlg0csi8-dbus-1.16.2-lib",
  "/nix/store/7rx5im6jbgyfhrl0lc0kyxd9yf14rdxc-expat-2.9.0",
  "/nix/store/p3y4rk4gjnhs80339qq7jixjbhplqc16-fontconfig-2.18.3-lib",
  "/nix/store/zj7yb55h1zpmxmw6dp817n6y0370wji0-freetype-2.14.3",
  "/nix/store/65khvcs7vbw9xgaydwlxizafgpvl7iga-gdk-pixbuf-2.44.8",
  "/nix/store/ddqbzpn77xmi900rj1a7wy8b5lbwm4ay-glib-2.88.3",
  gtk3,
  "/nix/store/wny32h9l38jf8qw8rhhjfak9zbcgwkym-harfbuzz-14.5.1",
  "/nix/store/f5bymphw4ci3j34w3iw63v32pqpkxkjf-libdrm-2.4.134",
  "/nix/store/k274l0cbb88vbfgfq2kr289pb6i2v413-libepoxy-1.5.10",
  "/nix/store/wwfxbskbriy9w5cyabx4z2sdak6n6jvs-libglvnd-1.7.0",
  "/nix/store/hf9wcn7jhcynf4ihndzbscbknx97in30-libnotify-0.8.8",
  "/nix/store/ls0is10lli2hdyzqfp6kqfj1mvcpmkd7-libpulseaudio-17.0",
  "/nix/store/7km66b7savmk626jgwfaca35kck4jvwm-libsecret-0.21.7",
  "/nix/store/b1l7xgbsd30sxxyg4ky013j2y4m4xrww-mesa-libgbm-26.1.3",
  "/nix/store/d6ygipmny4pw7h61b255yafbnvqjbmnx-libx11-1.8.14",
  "/nix/store/d5dsf0h0r0fpi48rgvi7hmnac3mzj2s8-libxcb-1.17.0",
  "/nix/store/a4g87k8a55dj4pp8g03wjy04aighrfa4-libxcomposite-0.4.7",
  "/nix/store/12c7cfgyy0mrwya6vizqs6bzfvp4fgdc-libxcursor-1.2.3",
  "/nix/store/x0mrv10p8wk6h8znq6fkn6rgkgdwbgr3-libxdamage-1.1.7",
  "/nix/store/0c701ppqas1m3ldi0l7yzgbjqzc4i0xa-libxext-1.3.7",
  "/nix/store/nmazql7qnldjj5bwaldiyaw2hgbz7aha-libxfixes-6.0.2",
  "/nix/store/3wp2a2rafjwa3amvbp66l9l529a7sbg9-libxi-1.8.4",
  "/nix/store/mp9krn4yrm1hwh657y1aa2jv0x97fbin-libxkbcommon-1.13.2",
  "/nix/store/rn85i5gfri2zsalrvbcihqbb4g84sbsq-libxrandr-1.5.5",
  "/nix/store/nrqgpz0cvlyd3kxl8sd858yn01l3l001-libxrender-0.9.13",
  "/nix/store/wbikdcgx3q49lbvlcgscg0bb8xdkaiz7-nspr-4.40",
  "/nix/store/a5diwsvrwyx715bb1i8hgbji0wyinpsc-nss-3.112.5",
  "/nix/store/ki2kvwrf412v6dpvawn981qkljgkp6zz-pango-1.57.1",
  "/nix/store/wfi1i34azyilqvh1q74fbr0p5rc78fmq-pipewire-1.6.9",
  "/nix/store/avshcbcrykiffn4vlhmz848ab69wbp9n-systemd-262",
  "/nix/store/8vz293r6dqfci9p6m955yziz2agxx990-wayland-1.26.0",
]
in
let rpath_str =
  ([tc.glibc, tc.gcc_lib] @ electron_lib_pkgs)
  |> std.array.map (fun p => "%{p}/lib")
  |> std.string.join ":"
in

L.mkDerivation {
  name = "antigravity-hub-%{meta.version}",
  inputs = [src, tc.bash, dconf_lib, librsvg, gsettings_schemas] @ electron_lib_pkgs,
  script = m%"
    src_file=""
    for cand in "$NIX_STORE"/*-%{fod_name}; do
      if [ -f "$cand" ]; then
        src_file="$cand"
        break
      fi
    done
    if [ -z "$src_file" ]; then
      echo "antigravity-hub: source tarball %{fod_name} not mounted in $NIX_STORE" >&2
      exit 1
    fi

    $BB mkdir -p "$out/share/antigravity" "$out/share/applications" "$out/bin"
    $BB tar -xzf "$src_file" --strip-components=1 -C "$out/share/antigravity"

    if [ ! -f "$out/share/antigravity/antigravity" ]; then
      echo "antigravity-hub: extracted tarball missing antigravity binary" >&2
      $BB ls -la "$out/share/antigravity" >&2
      exit 1
    fi

    FULL_RPATH="\$ORIGIN:$out/share/antigravity:%{rpath_str}:/run/opengl-driver/lib"

    for bin_cand in \
      "$out/share/antigravity/antigravity" \
      "$out/share/antigravity/chrome_crashpad_handler" \
      "$out/share/antigravity/chrome-sandbox"; do
      if [ -f "$bin_cand" ]; then
        "$PATCHELF" \
          --set-interpreter "%{tc.glibc}/lib/ld-linux-x86-64.so.2" \
          --set-rpath "$FULL_RPATH" \
          "$bin_cand"
      fi
    done

    for so_cand in "$out/share/antigravity"/*.so "$out/share/antigravity"/*.so.*; do
      if [ -f "$so_cand" ] && [ ! -L "$so_cand" ]; then
        "$PATCHELF" --set-rpath "$FULL_RPATH" "$so_cand" || true
      fi
    done

    for icon_cand in \
      "$out/share/antigravity/resources/app/resources/linux/code.png" \
      "$out/share/antigravity/resources/app/out/media/code-icon.png" \
      "$out/share/antigravity/resources/app/icon.png"; do
      if [ -f "$icon_cand" ]; then
        $BB mkdir -p "$out/share/icons/hicolor/512x512/apps"
        $BB cp "$icon_cand" "$out/share/icons/hicolor/512x512/apps/antigravity.png"
        break
      fi
    done

    $BB cat > "$out/share/applications/antigravity-hub.desktop" <<'EOF'
[Desktop Entry]
Categories=Development;
Comment=Manage multiple autonomous agents across independent projects
Exec=antigravity %U
Icon=antigravity
MimeType=x-scheme-handler/antigravity;
Name=Antigravity
StartupWMClass=Antigravity
Type=Application
EOF

    $BB cat > "$out/bin/antigravity" <<EOF
#!%{tc.bash}/bin/bash -e
GIO_EXTRA_MODULES=\${GIO_EXTRA_MODULES:+':'\$GIO_EXTRA_MODULES':'}
GIO_EXTRA_MODULES=\${GIO_EXTRA_MODULES/':''%{dconf_lib}/lib/gio/modules'':'/':'}
GIO_EXTRA_MODULES='%{dconf_lib}/lib/gio/modules'\$GIO_EXTRA_MODULES
GIO_EXTRA_MODULES=\${GIO_EXTRA_MODULES#':'}
GIO_EXTRA_MODULES=\${GIO_EXTRA_MODULES%':'}
export GIO_EXTRA_MODULES
export GDK_PIXBUF_MODULE_FILE='%{librsvg}/lib/gdk-pixbuf-2.0/2.10.0/loaders.cache'
export XDG_DATA_DIRS=\${XDG_DATA_DIRS-'/run/current-system/sw/share:/usr/local/share/:/usr/share/'}
for d in \
  '%{gtk3}/share/gsettings-schemas/gtk+3-3.24.52' \
  '%{gsettings_schemas}/share/gsettings-schemas/gsettings-desktop-schemas-50.1' \
  '$out/share'; do
  XDG_DATA_DIRS=\${XDG_DATA_DIRS:+':'\$XDG_DATA_DIRS':'}
  XDG_DATA_DIRS=\${XDG_DATA_DIRS/':'"\$d"':'/':'}
  XDG_DATA_DIRS="\$d"\$XDG_DATA_DIRS
  XDG_DATA_DIRS=\${XDG_DATA_DIRS#':'}
  XDG_DATA_DIRS=\${XDG_DATA_DIRS%':'}
done
export XDG_DATA_DIRS
export LD_LIBRARY_PATH="$out/share/antigravity:%{rpath_str}:/run/opengl-driver/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
exec "$out/share/antigravity/antigravity" "\$@"
EOF
    $BB chmod 0755 "$out/bin/antigravity"
  "%,
}
