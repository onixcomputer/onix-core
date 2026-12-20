# clan-core users service (clanServices/users/default.nix, clan-core 86d72f39).
#
# Creates the account with its groups, a password hash from the per-user
# artifact user-password-<user> decrypted before users are created
# (neededForUsers), and immutable users on every machine of the service.
#
# Clan also keeps the plaintext password in the generator (file
# user-password, deploy = false, persisted prompt). OnixOS deploys every
# declared secret file, so only the hash is an OnixOS file; the prompt keeps
# Clan's name and the script drops the plaintext after hashing.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let Identity = {
    email | doc "IdP email; empty means <user>@mail.<domain>." | String | default = "",
    groups | doc "IdP groups." | Array String | default = [],
    displayname | doc "Display name; unset means the user name." | String | optional,
  }
  in
  ({
    interface = {
      manifest = {
        name = "onix-core/users",
        description = "User account with groups and a generated or prompted password hash.",
        categories = ["system", "users"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "nixos",
            targets = ["nixos"],
            rationale = "NixOS users.users, users.mutableUsers and sops-nix secrets-for-users, as Clan's users service sets them",
          },
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "the account on an OnixOS systemd host, its password hash from the artifact placed before users are written",
          },
        ],
      },
      roles.default = {
        user
          | doc "Account name. Clan defaults it to the instance name."
          | onix.UnixName
          | optional,
        system_user
          | doc "Create the Unix account (false: identity-only user)."
          | Bool
          | priority -5
          = true,
        prompt
          | doc "Ask for the password when generating instead of generating one."
          | Bool
          | priority -5
          = false,
        groups
          | doc "Additional groups (extraGroups); they must exist on every machine."
          | Array onix.UnixName
          | priority -5
          = [],
        share
          | doc "Same password on every machine (shared artifact)."
          | Bool
          | priority -5
          = false,
        identity
          | doc "IdP identities keyed by IdP instance name, exported as auth.users."
          | { _ : Identity }
          | priority -5
          = {},
        openssh.authorized_keys.keys
          | doc "OpenSSH public keys added to the user's authorized keys."
          | Array onix.NonEmptyString
          | priority -5
          = [],
        openssh.authorized_keys.key_files
          | doc "Files with one OpenSSH public key each, read at build time (store paths)."
          | Array onix.Path
          | priority -5
          = [],
        domain
          | doc "Clan meta.domain (unset in onix-core, so Clan's default), used for default identity emails."
          | onix.NonEmptyString
          | priority -5
          = "clan",
        uid
          | doc "Fixed uid on OnixOS systemd hosts (NixOS takes it from the machine's users configuration). Without one the host allocates it as NixOS does."
          | std.number.Nat
          | optional,
        group
          | doc "Primary group on OnixOS systemd hosts; a group other than users is created (gid allocated as NixOS does)."
          | onix.UnixName
          | priority -5
          = "users",
        shell
          | doc "Login shell on OnixOS systemd hosts."
          | onix.NonEmptyString
          | priority -5
          = "/run/current-system/sw/bin/bash",
        credentials_mode
          | doc "Credential delivery mode: 'artifact (Clan /run/artifacts/...) or 'socket (live onix-creds-agent AF_UNIX socket with zero Clan vars)."
          | credentials.CredentialsMode
          | default
          = 'artifact,
        credentials_socket
          | doc "AF_UNIX socket path for systemd LoadCredential= when credentials_mode == 'socket."
          | credentials.NonStoreSecretPath
          | default
          = "/run/onix-creds/socket",
      },
    },

    impl = fun args =>
      let cfg = args.settings in
      let is_socket = cfg.credentials_mode == 'socket in
      let user = if std.record.has_field "user" cfg then cfg.user else args.instance_name in
      let artifact_name = "user-password-%{user}" in
      let password_cred =
        credentials.bind_credential
          cfg.credentials_mode
          cfg.credentials_socket
          "user-password-hash"
          "/run/artifacts/%{artifact_name}/user-password-hash"
      in
      let unit_ordering = credentials.socket_unit_ordering cfg.credentials_mode ["aspen-vault.service"] [] in
      let machines = if std.record.has_field "machines" args.inventory then args.inventory.machines else {} in
      let machine = if std.record.has_field args.machine_name machines then machines."%{args.machine_name}" else {} in
      let userborn = std.record.has_field "userborn" machine && machine.userborn in
      # Only the hash is an artifact file: OnixOS deploys every declared
      # secret, and Clan never deployed the plaintext password.
      let password_script =
        (
          if cfg.prompt then
            m%"
            password=$(tr -d "\n" < "$prompts"/user-password)
            if [[ -z "$password" ]]; then
              password=$(xkcdpass --numwords 6 --delimiter - --count 1 | tr -d "\n")
            fi
          "%
          else
            m%"
            password=$(xkcdpass --numwords 6 --delimiter - --count 1 | tr -d "\n")
          "%
        )
        ++ "\n"
        ++ m%"
          printf '%s' "$password" | mkpasswd -s | tr -d "\n" > "$out"/user-password-hash
        "%
      in
      let account =
        if cfg.system_user then
          {
            nixos =
              {
                users.users."%{user}" = {
                  isNormalUser = user != "root",
                  extraGroups = cfg.groups,
                  openssh.authorizedKeys = {
                    keys = cfg.openssh.authorized_keys.keys,
                    keyFiles = cfg.openssh.authorized_keys.key_files,
                  },
                },
              }
              & (
                if is_socket then
                  {}
                else
                  {
                    sops.secrets."%{artifact_name}/user-password-hash" = {
                      neededForUsers = true,
                      restartUnits = if userborn then ["userborn.service"] else [],
                    },
                  }
              ),
            host =
              {
                users."%{user}" =
                  {
                    group = cfg.group,
                    extra_groups = cfg.groups,
                    home = if user == "root" then "/root" else "/home/%{user}",
                    shell = cfg.shell,
                    create_home = user != "root",
                    authorized_keys = cfg.openssh.authorized_keys.keys,
                  }
                  & (if is_socket then {} else { hashed_password_file = "/run/artifacts/%{artifact_name}/user-password-hash" })
                  & (if std.record.has_field "uid" cfg then { uid = cfg.uid } else {}),
              }
              & (if cfg.group == "users" then {} else { groups."%{cfg.group}" = {} })
              & (
                if is_socket then
                  let apply_password_nu =
                    m%"
                      let cred_path = ($env.CREDENTIALS_DIRECTORY | path join "user-password-hash")
                      let h = (if ($cred_path | path exists) { open --raw $cred_path | str trim } else { "" })
                      if ($h | is-empty) {
                        let existing = (
                          if ("/etc/shadow" | path exists) {
                            open --raw /etc/shadow
                            | lines
                            | where {|line| $line | str starts-with "%{user}:" }
                            | get -o 0
                            | default ""
                            | split row ":"
                            | get -o 1
                            | default ""
                            | str trim
                          } else {
                            ""
                          }
                        )
                        if ($existing | is-not-empty) and ($existing != "!") and ($existing != "*") and ($existing | str starts-with "$") {
                          print -e "WARN: onix-creds-agent returned empty password credential for %{user} (remote vault peer unreachable); retaining existing /etc/shadow password hash"
                          exit 0
                        }
                        error make { msg: "refusing to apply empty or invalid password hash for %{user} (no valid existing /etc/shadow hash)" }
                      }
                      if not ($h | str starts-with "$") {
                        error make { msg: "refusing to apply empty or invalid password hash for %{user}" }
                      }
                      $"%{user}:($h)\n" | ^/run/current-system/sw/bin/chpasswd -e
                    "%
                  in
                  {
                    files."onixos/apply-%{artifact_name}.nu" = {
                      text = apply_password_nu,
                      mode = "0755",
                    },
                    units."%{artifact_name}.service" = {
                      sections = {
                        Unit =
                          {
                            Description = "Apply password hash for %{user} via onix-creds-agent",
                          }
                          & unit_ordering,
                        Service = {
                          Type = "oneshot",
                          RemainAfterExit = "yes",
                          Restart = "on-failure",
                          RestartSec = "2s",
                          TimeoutStartSec = "30s",
                          LoadCredential = [password_cred.directive],
                          ExecStart = "/run/current-system/sw/bin/nu --no-config-file /etc/onixos/apply-%{artifact_name}.nu",
                        },
                      },
                      wanted_by = ["multi-user.target"],
                    },
                  }
                else
                  {}
              ),
            artifact_wiring =
              if is_socket then
                []
              else
                [
                  onix.artifact_wiring {
                    artifact = artifact_name,
                    file = "user-password-hash",
                    nixos_option = "users.users.%{user}.hashedPasswordFile",
                  },
                ],
          }
          & (
            if is_socket then
              {}
            else
              onix.artifact_declaration {
                name = artifact_name,
                shared = cfg.share,
                files.user-password-hash = onix.artifact_file {},
                prompts = if cfg.prompt then { user-password.description = "Password for %{user}" } else {},
                # Needs xkcdpass and mkpasswd on PATH (Clan runtimeInputs).
                generator_script = password_script,
                description = "Password hash of %{user}",
              }
          )
        else
          {}
      in
      let exports =
        if cfg.identity == {} then
          {}
        else
          {
            exports.auth.users =
              cfg.identity
              |> std.record.map (fun _idp id =>
                {
                  username = user,
                  email = if id.email != "" then id.email else "%{user}@mail.%{cfg.domain}",
                  groups = id.groups,
                  displayname = if std.record.has_field "displayname" id then id.displayname else user,
                }
              ),
          }
      in
      # Clan perMachine: immutable users on every machine of the service.
      { output = { nixos.users.mutableUsers = false } & account & exports },

    tests | not_exported =
      let defaults = interface.roles.default in
      let run = fun instance overrides extra =>
        (
          impl (
            onix.testing.mock_args { service = "users", role_name = 'default, settings = defaults & overrides, instance_name = instance, machine_name = "aspen2" }
            & extra
          )
        ).output
      in
      let out = run "user-brittonr" { user = "brittonr", prompt = true, groups = ["wheel", "docker"] } {} in
      let artifact = out.artifacts.user-password-brittonr in
      let wiring = std.array.first out.artifact_wiring in
      let unprompted = (run "alice" {} {}).artifacts.user-password-alice in
      let identity_only = run "svc" { user = "svc", system_user = false } {} in
      let host_out = (run "user-brittonr" { user = "brittonr", uid = 1555, group = "brittonr", shell = "/run/current-system/sw/bin/fish", groups = ["wheel"], openssh.authorized_keys.keys = ["ssh-ed25519 K b"] } {}).host in
      let sock_out = run "user-brittonr" { user = "brittonr", uid = 1555, group = "brittonr", shell = "/run/current-system/sw/bin/fish", groups = ["wheel"], credentials_mode = 'socket } {} in
      [
        out.nixos.users.mutableUsers == false,
        out.nixos.users.users.brittonr.isNormalUser,
        out.nixos.users.users.brittonr.extraGroups == ["wheel", "docker"],
        out.nixos.users.users.brittonr.openssh.authorizedKeys == { keys = [], keyFiles = [] },
        # Only the hash is deployed, before users exist.
        std.record.fields artifact.files == ["user-password-hash"],
        artifact.files.user-password-hash.secret,
        artifact.files.user-password-hash.mode == "0400",
        out.nixos.sops.secrets."user-password-brittonr/user-password-hash".neededForUsers,
        out.nixos.sops.secrets."user-password-brittonr/user-password-hash".restartUnits == [],
        wiring.nixos_option == "users.users.brittonr.hashedPasswordFile",
        wiring.file == "user-password-hash",
        !(std.record.has_field "value" wiring),
        std.record.has_field "user-password" artifact.prompts,
        std.string.contains "$prompts\"/user-password" artifact.generator_script,
        std.string.contains "mkpasswd -s" artifact.generator_script,
        !artifact.shared,
        # Clan defaults the user to the instance name; no prompt by default.
        (run "alice" {} {}).nixos.users.users.alice.isNormalUser,
        unprompted.prompts == {},
        !(std.string.contains "$prompts" unprompted.generator_script),
        (run "root" {} {}).nixos.users.users.root.isNormalUser == false,
        (run "u" { user = "brittonr", share = true } {}).artifacts.user-password-brittonr.shared,
        (run "u" { user = "brittonr" } { inventory.machines.aspen2.userborn = true }).nixos.sops.secrets."user-password-brittonr/user-password-hash".restartUnits == ["userborn.service"],
        identity_only.nixos == { users.mutableUsers = false },
        !(std.record.has_field "artifacts" identity_only),
        (run "u" { user = "brittonr", identity.main = { groups = ["admins"] } } {}).exports.auth.users.main == { username = "brittonr", email = "brittonr@mail.clan", groups = ["admins"], displayname = "brittonr" },
        # OnixOS systemd host: the same account, its hash read from the placed artifact.
        host_out.users.brittonr.uid == 1555,
        host_out.users.brittonr.group == "brittonr",
        host_out.users.brittonr.home == "/home/brittonr",
        host_out.users.brittonr.extra_groups == ["wheel"],
        host_out.users.brittonr.hashed_password_file == "/run/artifacts/user-password-brittonr/user-password-hash",
        host_out.users.brittonr.authorized_keys == ["ssh-ed25519 K b"],
        host_out.groups == { brittonr = {} },
        !(std.record.has_field "uid" (run "alice" {} {}).host.users.alice),
        !(std.record.has_field "groups" (run "alice" {} {}).host),
        !(std.record.has_field "host" identity_only),
        # Socket mode: zero Clan vars artifacts, LoadCredential via onix-creds-agent.socket.
        !(std.record.has_field "artifacts" sock_out),
        sock_out.artifact_wiring == [],
        !(std.record.has_field "hashed_password_file" sock_out.host.users.brittonr),
        !(std.record.has_field "sops" sock_out.nixos),
        sock_out.host.units."user-password-brittonr.service".sections.Service.LoadCredential == ["user-password-hash:/run/onix-creds/socket"],
        sock_out.host.units."user-password-brittonr.service".sections.Service.Restart == "on-failure",
        sock_out.host.units."user-password-brittonr.service".sections.Service.RestartSec == "2s",
        sock_out.host.units."user-password-brittonr.service".sections.Service.TimeoutStartSec == "30s",
        sock_out.host.units."user-password-brittonr.service".sections.Unit.After == ["aspen-vault.service", "onix-creds-agent.socket"],
        sock_out.host.units."user-password-brittonr.service".sections.Unit.Wants == ["onix-creds-agent.socket"],
        std.string.contains "/etc/shadow" sock_out.host.files."onixos/apply-user-password-brittonr.nu".text,
        std.string.contains "retaining existing /etc/shadow password hash" sock_out.host.files."onixos/apply-user-password-brittonr.nu".text,
        std.string.contains "exit 0" sock_out.host.files."onixos/apply-user-password-brittonr.nu".text,
        credentials.assert_no_dangling_credentials sock_out,
        credentials.assert_zero_clan_vars sock_out,
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
