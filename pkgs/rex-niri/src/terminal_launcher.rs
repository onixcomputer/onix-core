//! Terminal-emulator-agnostic command builder and detached process launcher.

use std::os::unix::process::CommandExt;
use std::path::PathBuf;
use std::process::{Command, Stdio};

use anyhow::{Context, Result, ensure};

/// Arguments forwarded to `rex-attach` inside the newly spawned terminal tile.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct AttachInvocation {
    pub host: String,
    pub session: Option<String>,
    pub block: Option<String>,
    pub new_label: Option<Option<String>>,
    pub cwd: Option<String>,
    pub app_id: Option<String>,
}

impl AttachInvocation {
    pub fn to_args(&self) -> Vec<String> {
        let mut args = Vec::new();
        if !self.host.is_empty() {
            args.push("--host".to_owned());
            args.push(self.host.clone());
        }
        if let Some(session) = &self.session {
            args.push("--session".to_owned());
            args.push(session.clone());
        }
        if let Some(block) = &self.block {
            args.push("--block".to_owned());
            args.push(block.clone());
        }
        if let Some(label_opt) = &self.new_label {
            args.push("--new".to_owned());
            if let Some(label) = label_opt
                && !label.is_empty()
            {
                args.push(label.clone());
            }
        }
        if let Some(cwd) = &self.cwd {
            args.push("--cwd".to_owned());
            args.push(cwd.clone());
        }
        if let Some(app_id) = &self.app_id
            && !app_id.is_empty()
        {
            args.push("--app-id".to_owned());
            args.push(app_id.clone());
        }
        args
    }
}

/// Fully constructed `program` + `argv` ready to execute without a shell.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LaunchCommand {
    pub program: String,
    pub args: Vec<String>,
}

/// Resolves the terminal executable name from `--terminal` > `$REX_NIRI_TERMINAL` > `$ONIX_JUMP_TERMINAL` > `"kitty"`.
pub fn select_terminal(cli_terminal: Option<&str>) -> String {
    select_terminal_with_env(
        cli_terminal,
        std::env::var("REX_NIRI_TERMINAL").ok().as_deref(),
        std::env::var("ONIX_JUMP_TERMINAL").ok().as_deref(),
    )
}

pub fn select_terminal_with_env(
    cli_terminal: Option<&str>,
    rex_niri_terminal: Option<&str>,
    onix_jump_terminal: Option<&str>,
) -> String {
    for candidate in [cli_terminal, rex_niri_terminal, onix_jump_terminal] {
        if let Some(val) = candidate.map(str::trim).filter(|s| !s.is_empty()) {
            return val.to_owned();
        }
    }
    "kitty".to_owned()
}

/// Locates `rex-attach` beside the running `rex-niri` binary, falling back to `"rex-attach"` on `PATH`.
pub fn resolve_rex_attach_bin() -> String {
    resolve_sibling_bin("rex-attach")
}

/// Locates `rex-niri` beside the running executable, falling back to `"rex-niri"` on `PATH`.
pub fn resolve_rex_niri_bin() -> String {
    resolve_sibling_bin("rex-niri")
}

fn resolve_sibling_bin(name: &str) -> String {
    if let Ok(exe) = std::env::current_exe()
        && let Some(dir) = exe.parent()
    {
        let sibling = dir.join(name);
        if sibling.is_file() {
            return sibling.to_string_lossy().into_owned();
        }
    }
    name.to_owned()
}

/// Builds a terminal launch command with Wayland `app_id` flags (Linux), macOS `.app` / non-Wayland launch, or `$REX_NIRI_TERM_CMD`.
pub fn build_terminal_command(
    terminal: &str,
    term_cmd_template: Option<&str>,
    app_id: &str,
    rex_attach_bin: &str,
    attach_args: &[String],
) -> Result<LaunchCommand> {
    build_terminal_command_for_os(
        terminal,
        term_cmd_template,
        app_id,
        rex_attach_bin,
        attach_args,
        cfg!(target_os = "macos"),
    )
}

