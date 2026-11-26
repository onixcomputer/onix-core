{ pkgs, ... }:
let
  mountPoint = "/mnt/usb4-nvme";
  filesystemUuid = "a47086f0-54df-4a9e-afec-94d06ad7e41b";
  storageTarget = "aspen3-usb-nvme.target";
  mountUnit = "mnt-usb4\\x2dnvme.mount";
  rustfsDirectory = "${mountPoint}/rustfs-cluster";
  cacheDirectory = "${mountPoint}/kache-nix/user-brittonr";
  storageServices = [
    "rustfs"
    "kache-rustfs"
    "celld"
    "celld-site"
    "celld-site-storage-provision"
    "celld-site-ingress"
  ];
  compilerWrapper = import ../inventory/home-profiles/brittonr/kache/lib/rustc-wrapper.nix {
    inherit pkgs;
    inherit (pkgs) lib;
    configPath = "/etc/kache-rustfs/config.toml";
  };
  workspaceWrapper = pkgs.writeShellScript "optional-nvme-workspace-wrapper" ''
    exec "$@" --cfg optional_nvme_workspace
  '';
  workspaceSource = pkgs.writeText "optional-nvme-workspace.rs" ''
    #[cfg(optional_nvme_workspace)]
    fn main() { println!("workspace-wrapped"); }
    #[cfg(not(optional_nvme_workspace))]
    fn main() { std::process::exit(17); }
  '';
