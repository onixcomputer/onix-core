# Fish shell utility functions and interactive init.
#
# Returns a record of named sections. The Nix wrapper joins them
# into programs.fish.interactiveShellInit.
let fleet_hosts = std.string.join " " (std.record.fields (import "./fleet.ncl").hosts) in
{
  functions
    | { _ : String }
    | doc "Fish function definitions keyed by name"
    = {
      zj = m%"
        function zj
          if set -q ZELLIJ
            echo "Already in a zellij session. Exit first or use Ctrl+o,d to detach."
            return 1
          end

          if test -f .envrc
            set -l direnv_export (direnv export fish 2>/dev/null)
            if test $status -eq 0
              eval $direnv_export
            end
          end

          set -l session_name
          if set -q ZELLIJ_SESSION_NAME; and test -n "$ZELLIJ_SESSION_NAME"
            set session_name $ZELLIJ_SESSION_NAME
          else
            set session_name (basename $PWD | string replace -a '.' '_')
            if test -z "$session_name"
              set session_name "main"
            end
          end

          echo "Attaching to session: $session_name"
          zellij attach --create "$session_name"
        end
      "%,

      _clip_copy = m%"
        function _clip_copy --description 'Copy stdin to the clipboard: Wayland/macOS plus OSC 52 when inside Rex'
          set -l tmp (mktemp)
          cat > "$tmp"
          set -l copied 0
          if set -q WAYLAND_DISPLAY; and command -q wl-copy
            wl-copy < "$tmp"
            set copied 1
          else if command -q pbcopy
            pbcopy < "$tmp"
            set copied 1
          end

          set -l in_rex 0
          if set -q REX_SESSION; and test -n "$REX_SESSION"
            set in_rex 1
          else if set -q REX_BLOCK; and test -n "$REX_BLOCK"
            set in_rex 1
          end

          if test $copied -eq 0; or test $in_rex -eq 1
            if test -w /dev/tty; and sh -c ': >/dev/tty' 2>/dev/null
              set -l size (wc -c < "$tmp" | string trim)
              if test "$size" -le 102400
                # OSC 52 reaches the local/Pixel terminal clipboard across SSH and Rex.
                printf '\e]52;c;%s\a' (base64 < "$tmp" | string join '') > /dev/tty
              end
            end
          end
          rm -f -- "$tmp"
        end
      "%,

      beam = m%"
        function beam --description 'Teleport current Rex pane to Niri monitor'
          rex-niri beam $argv
        end
      "%,

      clip = m%"
        function clip --description 'Copy stdin or file(s) to the clipboard'
          if test (count $argv) -gt 0
            cat -- $argv | _clip_copy
          else
            _clip_copy
          end
        end
      "%,

      rx = m%"
        function rx --description 'Shorthand for rex-niri'
          rex-niri $argv
        end
      "%,

      lastupload = m%"
        function lastupload --description 'Print path of most recent Rex upload (pass -c to copy)'
          set -l copy 0
          for arg in $argv
            switch $arg
              case -c --copy
                set copy 1
              case -h --help
                echo "Usage: lastupload [-c|--copy]"
                return 0
              case '*'
                echo "lastupload: unknown argument: $arg" >&2
                return 1
            end
          end

          set -l found ""
          if test -d /tmp/rex-uploads
            set found (find /tmp/rex-uploads -maxdepth 3 -type f -printf '%T@\t%p\n' 2>/dev/null | sort -nr | head -n 1 | cut -f2-)
          end
          if test -z "$found"
            set found (find "$PWD" -maxdepth 2 -type f -mmin -10 -printf '%T@\t%p\n' 2>/dev/null | sort -nr | head -n 1 | cut -f2-)
          end
          if test -z "$found"
            echo "lastupload: no recent upload found" >&2
            return 1
          end

          if test $copy -eq 1
            printf '%s' "$found" | _clip_copy 2>/dev/null
          end
          echo "$found"
        end
      "%,

      cc = m%"
        function cc
          bat $argv | _clip_copy
        end
      "%,

      copypath = m%"
        function copypath
          set -l p
          if test (count $argv) -eq 0
            set p $PWD
          else
            set p $argv[1]
          end
          set p (realpath "$p")
          echo "$p" | _clip_copy 2>/dev/null
          echo "$p"
        end
      "%,

      upfind = m%"
        function upfind
          if test (count $argv) -ne 1
            echo "upfind FILE_NAME"
            return 1
          end
          set -l previous ""
          set -l current $PWD
          while test -d "$current" -a "$current" != "$previous"
            if test -f "$current/$argv[1]"
              echo "$current/$argv[1]"
              return 0
            end
            set previous $current
            set current (dirname $current)
          end
          return 1
        end
      "%,

      make = m%"
        function make
          set -l build_path (upfind "Makefile")
          if test -n "$build_path"
            set build_path (dirname $build_path)
          else
            set build_path "."
          end
          command make -C "$build_path" -j(nproc) $argv
        end
      "%,

      ninja = m%"
        function ninja
          set -l build_path (upfind "build.ninja")
          if test -n "$build_path"
            set build_path (dirname $build_path)
          else
            set build_path "."
          end
          command ninja -C "$build_path" $argv
        end
      "%,

      cd = m%"
        functions --copy cd _builtin_cd 2>/dev/null
        function cd
          if test "$argv[1]" = --
            set argv $argv[2..-1]
          else if test "$argv[1]" = -
            _builtin_cd -
            return
          end

          if test (count $argv) -eq 0
            _builtin_cd
            return
          end

          set -l to $argv[1]

          if test -f "$to"
            set to (dirname $to)
          end

          if not _builtin_cd "$to"
            if type -q __zoxide_z
              __zoxide_z $to
            end
          end
        end
      "%,

      mkcd = m%"
        function mkcd
          mkdir -p "$argv[1]"; and cd "$argv[1]"
        end
      "%,

      clone = m%"
        function clone
          if test (count $argv) -eq 0
            echo "clone <GIT_URL>"
            return 1
          end
          cd (mktemp -d) || return 1
          git clone --depth=1 "$argv[1]"
          cd *
        end
      "%,

      passgen = m%"
        function passgen
          set -l pass (xkcdpass -d '-' -n 3 -C capitalize $argv)
          echo "$pass$(random 1 10)"
        end
      "%,

      cheat = m%"
        function cheat
          if test (count $argv) -eq 0
            echo "Usage: cheat <question>"
            echo "Example: cheat scp a folder to remote host"
            return 1
          end
          set -l key "$ANTHROPIC_API_KEY"
          if test -z "$key"
            echo "Error: ANTHROPIC_API_KEY not set" >&2
            return 1
          end
          set -l query "$argv"
          set -l payload (jq -nc \
            --arg q "$query" \
            '{
              model: "claude-haiku-4-5",
              max_tokens: 256,
              system: "Reply with only the command. Nothing else. No markdown, no code fences, no explanation.",
              messages: [{role: "user", content: $q}]
            }')
          set -l response (curl -s https://api.anthropic.com/v1/messages \
            -H "content-type: application/json" \
            -H "x-api-key: $key" \
            -H "anthropic-version: 2023-06-01" \
            -d "$payload")
          set -l error (echo "$response" | jq -r '.error.message // empty')
          if test -n "$error"
            echo "Error: $error" >&2
            return 1
          end
          echo "$response" | jq -r '.content[0].text'
        end
      "%,
    },

  init
    | { _ : String }
    | doc "Non-function init snippets keyed by concern"
    = {
      ssh_agent = m%"
        if command -q systemctl
          for var in (systemctl --user show-environment | string match 'SSH_AUTH_SOCK=*')
            set -gx (string split -m 1 '=' $var)
          end
        end
        for var in SSH_AUTH_SOCK SSH_CONNECTION SSH_CLIENT
          if set -q $var
            set -Ux $var $$var
          end
        end
      "%,

      ls_after_cd = m%"
        set -g _ls_after_cd_oldpwd $PWD
        function _ls_after_cd --on-event fish_prompt
          if test "$_ls_after_cd_oldpwd" != "$PWD"
            set -g _ls_after_cd_oldpwd $PWD
            ls
          end
        end
      "%,

      clean_path = m%"
        function _clean_up_path
          set -l new_path
          for p in $PATH
            if not contains $p $new_path
              if test -e $p
                set new_path $new_path $p
              end
            end
          end
          set -x PATH $new_path
        end
        _clean_up_path
      "%,

      cdpath = m%"
        # Fish uses CDPATH without exporting it. Child scripts can use `cd`
        # without command-substitution output from the Bash CDPATH behavior.
        set -gu CDPATH . ~/git
      "%,

      delta = m%"
        function _delta_side_by_side --on-signal WINCH
          if test $COLUMNS -ge 140
            set -gx DELTA_FEATURES side-by-side
          else
            set -gx DELTA_FEATURES ""
          end
        end
        if test $COLUMNS -ge 140
          set -gx DELTA_FEATURES side-by-side
        else
          set -gx DELTA_FEATURES ""
        end
      "%,

      fzf = m%"
        set -gx FZF_CTRL_R_OPTS --reverse
        if type -q fd
          set -gx FZF_DEFAULT_COMMAND 'fd --type f'
        end
        if type -q fzf-share
          source (fzf-share)/key-bindings.fish
        end
      "%,

      atuin = m%"
        if type -q atuin
          set -gx ATUIN_NOBIND "true"
          atuin init fish | source

          bind \cr _atuin_search
          bind -M insert \cr _atuin_search
          bind -M insert \e\[A _atuin_bind_up
          bind -M insert \eOA _atuin_bind_up
        end
      "%,

      fleet_completions = m%"
        complete -c fleet-attach -f
        complete -c fleet-attach -s h -l help -d 'Show usage'
        complete -c fleet-attach -s l -l list -d 'List Herdr sessions on every fleet host'
        complete -c fleet-attach -s s -l ssh -x -a '%{fleet_hosts}' -d 'Plain SSH shell'
        complete -c fleet-attach -n '__fish_is_nth_token 1' -a '%{fleet_hosts}' -d 'Fleet host'
        complete -c fx -w fleet-attach
        complete -c onix-doctor -f
        complete -c onix-doctor -l json -d 'Print one JSON document'
        complete -c onix-doctor -s h -l help -d 'Show usage'
      "%,

      osc133_prompt_markers = m%"
        # OSC 133 semantic prompt markers for Kitty/Rio prompt jumping.
        # Fish 4.0+ emits 133;A/B/C/D natively when `mark-prompt` is enabled;
        # only attach fallback hooks on interactive shells where `mark-prompt`
        # is unavailable or disabled so prompt markers are never duplicated.
        if status is-interactive; and not status test-feature mark-prompt 2>/dev/null
          set -g _osc133_cmd_executed 0

          function _osc133_prompt --on-event fish_prompt
            set -l last_status $status
            if test "$_osc133_cmd_executed" -eq 1
              printf '\e]133;D;%s\a' "$last_status"
              set -g _osc133_cmd_executed 0
            end
            printf '\e]133;A\a'
          end

          function _osc133_preexec --on-event fish_preexec
            set -g _osc133_cmd_executed 1
            printf '\e]133;B\a\e]133;C\a'
          end

          function _osc133_postexec --on-event fish_postexec
            set -l last_status $status
            if test "$_osc133_cmd_executed" -eq 1
              printf '\e]133;D;%s\a' "$last_status"
              set -g _osc133_cmd_executed 0
            end
          end
        end
      "%,

      rex_osc7501 = m%"
        function _rex_osc7501_tty_ok
          if not set -q REX_SESSION; or test -z "$REX_SESSION"
            if not set -q REX_BLOCK; or test -z "$REX_BLOCK"
              return 1
            end
          end
          test -w /dev/tty; and sh -c ': >/dev/tty' 2>/dev/null
        end

        function _rex_osc7501_sanitize
          string replace -ra '[\x00-\x1f\x7f\x{80}-\x{9f}]' ' ' -- "$argv[1]" \
            | string replace -a ';' ' ' \
            | string replace -ra '\s+' ' ' \
            | string trim \
            | string sub -l 48
        end

        function _rex_osc7501_preexec --on-event fish_preexec
          if not _rex_osc7501_tty_ok
            return
          end

          set -l clean (_rex_osc7501_sanitize "$argv[1]")
          if test -z "$clean"
            return
          end

          set -l cmd ""
          for tok in (string split -n ' ' -- "$clean")
            if string match -qr '^[A-Za-z_][A-Za-z0-9_]*=' -- "$tok"
              continue
            end
            set cmd (string replace -r '^.*/' '' -- "$tok")
            break
          end

          if test -z "$cmd"
            return
          end

          if contains -- "$cmd" ls eza cd pwd clear cat bat echo nvim vim vi hx less man htop btop top fish bash zsh nu ssh omp claude codex hermes lazygit yazi rex-attach rex-niri zellij tmux
            return
          end

          set -g _rex_osc7501_active 1
          set -g _rex_osc7501_title "$clean"
          set -l title_b64 (printf '%s' "$clean" | base64 | string join '')
          printf '\e]9;4;3\a\e]7501;state=working:app=fish:title=%s\a' "$title_b64" > /dev/tty 2>/dev/null
        end

        function _rex_osc7501_postexec --on-event fish_postexec
          set -l last_status $status
          if not set -q _rex_osc7501_active
            return
          end

          set -l title "$_rex_osc7501_title"
          set -e _rex_osc7501_active _rex_osc7501_title

          if not _rex_osc7501_tty_ok
            return
          end

          printf '\e]9;4;0\a' > /dev/tty 2>/dev/null

          set -l dur 0
          if set -q CMD_DURATION; and test -n "$CMD_DURATION"
            set dur $CMD_DURATION
          end

          if test "$dur" -ge 5000; or begin; test "$last_status" -ne 0; and test "$dur" -ge 2000; end
            set -l secs (math -s0 "round($dur / 1000)")
            set -l title_b64 (printf '%s' "$title" | base64 | string join '')
            if test "$last_status" -eq 0
              set -l msg_b64 (printf '%ss' "$secs" | base64 | string join '')
              printf '\e]7501;state=done:app=fish:title=%s:msg=%s\a' "$title_b64" "$msg_b64" > /dev/tty 2>/dev/null
            else
              set -l msg_b64 (printf 'exit %s (%ss)' "$last_status" "$secs" | base64 | string join '')
              printf '\e]7501;state=error:app=fish:title=%s:msg=%s\a' "$title_b64" "$msg_b64" > /dev/tty 2>/dev/null
            end
          else
            # Canonical Rex idle state clears the active working indicator.
            printf '\e]7501;state=idle:app=fish\a' > /dev/tty 2>/dev/null
          end
        end
      "%,
    },
}