pub fn build_terminal_command_for_os(
    terminal: &str,
    term_cmd_template: Option<&str>,
    app_id: &str,
    rex_attach_bin: &str,
    attach_args: &[String],
    is_macos: bool,
) -> Result<LaunchCommand> {
    if let Some(template) = term_cmd_template.map(str::trim).filter(|s| !s.is_empty()) {
        return build_from_template(template, app_id, rex_attach_bin, attach_args);
    }

    let term_trimmed = terminal.trim();
    ensure!(!term_trimmed.is_empty(), "terminal name must not be empty");
    ensure!(
        !term_trimmed.starts_with('-'),
        "terminal name {term_trimmed:?} must not start with '-'"
    );

    if is_macos && term_trimmed.ends_with(".app") {
        let mut args = vec![
            "-na".to_owned(),
            term_trimmed.to_owned(),
            "--args".to_owned(),
            rex_attach_bin.to_owned(),
        ];
        args.extend(attach_args.iter().cloned());
        return Ok(LaunchCommand {
            program: "/usr/bin/open".to_owned(),
            args,
        });
    }

    let base_name = PathBuf::from(term_trimmed)
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or(term_trimmed)
        .to_ascii_lowercase();

    let mut args = Vec::new();
    match base_name.as_str() {
        "kitty" => {
            if !is_macos {
                args.push("--app-id".to_owned());
                args.push(app_id.to_owned());
            }
        }
        "rio" => {
            args.push("--app-id".to_owned());
            args.push(app_id.to_owned());
            args.push("-e".to_owned());
        }
        "ghostty" => {
            if !is_macos {
                args.push(format!("--class={app_id}"));
            }
            args.push("-e".to_owned());
        }
        "foot" | "footclient" => {
            args.push(format!("--app-id={app_id}"));
        }
        "alacritty" => {
            if !is_macos {
                args.push("--class".to_owned());
                args.push(app_id.to_owned());
            }
            args.push("-e".to_owned());
        }
        "wezterm" => {
            args.push("start".to_owned());
            if !is_macos {
                args.push("--class".to_owned());
                args.push(app_id.to_owned());
            }
            args.push("--".to_owned());
        }
        _ => {
            args.push("-e".to_owned());
        }
    }

    args.push(rex_attach_bin.to_owned());
    args.extend(attach_args.iter().cloned());

    Ok(LaunchCommand {
        program: term_trimmed.to_owned(),
        args,
    })
}

fn build_from_template(
    template: &str,
    app_id: &str,
    rex_attach_bin: &str,
    attach_args: &[String],
) -> Result<LaunchCommand> {
    let raw_tokens: Vec<&str> = template.split_whitespace().collect();
    ensure!(
        !raw_tokens.is_empty(),
        "REX_NIRI_TERM_CMD must not be empty"
    );
    let program = raw_tokens[0].replace("{app_id}", app_id);
    ensure!(
        !program.starts_with('-'),
        "REX_NIRI_TERM_CMD program must not start with '-'"
    );

    let mut args = Vec::new();
    let mut inserted_cmd = false;
    for tok in &raw_tokens[1..] {
        if *tok == "{cmd}" {
            args.push(rex_attach_bin.to_owned());
            args.extend(attach_args.iter().cloned());
            inserted_cmd = true;
        } else {
            args.push(tok.replace("{app_id}", app_id));
        }
    }
    if !inserted_cmd {
        args.push(rex_attach_bin.to_owned());
        args.extend(attach_args.iter().cloned());
    }

    Ok(LaunchCommand { program, args })
}