in
pkgs.testers.runNixOSTest {
  name = "aspen3-optional-nvme";

  nodes.machine =
    {
      config,
      lib,
      pkgs,
      utils,
      ...
    }:
    let
      storagePolicy = import ../machines/aspen3/optional-usb-nvme.nix {
        inherit
          config
          lib
          pkgs
          utils
          ;
      };
    in
    {
      imports = [ storagePolicy ];
      # qemu-vm replaces ordinary fileSystems; retain the production declaration
      # in its VM-specific filesystem set as well, without copying its policy.
      virtualisation.fileSystems = storagePolicy.fileSystems;
      virtualisation.graphics = false;
      virtualisation.memorySize = 1024;
      boot.kernelModules = [ "loop" ];
      environment.systemPackages = [
        pkgs.e2fsprogs
        pkgs.util-linux
        pkgs.rustc
        compilerWrapper
      ];
      users.groups.rustfs = { };
      users.users.rustfs = {
        isSystemUser = true;
        group = "rustfs";
      };
      users.users.brittonr.isNormalUser = true;

      # Minimal real writers exercise the production policy without requiring the
      # distributed application cluster. Their files must exist only on the NVMe.
      systemd.services = lib.genAttrs storageServices (
        name:
        let
          directory =
            if name == "rustfs" then
              rustfsDirectory
            else if name == "kache-rustfs" then
              cacheDirectory
            else
              mountPoint;
        in
        {
          wantedBy = [ "multi-user.target" ];
          script = ''
            printf '%s\n' ${lib.escapeShellArg name} > ${lib.escapeShellArg "${directory}/${name}.data"}
          '';
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          }
          // lib.optionalAttrs (name == "rustfs") {
            User = "rustfs";
            Group = "rustfs";
            ReadWritePaths = [ rustfsDirectory ];
          }
          // lib.optionalAttrs (name == "kache-rustfs") {
            User = "brittonr";
            Group = "users";
            ReadWritePaths = [ cacheDirectory ];
          };
        }
      );
      systemd.tmpfiles.settings = {
        "10-rustfs".${rustfsDirectory}.d = {
          mode = "0700";
          user = "rustfs";
          group = "rustfs";
        };
        "10-kache-rustfs".${cacheDirectory}.d = {
          mode = "0700";
          user = "brittonr";
          group = "users";
        };
      };
      specialisation.storage-policy-refresh.configuration.systemd.services =
        lib.genAttrs storageServices
          (_: {
            environment.OPTIONAL_NVME_TEST_GENERATION = "refresh";
          });
    };

  testScript = ''
    import shlex

    target = ${builtins.toJSON storageTarget}
    mount_unit = ${builtins.toJSON mountUnit}
    services = ${builtins.toJSON storageServices}
    mount_point = ${builtins.toJSON mountPoint}
    rustfs_directory = ${builtins.toJSON rustfsDirectory}
    cache_directory = ${builtins.toJSON cacheDirectory}

    def assert_offline():
        for name in services:
            machine.fail(f"systemctl is-active --quiet {name}.service")
        machine.fail(f"findmnt --mountpoint {mount_point}")
        machine.fail(f"test -e {rustfs_directory}")
        machine.fail(f"test -e {cache_directory}")

    def stop_storage():
        machine.succeed(f"systemctl stop {target}")
        assert_offline()
        machine.succeed("systemctl reset-failed")

    machine.wait_for_unit("multi-user.target")
    machine.succeed("systemctl is-system-running")
    assert_offline()

    # No managed daemon: the production wrapper must compile real code without
    # trying to read a Kache config, launch a daemon, or create NVMe cache state.
    machine.succeed("printf 'fn main() { println!(\"nvme-optional-ok\"); }\\n' > /tmp/probe.rs")
    machine.succeed("cargo-rustc-kache-wrapper $(command -v rustc) /tmp/probe.rs -o /tmp/probe")
    assert machine.succeed("/tmp/probe").strip() == "nvme-optional-ok"
    assert_offline()
    machine.fail("pgrep -x kache")

    machine.fail(f"systemctl start {target}")
    stop_storage()

    # All formatting is confined to fresh image files inside this disposable VM.
    machine.succeed("truncate -s 128M /tmp/expected.img /tmp/wrong.img")
    machine.succeed("mkfs.ext4 -q -U ${filesystemUuid} /tmp/expected.img")
    machine.succeed("mkfs.ext4 -q -U 11111111-1111-1111-1111-111111111111 /tmp/wrong.img")
    expected_device = machine.succeed("losetup --find --show /tmp/expected.img").strip()
    machine.succeed("udevadm settle")
    machine.succeed("test -b /dev/disk/by-uuid/${filesystemUuid}")
    # Updating service units with the drive present must not opt into storage.
    machine.succeed("/run/current-system/specialisation/storage-policy-refresh/bin/switch-to-configuration test")
    assert_offline()
    machine.fail(f"systemctl is-active --quiet {target}")

    machine.succeed(f"mkdir -p {mount_point}")
    machine.succeed(f"mount -o loop /tmp/wrong.img {mount_point}")
    machine.fail(f"systemctl start {target}")
    stop_storage()
    machine.succeed("mkdir /mnt/wrong-observation; mount -o loop,ro /tmp/wrong.img /mnt/wrong-observation")
    machine.fail("test -e /mnt/wrong-observation/rustfs-cluster")
    machine.fail("test -e /mnt/wrong-observation/kache-nix")
    machine.succeed("umount /mnt/wrong-observation")

    machine.succeed(f"mkdir -p {mount_point}")
    machine.succeed(f"mount -o ro {shlex.quote(expected_device)} {mount_point}")
    machine.fail(f"systemctl start {target}")
    stop_storage()

    machine.succeed(f"systemctl start {target}")
    machine.wait_for_unit(target)
    for name in services:
        machine.succeed(f"systemctl is-active --quiet {name}.service")
    assert machine.succeed(f"stat -c '%a %U %G' {rustfs_directory}").strip() == "700 rustfs rustfs"
    assert machine.succeed(f"stat -c '%a %U %G' {cache_directory}").strip() == "700 brittonr users"
    assert machine.succeed(f"cat {rustfs_directory}/rustfs.data").strip() == "rustfs"
    assert machine.succeed(f"cat {cache_directory}/kache-rustfs.data").strip() == "kache-rustfs"
    # A real Cargo workspace wrapper changes the compiled program while the
    # managed cache unit is active, so this must bypass Kache before its RPC.
    machine.succeed("RUSTC_WORKSPACE_WRAPPER=${workspaceWrapper} cargo-rustc-kache-wrapper ${workspaceWrapper} $(command -v rustc) ${workspaceSource} -o /tmp/workspace-probe")
    assert machine.succeed("/tmp/workspace-probe").strip() == "workspace-wrapped"
    stop_storage()

    # A clean stop keeps the application data on the external filesystem, not
    # in the internal directory exposed underneath the now-absent mount.
    machine.succeed(f"mount -o ro {shlex.quote(expected_device)} /mnt/wrong-observation")
    assert machine.succeed("cat /mnt/wrong-observation/rustfs-cluster/rustfs.data").strip() == "rustfs"
    machine.succeed("umount /mnt/wrong-observation")

    machine.succeed(f"systemctl start {target}")
    machine.succeed(f"systemctl stop {shlex.quote(mount_unit)}")
    machine.wait_until_fails(f"systemctl is-active --quiet {target}")
    assert_offline()
  '';
}
