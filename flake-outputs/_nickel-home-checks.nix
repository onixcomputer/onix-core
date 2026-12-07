{
  self,
  pkgs,
  lib,
  system,
  ...
}:
let
  base = ../inventory/home-profiles/brittonr/base;
  fixture = base + "/fixtures";
  fixtureHome = self.inputs.home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    extraSpecialArgs = {
      inputs = self.inputs // {
        inherit self;
      };
      sshNickelFile = fixture + "/valid-ssh-host.ncl";
    };
    modules = [
      (base + "/ssh.nix")
      {
        home.username = "fixture";
        home.homeDirectory = "/home/fixture";
        home.stateVersion = "26.05";
      }
    ];
  };
  fixtureConfig = fixtureHome.config.home.file.".ssh/config".source;
in
{
  checks = lib.optionalAttrs (system == "x86_64-linux") {
    brittonr-nickel-home-mime =
      pkgs.runCommand "brittonr-nickel-home-mime"
        {
          nativeBuildInputs = [
            pkgs.nickel
            pkgs.jq
          ];
        }
        ''
          nickel export --format json ${base}/fixtures/valid-mime.ncl > "$TMPDIR/valid.json"
          jq -e '
            .flatMimeApps == {
              "image/png": ["org.gnome.gThumb.desktop"],
              "image/svg+xml": ["org.gnome.gThumb.desktop"],
              "x-scheme-handler/https": ["librewolf.desktop"]
            }
          ' "$TMPDIR/valid.json" >/dev/null

          for bad in ${base}/fixtures/invalid-mime-key.ncl ${base}/fixtures/invalid-mime-duplicate.ncl; do
            if nickel export --format json "$bad" > /dev/null 2> "$TMPDIR/invalid.log"; then
              echo "expected MIME fixture to fail: $bad" >&2
              exit 1
            fi
          done
          touch "$out"
        '';

    brittonr-nickel-home-ssh =
      pkgs.runCommand "brittonr-nickel-home-ssh"
        {
          nativeBuildInputs = [
            pkgs.nickel
            pkgs.openssh
            pkgs.python3
          ];
        }
        ''
          export HOME="$TMPDIR/home"
          mkdir -p "$HOME"
          nickel export --format json ${base}/fleet.ncl > "$TMPDIR/fleet.json"
          python - ${fixtureConfig} "$TMPDIR/fleet.json" <<'PY'
          import json
          import os
          from pathlib import Path
          import subprocess
          import sys

          def resolve(host):
              result = subprocess.run(
                  ['ssh', '-G', '-T', '-F', sys.argv[1], host],
                  text=True, capture_output=True, check=True,
              )
              return dict(line.split(None, 1) for line in result.stdout.splitlines())

          expected = {
              'hostname': 'fixture.example.test',
              'user': 'fixture-user',
              'addkeystoagent': 'ask',
              'compression': 'no',
              'forwardagent': 'no',
          }
          fixture = resolve('fixture-ssh')
          fallback = resolve('unmatched.example.test')
          actual = {key: fixture[key] for key in expected}
          default_keys = (
              'addkeystoagent', 'compression', 'forwardagent', 'serveraliveinterval',
              'serveralivecountmax', 'controlmaster', 'controlpersist', 'controlpath',
          )
          defaults = {key: fallback[key] for key in default_keys}
          print(json.dumps({'host': actual, 'defaults': defaults}, indent=2))
          assert actual == expected
          assert defaults['addkeystoagent'] in ('yes', 'true')
          assert defaults['compression'] == 'yes'
          assert defaults['forwardagent'] == 'yes'
          # Roaming resilience and multiplexing for every connection.
          assert defaults['serveraliveinterval'] == '30'
          assert defaults['serveralivecountmax'] == '3'
          assert defaults['controlmaster'] == 'auto'
          assert defaults['controlpersist'] == '600'
          # ssh expands ~ from the passwd entry, not $HOME.
          assert '/.ssh/control/' in defaults['controlpath']

          # Fleet hosts route over their pinned Tailscale address ahead of the
          # generated tailscale_hosts aliases, and verify the host key under a
          # route-independent name.
          fleet = json.loads(Path(sys.argv[2]).read_text())['hosts']
          routes = {}
          for name, host in fleet.items():
              resolved = resolve(name)
              routes[name] = {key: resolved[key] for key in ('hostname', 'hostkeyalias', 'user')}
              assert resolved['hostname'] == host['tailscaleIp'], (name, resolved['hostname'])
              assert resolved['hostkeyalias'] == host['hostKeyAlias'], (name, resolved['hostkeyalias'])
          assert routes['aspen3']['user'] == 'root'
          assert routes['britton-desktop']['user'] == 'brittonr'
          Path(os.environ['out']).write_text(
              json.dumps({'host': actual, 'defaults': defaults, 'fleet': routes})
          )
          PY
        '';
  };
}