/// Spawns `cmd` completely detached (`setsid`, null stdio) so the caller returns immediately.
pub fn spawn_detached(cmd: &LaunchCommand) -> Result<()> {
    let mut command = Command::new(&cmd.program);
    command
        .args(&cmd.args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    unsafe {
        command.pre_exec(|| {
            if libc::setsid() == -1 {
                return Err(std::io::Error::last_os_error());
            }
            Ok(())
        });
    }
    command
        .spawn()
        .with_context(|| format!("failed to spawn terminal {:?}", cmd.program))?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn terminal_selection_precedence() {
        assert_eq!(
            select_terminal_with_env(Some("foot"), Some("ghostty"), Some("kitty")),
            "foot"
        );
        assert_eq!(
            select_terminal_with_env(None, Some("ghostty"), Some("kitty")),
            "ghostty"
        );
        assert_eq!(
            select_terminal_with_env(None, Some("  "), Some("alacritty")),
            "alacritty"
        );
        assert_eq!(select_terminal_with_env(None, None, None), "kitty");
    }

    #[test]
    fn builds_per_terminal_app_id_commands() {
        let attach_args = vec![
            "--host".to_owned(),
            "aspen1".to_owned(),
            "--session".to_owned(),
            "redox".to_owned(),
        ];

        let kitty = build_terminal_command_for_os(
            "kitty",
            None,
            "rex.aspen1.redox",
            "rex-attach",
            &attach_args,
            false,
        )
        .unwrap();
        assert_eq!(kitty.program, "kitty");
        assert_eq!(
            kitty.args,
            vec![
                "--app-id",
                "rex.aspen1.redox",
                "rex-attach",
                "--host",
                "aspen1",
                "--session",
                "redox"
            ]
        );

        let ghostty = build_terminal_command_for_os(
            "/usr/bin/ghostty",
            None,
            "rex.aspen1.redox",
            "rex-attach",
            &attach_args,
            false,
        )
        .unwrap();
        assert_eq!(
            ghostty.args,
            vec![
                "--class=rex.aspen1.redox",
                "-e",
                "rex-attach",
                "--host",
                "aspen1",
                "--session",
                "redox"
            ]
        );

        let foot = build_terminal_command_for_os(
            "foot",
            None,
            "rex.aspen1.redox",
            "rex-attach",
            &attach_args,
            false,
        )
        .unwrap();
        assert_eq!(
            foot.args,
            vec![
                "--app-id=rex.aspen1.redox",
                "rex-attach",
                "--host",
                "aspen1",
                "--session",
                "redox"
            ]
        );

        let alacritty = build_terminal_command_for_os(
            "alacritty",
            None,
            "rex.aspen1.redox",
            "rex-attach",
            &attach_args,
            false,
        )
        .unwrap();
        assert_eq!(
            alacritty.args,
            vec![
                "--class",
                "rex.aspen1.redox",
                "-e",
                "rex-attach",
                "--host",
                "aspen1",
                "--session",
                "redox"
            ]
        );

        let wezterm = build_terminal_command_for_os(
            "wezterm",
            None,
            "rex.aspen1.redox",
            "rex-attach",
            &attach_args,
            false,
        )
        .unwrap();
        assert_eq!(
            wezterm.args,
            vec![
                "start",
                "--class",
                "rex.aspen1.redox",
                "--",
                "rex-attach",
                "--host",
                "aspen1",
                "--session",
                "redox"
            ]
        );

        let rio = build_terminal_command_for_os(
            "/nix/store/hash-rio/bin/rio",
            None,
            "rex.aspen1.redox",
            "rex-attach",
            &attach_args,
            false,
        )
        .unwrap();
        assert_eq!(rio.program, "/nix/store/hash-rio/bin/rio");
        assert_eq!(
            rio.args,
            vec![
                "--app-id",
                "rex.aspen1.redox",
                "-e",
                "rex-attach",
                "--host",
                "aspen1",
                "--session",
                "redox"
            ]
        );

        let fallback = build_terminal_command_for_os(
            "xterm",
            None,
            "rex.aspen1.redox",
            "rex-attach",
            &attach_args,
            false,
        )
        .unwrap();
        assert_eq!(
            fallback.args,
            vec!["-e", "rex-attach", "--host", "aspen1", "--session", "redox"]
        );
    }

    #[test]
    fn builds_macos_kitty_and_app_bundle_commands() {
        let attach_args = vec![
            "--host".to_owned(),
            "britton-desktop".to_owned(),
            "--session".to_owned(),
            "kiln".to_owned(),
        ];

        let kitty_bin = build_terminal_command_for_os(
            "/nix/store/x-kitty/bin/kitty",
            None,
            "rex.britton-desktop.kiln",
            "/nix/store/y-rex-niri/bin/rex-attach",
            &attach_args,
            true,
        )
        .unwrap();
        assert_eq!(kitty_bin.program, "/nix/store/x-kitty/bin/kitty");
        assert_eq!(
            kitty_bin.args,
            vec![
                "/nix/store/y-rex-niri/bin/rex-attach",
                "--host",
                "britton-desktop",
                "--session",
                "kiln"
            ]
        );

        let kitty_app = build_terminal_command_for_os(
            "/nix/store/x-kitty/Applications/kitty.app",
            None,
            "rex.britton-desktop.kiln",
            "/nix/store/y-rex-niri/bin/rex-attach",
            &attach_args,
            true,
        )
        .unwrap();
        assert_eq!(kitty_app.program, "/usr/bin/open");
        assert_eq!(
            kitty_app.args,
            vec![
                "-na",
                "/nix/store/x-kitty/Applications/kitty.app",
                "--args",
                "/nix/store/y-rex-niri/bin/rex-attach",
                "--host",
                "britton-desktop",
                "--session",
                "kiln"
            ]
        );
    }

    #[test]
    fn builds_template_command_without_shell() {
        let attach_args = vec!["--host".to_owned(), "local".to_owned()];
        let cmd = build_terminal_command(
            "kitty",
            Some("rio --app-id {app_id} -e {cmd}"),
            "rex.local.main",
            "/nix/store/x/bin/rex-attach",
            &attach_args,
        )
        .unwrap();
        assert_eq!(cmd.program, "rio");
        assert_eq!(
            cmd.args,
            vec![
                "--app-id",
                "rex.local.main",
                "-e",
                "/nix/store/x/bin/rex-attach",
                "--host",
                "local"
            ]
        );
    }
}
