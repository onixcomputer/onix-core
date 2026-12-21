{ schema }:
{ lib, ... }:
let
  mkSettings = import ../../lib/mk-settings.nix { inherit lib; };
in
{
  _class = "clan.service";

  manifest = {
    name = "llm-agents";
    description = "LLM coding agents from numtide/llm-agents.nix";
    readme = "Installs terminal-based AI coding agents (pi, claude-code, opencode, etc.)";
    categories = [
      "AI/ML"
      "Development"
    ];
  };

  roles.default = {
    description = "Machine with LLM coding agent tools installed";
    interface = mkSettings.mkInterface schema.default;

    perInstance =
      {
        instanceName ? "llm-agents",
        extendSettings,
        ...
      }:
      {
        nixosModule =
          {
            pkgs,
            inputs,
            lib,
            ...
          }:
          let
            ms = import ../../lib/mk-settings.nix { inherit lib; };
            cfg = extendSettings (ms.mkDefaults schema.default);
            isPrimaryInstance = instanceName == "llm-agents";
            agentPkgs = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
            # llm-agents 4c0e549 ships hermes-agent 0.22.2, which pins
            # prompt-toolkit==3.0.52 and markdown==3.10.2 while nixpkgs has
            # 3.0.53 and 3.10.3. Upstream main relaxes both; drop this once
            # the llm-agents input moves past 0.22.2.
            agentPkgs' = agentPkgs // {
              hermes-agent = agentPkgs.hermes-agent.overridePythonAttrs (old: {
                pythonRelaxDeps = (old.pythonRelaxDeps or [ ]) ++ [
                  "prompt_toolkit"
                  "markdown"
                ];
              });
            };
            researchEndpoints = pkgs.writeText "omp-research-endpoints.json" (
              builtins.toJSON {
                mesh = cfg.ompResearchUrl;
              }
            );
            researchExtension = pkgs.runCommand "omp-research-tools" { } ''
              mkdir -p "$out"
              cp ${./research-tools.ts} "$out/index.ts"
              cp ${./arxiv-multi-search.ts} "$out/arxiv-multi-search.ts"
              cp ${./arxiv-rerank.ts} "$out/arxiv-rerank.ts"
              cp ${./laya-predict.ts} "$out/laya-predict.ts"
              cp ${./laya-batch.ts} "$out/laya-batch.ts"
              cp ${./laya-advisory.ts} "$out/laya-advisory.ts"
              cp ${./laya-failure-triage.ts} "$out/laya-failure-triage.ts"
              cp ${./laya-diff-triage.ts} "$out/laya-diff-triage.ts"
              cp ${./laya-duplicate-check.ts} "$out/laya-duplicate-check.ts"
              cp ${./laya-evidence-match.ts} "$out/laya-evidence-match.ts"
              cp ${./laya-completion-check.ts} "$out/laya-completion-check.ts"
              cp ${./laya-context-rank.ts} "$out/laya-context-rank.ts"
              cp ${./laya-test-relevance.ts} "$out/laya-test-relevance.ts"
              cp ${./laya-issue-route.ts} "$out/laya-issue-route.ts"
              cp ${./laya-review-triage.ts} "$out/laya-review-triage.ts"
              cp ${./laya-requirement-conflict.ts} "$out/laya-requirement-conflict.ts"
              cp ${./laya-evaluate.ts} "$out/laya-evaluate.ts"
              cp ${./laya-watch.ts} "$out/laya-watch.ts"
              cp ${researchEndpoints} "$out/endpoints.json"
              cp ${pkgs.mesh-research.src}/operations.json "$out/operations.json"
            '';
            hasOmp = builtins.elem "omp" cfg.packages;
            rexOsc7501Extension = pkgs.runCommand "omp-rex-osc7501" { } ''
              mkdir -p "$out"
              cp ${./rex-osc7501.ts} "$out/index.ts"
            '';
            rexOsc7501Hook = pkgs.writeShellApplication {
              name = "rex-osc7501-hook";
              runtimeInputs = [
                pkgs.coreutils
                pkgs.gnused
                pkgs.jq
                pkgs.procps
              ];
              text = builtins.readFile ./rex-osc7501-hook.sh;
            };
            claudeRexOsc7501Setup = pkgs.writeShellApplication {
              name = "claude-rex-osc7501-setup";
              runtimeInputs = [
                pkgs.coreutils
                pkgs.jq
              ];
              text = ''
                settings_file="$HOME/.claude/settings.json"
                settings_dir="$(dirname "$settings_file")"
                hook_bin="/run/current-system/sw/bin/rex-osc7501-hook"

                mkdir -p "$settings_dir"
                chmod 0700 "$settings_dir"
                if [ -L "$settings_file" ]; then
                  printf 'claude-rex-osc7501-setup: %s is a symlink; leaving unchanged\n' "$settings_file" >&2
                  exit 0
                fi
                if [ ! -e "$settings_file" ] || [ ! -s "$settings_file" ]; then
                  current="{}"
                else
                  if ! current="$(jq -e 'if type == "object" then . else error("not object") end' "$settings_file" 2>/dev/null)"; then
                    printf 'claude-rex-osc7501-setup: %s is not a valid JSON object; leaving unchanged\n' "$settings_file" >&2
                    exit 0
                  fi
                fi

                updated="$(
                  printf '%s\n' "$current" | jq --arg hook "$hook_bin" '
                    .hooks = (if (.hooks | type) == "object" then .hooks else {} end)
                    | reduce ("UserPromptSubmit", "PreToolUse", "PermissionRequest", "Notification", "Stop") as $ev (
                        .;
                        .hooks[$ev] = (
                          if (.hooks[$ev] | type) == "array" then .hooks[$ev] else [] end
                        )
                        | if any(.hooks[$ev][]; tostring | contains("rex-osc7501-hook")) then
                            .
                          else
                            .hooks[$ev] += [{
                              hooks: [{
                                type: "command",
                                command: ($hook + " --claude " + $ev),
                                timeout: 5
                              }]
                            }]
                          end
                      )
                  '
                )"

                if [ -e "$settings_file" ]; then
                  cur_norm="$(jq -S -c . "$settings_file" 2>/dev/null || true)"
                  new_norm="$(printf '%s\n' "$updated" | jq -S -c .)"
                  if [ "$cur_norm" = "$new_norm" ]; then
                    exit 0
                  fi
                fi

                tmp="$(mktemp "$settings_dir/.settings.json.XXXXXX")"
                trap 'rm -f "$tmp"' EXIT
                chmod 0600 "$tmp"
                printf '%s\n' "$updated" > "$tmp"
                mv -f "$tmp" "$settings_file"
                trap - EXIT
              '';
            };
            codexRexOsc7501Setup = pkgs.writeShellApplication {
              name = "codex-rex-osc7501-setup";
              runtimeInputs = [
                pkgs.coreutils
                pkgs.python3
              ];
              text = ''
                config_file="$HOME/.codex/config.toml"
                config_dir="$(dirname "$config_file")"

                mkdir -p "$config_dir"
                chmod 0700 "$config_dir"
                if [ -L "$config_file" ]; then
                  printf 'codex-rex-osc7501-setup: %s is a symlink; leaving unchanged\n' "$config_file" >&2
                  exit 0
                fi

                python3 - "$config_file" <<'PY'
                import os
                import sys
                import tempfile
                import tomllib

                path = sys.argv[1]
                notify_line = 'notify = ["/run/current-system/sw/bin/rex-osc7501-hook", "--codex"]\n'

                if os.path.exists(path):
                    with open(path, "r", encoding="utf-8") as fh:
                        raw = fh.read()
                else:
                    raw = ""

                if raw.strip():
                    try:
                        parsed = tomllib.loads(raw)
                    except Exception:
                        sys.stderr.write(f"codex-rex-osc7501-setup: {path} is not valid TOML; leaving unchanged\n")
                        sys.exit(0)
                    if "notify" in parsed:
                        sys.exit(0)

                lines = raw.splitlines(keepends=True)
                insert_idx = len(lines)
                for idx, line in enumerate(lines):
                    stripped = line.lstrip()
                    if stripped.startswith("["):
                        insert_idx = idx
                        break

                prefix = "".join(lines[:insert_idx])
                suffix = "".join(lines[insert_idx:])
                if prefix and not prefix.endswith("\n"):
                    prefix += "\n"
                updated = prefix + notify_line + suffix

                # Validate resulting TOML before touching disk.
                parsed_after = tomllib.loads(updated)
                assert parsed_after.get("notify") == ["/run/current-system/sw/bin/rex-osc7501-hook", "--codex"]

                cfg_dir = os.path.dirname(path)
                fd, tmp_path = tempfile.mkstemp(prefix=".config.toml.", dir=cfg_dir)
                try:
                    os.fchmod(fd, 0o600)
                    with os.fdopen(fd, "w", encoding="utf-8") as fh:
                        fh.write(updated)
                    os.replace(tmp_path, path)
                except Exception:
                    try:
                        os.unlink(tmp_path)
                    except OSError:
                        pass
                    raise
                PY
              '';
            };
            geminiRexOsc7501Setup = pkgs.writeShellApplication {
              name = "gemini-rex-osc7501-setup";
              runtimeInputs = [
                pkgs.coreutils
                pkgs.jq
              ];
              text = ''
                settings_file="$HOME/.gemini/settings.json"
                settings_dir="$(dirname "$settings_file")"
                hook_bin="/run/current-system/sw/bin/rex-osc7501-hook"

                mkdir -p "$settings_dir"
                chmod 0700 "$settings_dir"
                if [ -L "$settings_file" ]; then
                  printf 'gemini-rex-osc7501-setup: %s is a symlink; leaving unchanged\n' "$settings_file" >&2
                  exit 0
                fi
                if [ ! -e "$settings_file" ] || [ ! -s "$settings_file" ]; then
                  current="{}"
                else
                  if ! current="$(jq -e 'if type == "object" then . else error("not object") end' "$settings_file" 2>/dev/null)"; then
                    printf 'gemini-rex-osc7501-setup: %s is not a valid JSON object; leaving unchanged\n' "$settings_file" >&2
                    exit 0
                  fi
                fi

                updated="$(
                  printf '%s\n' "$current" | jq --arg hook "$hook_bin" '
                    .hooks = (if (.hooks | type) == "object" then .hooks else {} end)
                    | reduce ("BeforeAgent", "BeforeTool", "Notification", "AfterAgent") as $ev (
                        .;
                        .hooks[$ev] = (
                          if (.hooks[$ev] | type) == "array" then .hooks[$ev] else [] end
                        )
                        | if any(.hooks[$ev][]; tostring | contains("rex-osc7501-hook")) then
                            .
                          else
                            .hooks[$ev] += [{
                              hooks: [{
                                type: "command",
                                command: ($hook + " --gemini " + $ev),
                                timeout: 5000
                              }]
                            }]
                          end
                      )
                  '
                )"

                if [ -e "$settings_file" ]; then
                  cur_norm="$(jq -S -c . "$settings_file" 2>/dev/null || true)"
                  new_norm="$(printf '%s\n' "$updated" | jq -S -c .)"
                  if [ "$cur_norm" = "$new_norm" ]; then
                    exit 0
                  fi
                fi

                tmp="$(mktemp "$settings_dir/.settings.json.XXXXXX")"
                trap 'rm -f "$tmp"' EXIT
                chmod 0600 "$tmp"
                printf '%s\n' "$updated" > "$tmp"
                mv -f "$tmp" "$settings_file"
                trap - EXIT
              '';
            };
            agyRexOsc7501Setup = pkgs.writeShellApplication {
              name = "agy-rex-osc7501-setup";
              runtimeInputs = [
                pkgs.coreutils
                pkgs.jq
              ];
              text = ''
                hooks_file="$HOME/.gemini/config/hooks.json"
                hooks_dir="$(dirname "$hooks_file")"
                hook_bin="/run/current-system/sw/bin/rex-osc7501-hook"

                mkdir -p "$hooks_dir"
                chmod 0700 "$hooks_dir"
                if [ -L "$hooks_file" ]; then
                  printf 'agy-rex-osc7501-setup: %s is a symlink; leaving unchanged\n' "$hooks_file" >&2
                  exit 0
                fi
                if [ ! -e "$hooks_file" ] || [ ! -s "$hooks_file" ]; then
                  current="{}"
                else
                  if ! current="$(jq -e 'if type == "object" then . else error("not object") end' "$hooks_file" 2>/dev/null)"; then
                    printf 'agy-rex-osc7501-setup: %s is not a valid JSON object; leaving unchanged\n' "$hooks_file" >&2
                    exit 0
                  fi
                fi

                updated="$(
                  printf '%s\n' "$current" | jq --arg hook "$hook_bin" '
                    .["rex-osc7501"] = {
                      SessionStart: [{
                        type: "command",
                        command: ($hook + " --antigravity SessionStart"),
                        timeout: 5
                      }],
                      PreInvocation: [{
                        type: "command",
                        command: ($hook + " --antigravity PreInvocation"),
                        timeout: 5
                      }],
                      PreToolUse: [{
                        matcher: "ask_question",
                        hooks: [{
                          type: "command",
                          command: ($hook + " --antigravity PreToolUse"),
                          timeout: 5
                        }]
                      }],
                      PostToolUse: [{
                        matcher: "*",
                        hooks: [{
                          type: "command",
                          command: ($hook + " --antigravity PostToolUse"),
                          timeout: 5
                        }]
                      }],
                      Stop: [{
                        type: "command",
                        command: ($hook + " --antigravity Stop"),
                        timeout: 5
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
            imports = [ (import ./underclass.nix { settings = cfg; }) ];

            # OMP 18.2 requires Bun >=1.4; keep upstream's compiler/runtime pairing.
            # r[impl onix.llm_agents.bun_compiler]
            environment.systemPackages =
              map (name: agentPkgs'.${name}) cfg.packages
              ++ lib.optionals isPrimaryInstance [
                rexOsc7501Hook
                agyRexOsc7501Setup
                claudeRexOsc7501Setup
                codexRexOsc7501Setup
                geminiRexOsc7501Setup
              ]
              ++ lib.optional (builtins.elem "antigravity-cli" cfg.packages) (
                pkgs.writeShellScriptBin "agy-second" ''
                  # Second Antigravity CLI profile: its own config directory and
                  # credential scope, so a different Google account can sign in
                  # without disturbing the primary session.
                  profile="''${AGY_PROFILE_HOME:-$HOME/.agy-second}"
                  mkdir -p -m 700 "$profile/config" "$profile/xdg"
                  export ANTIGRAVITY_CLI_CONFIG_DIR="$profile/config"
                  export XDG_CONFIG_HOME="$profile/xdg"
                  exec ${agentPkgs.antigravity-cli}/bin/agy "$@"
                ''
              );
            # r[impl onix.research-tools.omp]
            system.build = lib.mkMerge [
              (lib.mkIf cfg.ompResearchTools {
                omp-research-tools = researchExtension;
              })
              (lib.mkIf hasOmp {
                omp-rex-osc7501 = rexOsc7501Extension;
              })
            ];
            home-manager.users = lib.mkMerge [
              (lib.mkIf cfg.ompResearchTools {
                ${cfg.ompResearchUser}.home.file.".omp/agent/extensions/research-tools".source = researchExtension;
              })
              (lib.mkIf hasOmp {
                ${cfg.ompResearchUser}.home.file.".omp/agent/extensions/rex-osc7501".source = rexOsc7501Extension;
              })
              (lib.mkIf isPrimaryInstance {
                ${cfg.ompResearchUser} =
                  { lib, ... }:
                  {
                    home = {
                      file.".local/bin/rex-osc7501-hook".source = lib.getExe rexOsc7501Hook;
                      activation = {
                        agyRexOsc7501Setup = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                          run ${lib.getExe agyRexOsc7501Setup} || true
                        '';
                        claudeRexOsc7501Setup = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                          run ${lib.getExe claudeRexOsc7501Setup} || true
                        '';
                        codexRexOsc7501Setup = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                          run ${lib.getExe codexRexOsc7501Setup} || true
                        '';
                        geminiRexOsc7501Setup = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                          run ${lib.getExe geminiRexOsc7501Setup} || true
                        '';
                      };
                    };
                  };
              })
            ];
          };
      };
  };
}
