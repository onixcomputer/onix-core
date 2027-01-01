{ settings }:
{
  lib,
  pkgs,
  ...
}:
let
  enabled = settings.onixStackIntegration;
  user = settings.ompResearchUser;
  hasOmp = builtins.elem "omp" settings.packages;
  enforcement = settings.onixStackEnforcement;
  autoRewrite = if settings.onixAutoRewrite then "1" else "0";
  compactThreshold = toString settings.onixCompactionThresholdBytes;
  inherit (settings) mnemedIroh;

  onixAgentHook = pkgs.callPackage ../../pkgs/onix-agent-hook { };

  ompOnixStackExtension = pkgs.runCommand "omp-onix-stack" { } ''
    mkdir -p "$out"
    cp ${./onix-stack/index.ts} "$out/index.ts"
    cp ${./onix-stack/core.ts} "$out/core.ts"
    cp ${./onix-stack/compaction.ts} "$out/compaction.ts"
    cp ${./onix-stack/sockets.ts} "$out/sockets.ts"
  '';

  ompMcpSetup = pkgs.writeShellApplication {
    name = "omp-onix-mcp-setup";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      merge_mcp() {
        local file="$1"
        local mode="$2"
        local dir
        dir="$(dirname "$file")"
        mkdir -p "$dir"
        if [ -L "$file" ]; then
          printf 'omp-onix-mcp-setup: %s is a symlink; leaving unchanged\n' "$file" >&2
          return 0
        fi
        local current="{}"
        if [ -e "$file" ] && [ -s "$file" ]; then
          if ! current="$(jq -e 'if type == "object" then . else error("not object") end' "$file" 2>/dev/null)"; then
            printf 'omp-onix-mcp-setup: %s is not valid JSON; leaving unchanged\n' "$file" >&2
            return 0
          fi
        fi

        local updated
        if [ "$mode" = "omp" ]; then
          updated="$(printf '%s\n' "$current" | jq --arg home "$HOME" '
            .mcpServers = (if (.mcpServers | type) == "object" then .mcpServers else {} end)
            | .mcpServers.mneme = (.mcpServers.mneme // {
                command: ($home + "/.local/bin/mneme"),
                args: ["agent", "mcp", "--session", ($home + "/.config/mneme/omp-session.json"), "--trace-harness", "omp"]
              })
            | .mcpServers.vein = {
                command: ($home + "/.local/bin/vein"),
                args: ["mcp"],
                env: {
                  VEIN_FLEET_INDEX: ($home + "/.cache/vein/onixresearch-fleet-index.json"),
                  KAMACITE_DOMAIN_TYPES_RECEIPT: ($home + "/.cache/vein/fleet-domain-types-receipt.json"),
                  MNEME_PLAYBOOK_PATH: ($home + "/.cache/vein/mneme-playbook-store.json"),
                  VEIN_VALENCE_CACHE: ($home + "/.cache/vein/valence-proof-cache.json")
                }
              }
            | .mcpServers.octet = (.mcpServers.octet // {
                command: ($home + "/.local/bin/cargo-octet"),
                args: ["mcp"],
                env: {
                  OCTET_KAMACITE_RECEIPT: ($home + "/.cache/vein/fleet-domain-types-receipt.json"),
                  OCTET_QUANTITY_RECEIPT: ($home + "/.cache/vein/fleet-quantities-receipt.json")
                }
              })
            | .mcpServers.valence = (.mcpServers.valence // {
                command: ($home + "/.local/bin/valence"),
                args: ["mcp", "--store", ($home + "/.cache/vein/valence-proof-cache")]
              })
            | .mcpServers.lattice = (.mcpServers.lattice // {
                command: ($home + "/.local/bin/lattice"),
                args: ["mcp", "--root", ($home + "/git/OnixResearch")]
              })
            | .mcpServers.noble = (.mcpServers.noble // {
                command: ($home + "/.local/bin/noble-tools"),
                args: ["mcp-server"]
              })
            | if (.mcpServers.wiki == null) then
                .mcpServers.wiki = {
                  command: ($home + "/git/OnixResearch/wiki/integrations/pi/launch.sh"),
                  args: []
                }
              else . end
          ')"
        else
          updated="$(printf '%s\n' "$current" | jq --arg home "$HOME" '
            .mcpServers = (if (.mcpServers | type) == "object" then .mcpServers else {} end)
            | if (.mcpServers.wiki == null) then
                .mcpServers.wiki = {
                  command: ($home + "/git/OnixResearch/wiki/integrations/pi/launch.sh"),
                  args: []
                }
              else . end
          ')"
        fi

        if [ -e "$file" ]; then
          local cur_norm new_norm
          cur_norm="$(jq -S -c . "$file" 2>/dev/null || true)"
          new_norm="$(printf '%s\n' "$updated" | jq -S -c .)"
          if [ "$cur_norm" = "$new_norm" ]; then
            return 0
          fi
        fi

        local tmp
        tmp="$(mktemp "$dir/.mcp.json.XXXXXX")"
        trap 'rm -f "$tmp"' RETURN
        chmod 0600 "$tmp"
        printf '%s\n' "$updated" > "$tmp"
        mv -f "$tmp" "$file"
        trap - RETURN
      }

      merge_mcp "$HOME/.omp/agent/mcp.json" "omp"
      merge_mcp "$HOME/.gemini/config/mcp_config.json" "agy"
    '';
  };

  agyOnixStackSetup = pkgs.writeShellApplication {
    name = "agy-onix-stack-setup";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      hooks_file="$HOME/.gemini/config/hooks.json"
      hooks_dir="$(dirname "$hooks_file")"
      hook_bin="${lib.getExe onixAgentHook}"

      mkdir -p "$hooks_dir"
      chmod 0700 "$hooks_dir"
      if [ -L "$hooks_file" ]; then
        printf 'agy-onix-stack-setup: %s is a symlink; leaving unchanged\n' "$hooks_file" >&2
        exit 0
      fi
      if [ ! -e "$hooks_file" ] || [ ! -s "$hooks_file" ]; then
        current="{}"
      else
        if ! current="$(jq -e 'if type == "object" then . else error("not object") end' "$hooks_file" 2>/dev/null)"; then
          printf 'agy-onix-stack-setup: %s is not valid JSON; leaving unchanged\n' "$hooks_file" >&2
          exit 0
        fi
      fi

      updated="$(
        printf '%s\n' "$current" | jq \
          --arg hook "$hook_bin" \
          --arg enf "${enforcement}" \
          --arg rw "${autoRewrite}" '
          del(.["mneme-session-brief"], .["vein-shift-left"])
          | .["onix-stack"] = {
              SessionStart: [{
                type: "command",
                command: ("ONIX_STACK_ENFORCEMENT=" + $enf + " " + $hook + " --antigravity SessionStart"),
                timeout: 5
              }],
              PreInvocation: [{
                type: "command",
                command: ("ONIX_STACK_ENFORCEMENT=" + $enf + " " + $hook + " --antigravity PreInvocation"),
                timeout: 5
              }],
              PreToolUse: [{
                matcher: "edit_file|write_file|run_command|invoke_subagent|swarm",
                hooks: [{
                  type: "command",
                  command: ("ONIX_STACK_ENFORCEMENT=" + $enf + " ONIX_AUTO_REWRITE=" + $rw + " " + $hook + " --antigravity PreToolUse"),
                  timeout: 5
                }]
              }],
              PostToolUse: [{
                matcher: "edit_file|write_file|run_command",
                hooks: [{
                  type: "command",
                  command: ("ONIX_STACK_ENFORCEMENT=" + $enf + " " + $hook + " --antigravity PostToolUse"),
                  timeout: 5
                }]
              }],
              Stop: [{
                type: "command",
                command: ("ONIX_STACK_ENFORCEMENT=" + $enf + " " + $hook + " --antigravity Stop"),
                timeout: 8
              }]
            }
        '
      )"

      if [ -e "$hooks_file" ]; then
        cur_norm="$(jq -S -c . "$hooks_file" 2>/dev/null || true)"
        new_norm="$(printf '%s\n' "$updated" | jq -S -c .)"
        if [ "$cur_norm" = "$new_norm" ]; then
          exit 0
        fi
      fi

      tmp="$(mktemp "$hooks_dir/.hooks.json.XXXXXX")"
      trap 'rm -f "$tmp"' EXIT
      chmod 0600 "$tmp"
      printf '%s\n' "$updated" > "$tmp"
      mv -f "$tmp" "$hooks_file"
      trap - EXIT
    '';
  };
in
{
  config = lib.mkIf enabled {
    assertions = [
      {
        assertion = builtins.elem enforcement [
          "advisory"
          "hybrid"
          "strict"
        ];
        message = "llm-agents: onixStackEnforcement must be one of advisory, hybrid, or strict.";
      }
    ];

    environment.systemPackages = [
      onixAgentHook
      ompMcpSetup
      agyOnixStackSetup
    ];

    system.build = lib.mkMerge [
      {
        onix-agent-hook = onixAgentHook;
      }
      (lib.mkIf hasOmp {
        omp-onix-stack = ompOnixStackExtension;
      })
    ];

    home-manager.users.${user} =
      { lib, ... }:
      {
        home = {
          file = lib.mkMerge [
            {
              ".local/bin/onix-agent-hook" = {
                source = lib.getExe onixAgentHook;
                force = true;
              };
            }
            (lib.mkIf hasOmp {
              ".omp/agent/extensions/onix-stack" = {
                source = ompOnixStackExtension;
                force = true;
              };
            })
          ];
          sessionVariables = {
            ONIX_STACK_ENFORCEMENT = enforcement;
            ONIX_AUTO_REWRITE = autoRewrite;
            ONIX_COMPACTION_THRESHOLD_BYTES = compactThreshold;
          };
          activation = {
            mnemeScopesSync = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              run ${lib.getExe onixAgentHook} sync-scopes || true
            '';
            ompOnixMcpSetup = lib.hm.dag.entryAfter [ "mnemeScopesSync" ] ''
              run ${lib.getExe ompMcpSetup} || true
            '';
            agyOnixStackSetup = lib.hm.dag.entryAfter [ "mnemeScopesSync" ] ''
              run ${lib.getExe agyOnixStackSetup} || true
            '';
          };
        };

        systemd.user.services.mnemed = {
          Unit = {
            Description = "Mneme Persistent Multi-Client Epistemic Memory Daemon (mnemed)";
            After = [ "default.target" ];
          };
          Service = {
            Type = "simple";
            ExecStart =
              "/home/${user}/.local/bin/mneme daemon serve"
              + " --session /home/${user}/.config/mneme/mnemed-session.json"
              + " --socket %t/mneme/mnemed.sock"
              + " --trace-log /home/${user}/.cache/mneme/mcp-trace.jsonl"
              + " --trace-harness mnemed"
              + lib.optionalString mnemedIroh " --iroh --iroh-scope project:onixresearch";
            Restart = "on-failure";
            RestartSec = 2;
          };
          Install = {
            WantedBy = [ "default.target" ];
          };
        };
      };
  };
}
