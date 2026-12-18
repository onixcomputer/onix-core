use std::collections::{BTreeMap, BTreeSet};
use std::env;
use std::ffi::{c_char, c_int, c_void, CStr, CString};
use std::fs::{self, File};
use std::io::{self, Read, Seek, SeekFrom};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process;
use std::ptr;

// ---------------------------------------------------------------------------
// Minimal JSON escaping (zero external dependencies)
// ---------------------------------------------------------------------------

fn json_escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for ch in s.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => {
                out.push_str(&format!("\\u{:04x}", c as u32));
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

fn json_str_list(items: &[String]) -> String {
    let inner: Vec<String> = items.iter().map(|s| json_escape(s)).collect();
    format!("[{}]", inner.join(","))
}

// ---------------------------------------------------------------------------
// ELF64 PT_INTERP reader (zero external tools)
// ---------------------------------------------------------------------------

#[derive(Debug, PartialEq, Eq)]
enum ElfInterp {
    NotElf,
    StaticOrNoInterp,
    Interp(String),
}

fn read_elf_interp(path: &Path) -> io::Result<ElfInterp> {
    let mut f = File::open(path)?;
    let mut hdr = [0u8; 64];
    let n = f.read(&mut hdr)?;
    if n < 64 || &hdr[0..4] != b"\x7fELF" {
        return Ok(ElfInterp::NotElf);
    }
    // Only ELF64 little-endian (class=2, data=1)
    if hdr[4] != 2 || hdr[5] != 1 {
        return Ok(ElfInterp::StaticOrNoInterp);
    }
    let e_phoff = u64::from_le_bytes(hdr[32..40].try_into().unwrap());
    let e_phentsize = u16::from_le_bytes(hdr[54..56].try_into().unwrap()) as usize;
    let e_phnum = u16::from_le_bytes(hdr[56..58].try_into().unwrap()) as usize;
    if e_phoff == 0 || e_phentsize < 56 || e_phnum == 0 || e_phnum > 1024 {
        return Ok(ElfInterp::StaticOrNoInterp);
    }

    f.seek(SeekFrom::Start(e_phoff))?;
    let mut ph = vec![0u8; e_phentsize];
    for _ in 0..e_phnum {
        if f.read_exact(&mut ph).is_err() {
            break;
        }
        let p_type = u32::from_le_bytes(ph[0..4].try_into().unwrap());
        if p_type == 3 {
            // PT_INTERP
            let p_offset = u64::from_le_bytes(ph[8..16].try_into().unwrap());
            let p_filesz = u64::from_le_bytes(ph[32..40].try_into().unwrap()) as usize;
            if p_filesz == 0 || p_filesz > 4096 {
                return Ok(ElfInterp::StaticOrNoInterp);
            }
            let mut buf = vec![0u8; p_filesz];
            f.seek(SeekFrom::Start(p_offset))?;
            f.read_exact(&mut buf)?;
            let nul = buf.iter().position(|&b| b == 0).unwrap_or(buf.len());
            let s = String::from_utf8_lossy(&buf[..nul]).into_owned();
            return Ok(ElfInterp::Interp(s));
        }
    }
    Ok(ElfInterp::StaticOrNoInterp)
}

fn is_executable_file(path: &Path) -> bool {
    match fs::metadata(path) {
        Ok(m) => m.is_file() && (m.permissions().mode() & 0o111 != 0),
        Err(_) => false,
    }
}

// ---------------------------------------------------------------------------
// Gate 8: Static Closure & Systemd Unit-Graph Verification
// ---------------------------------------------------------------------------

fn first_shell_token(raw: &str) -> String {
    let mut s = raw.trim();
    // Strip systemd ExecStart= command prefixes (-, @, +, !, :)
    while let Some(c) = s.chars().next() {
        if matches!(c, '-' | '@' | '+' | '!' | ':') {
            s = &s[c.len_utf8()..];
        } else {
            break;
        }
    }
    let s = s.trim_start();
    if let Some(rest) = s.strip_prefix('"') {
        if let Some(end) = rest.find('"') {
            return rest[..end].to_string();
        }
    }
    if let Some(rest) = s.strip_prefix('\'') {
        if let Some(end) = rest.find('\'') {
            return rest[..end].to_string();
        }
    }
    s.split_whitespace().next().unwrap_or("").to_string()
}

fn parse_unit_with_dropins(
    unit_dir: &Path,
    unit_name: &str,
) -> (Vec<String>, Vec<(String, String)>) {
    let mut files = vec![unit_dir.join(unit_name)];
    let dropin_dir = unit_dir.join(format!("{unit_name}.d"));
    if dropin_dir.is_dir() {
        if let Ok(rd) = fs::read_dir(&dropin_dir) {
            let mut confs: Vec<PathBuf> = rd
                .flatten()
                .map(|e| e.path())
                .filter(|p| p.extension().and_then(|s| s.to_str()) == Some("conf"))
                .collect();
            confs.sort();
            files.extend(confs);
        }
    }

    let mut exec_starts: Vec<String> = Vec::new();
    let mut deps: Vec<(String, String)> = Vec::new();

    for path in files {
        let Ok(content) = fs::read_to_string(&path) else {
            continue;
        };
        for raw_line in content.lines() {
            let line = raw_line.trim();
            if line.is_empty() || line.starts_with('#') || line.starts_with(';') {
                continue;
            }
            if let Some(val) = line.strip_prefix("ExecStart=") {
                let v = val.trim();
                if v.is_empty() {
                    exec_starts.clear();
                } else {
                    exec_starts.push(v.to_string());
                }
            } else if let Some((k, v)) = line.split_once('=') {
                let key = k.trim();
                if matches!(key, "WantedBy" | "Requires" | "BindsTo") {
                    for dep in v.split_whitespace() {
                        deps.push((key.to_string(), dep.to_string()));
                    }
                }
            }
        }
    }
    (exec_starts, deps)
}

fn resolve_exec_binary(
    tok: &str,
    gen: &Path,
    sw_bin: &Path,
    wrappers: &BTreeSet<String>,
    has_envfs: bool,
    envfs_fallback: Option<&Path>,
) -> bool {
    if tok.is_empty() {
        return true;
    }
    if let Some(name) = tok.strip_prefix("/run/current-system/sw/bin/") {
        return is_executable_file(&sw_bin.join(name));
    }
    if let Some(name) = tok.strip_prefix("/run/wrappers/bin/") {
        return wrappers.contains(name);
    }
    if let Some(rel) = tok.strip_prefix("/etc/") {
        return is_executable_file(&gen.join("etc").join(rel));
    }
    if has_envfs {
        if let Some(name) = tok
            .strip_prefix("/usr/bin/")
            .or_else(|| tok.strip_prefix("/bin/"))
        {
            if is_executable_file(&sw_bin.join(name)) {
                return true;
            }
            if let Some(fb) = envfs_fallback {
                if is_executable_file(&fb.join(name)) {
                    return true;
                }
            }
        }
    }
    if tok.starts_with('/') {
        return is_executable_file(Path::new(tok));
    }
    is_executable_file(&sw_bin.join(tok)) || wrappers.contains(tok)
}

fn dep_exists(dep: &str, present: &BTreeSet<String>) -> bool {
    if present.contains(dep) {
        return true;
    }
    // Template instance e.g. foo@bar.service -> foo@.service
    if let Some((prefix, rest)) = dep.split_once('@') {
        if let Some((_, kind)) = rest.rsplit_once('.') {
            let tmpl = format!("{prefix}@.{kind}");
            if present.contains(&tmpl) {
                return true;
            }
        }
    }
    // Dynamic kernel/mount/slice/scope units generated by systemd at runtime
    dep.ends_with(".device")
        || dep.ends_with(".mount")
        || dep.ends_with(".automount")
        || dep.ends_with(".swap")
        || dep.ends_with(".scope")
        || dep.ends_with(".slice")
}

struct ClosureReport {
    passed: bool,
    sw_bin_total: usize,
    sw_bin_elfs: usize,
    dangling_sw_bin: Vec<String>,
    missing_pt_interp: Vec<String>,
    missing_exec_start: Vec<String>,
    missing_unit_deps: Vec<String>,
    missing_desktop_targets: Vec<String>,
    missing_desktop_exec: Vec<String>,
    desktop_files_checked: usize,
    systemd_units_checked: usize,
}

fn check_closure(gen: &Path) -> ClosureReport {
    let sw_bin = gen.join("sw/bin");
    let mut wrappers = BTreeSet::new();
    if let Ok(w) = fs::read_to_string(gen.join("wrappers")) {
        for line in w.lines() {
            if let Some(first) = line.split_whitespace().next() {
                wrappers.insert(first.to_string());
            }
        }
    }

    // Detect envfs (/usr/bin and /bin) mount and optional fallback-path
    let usr_bin_mount = gen.join("etc/systemd/system/usr-bin.mount");
    let has_envfs = usr_bin_mount.exists() || gen.join("etc/systemd/system/bin.mount").exists();
    let mut envfs_fallback: Option<PathBuf> = None;
    if let Ok(content) = fs::read_to_string(&usr_bin_mount) {
        for line in content.lines() {
            if let Some(idx) = line.find("fallback-path=") {
                let tail = &line[idx + "fallback-path=".len()..];
                let path = tail.split(',').next().unwrap_or("").trim();
                if !path.is_empty() {
                    envfs_fallback = Some(PathBuf::from(path));
                }
            }
        }
    }

    // 1. sw/bin dangling/non-executable + ELF PT_INTERP check
    let mut sw_bin_total = 0usize;
    let mut sw_bin_elfs = 0usize;
    let mut dangling_sw_bin = Vec::new();
    let mut missing_pt_interp = Vec::new();

    if let Ok(rd) = fs::read_dir(&sw_bin) {
        let mut entries: Vec<PathBuf> = rd.flatten().map(|e| e.path()).collect();
        entries.sort();
        for p in entries {
            sw_bin_total += 1;
            let name = p
                .file_name()
                .map(|s| s.to_string_lossy().into_owned())
                .unwrap_or_default();
            if !is_executable_file(&p) {
                dangling_sw_bin.push(name);
                continue;
            }
            if let Ok(real) = fs::canonicalize(&p) {
                match read_elf_interp(&real) {
                    Ok(ElfInterp::Interp(interp)) => {
                        sw_bin_elfs += 1;
                        if !is_executable_file(Path::new(&interp)) {
                            missing_pt_interp.push(format!("{name} -> {interp}"));
                        }
                    }
                    Ok(ElfInterp::StaticOrNoInterp) => {
                        sw_bin_elfs += 1;
                    }
                    _ => {}
                }
            }
        }
    } else {
        dangling_sw_bin.push("<sw/bin directory missing>".to_string());
    }

    // 2. systemd system & user units
    let mut missing_exec_start = Vec::new();
    let mut missing_unit_deps = Vec::new();
    let mut systemd_units_checked = 0usize;
    let mut user_units_present = BTreeSet::new();

    for scope in ["system", "user"] {
        let udir = gen.join("etc/systemd").join(scope);
        let Ok(rd) = fs::read_dir(&udir) else {
            continue;
        };
        let mut present = BTreeSet::new();
        let mut unit_files = Vec::new();
        for entry in rd.flatten() {
            let name = entry.file_name().to_string_lossy().into_owned();
            present.insert(name.clone());
            if entry.path().is_file() {
                unit_files.push(name);
            }
        }
        unit_files.sort();
        if scope == "user" {
            user_units_present = present.clone();
        }

        // Also check *.wants / *.requires symlinks are not dangling
        for entry in fs::read_dir(&udir).into_iter().flatten().flatten() {
            let fname = entry.file_name().to_string_lossy().into_owned();
            if fname.ends_with(".wants") || fname.ends_with(".requires") {
                if let Ok(srd) = fs::read_dir(entry.path()) {
                    for se in srd.flatten() {
                        if !se.path().exists() {
                            missing_unit_deps.push(format!(
                                "{scope}/{fname}/{} (dangling wants/requires symlink)",
                                se.file_name().to_string_lossy()
                            ));
                        }
                    }
                }
            }
        }

        for unit_name in unit_files {
            systemd_units_checked += 1;
            let (execs, deps) = parse_unit_with_dropins(&udir, &unit_name);
            for raw_exec in execs {
                let tok = first_shell_token(&raw_exec);
                if !resolve_exec_binary(
                    &tok,
                    gen,
                    &sw_bin,
                    &wrappers,
                    has_envfs,
                    envfs_fallback.as_deref(),
                ) {
                    missing_exec_start.push(format!("{scope}/{unit_name}: {tok}"));
                }
            }
            for (key, dep) in deps {
                if !dep_exists(&dep, &present) {
                    missing_unit_deps.push(format!("{scope}/{unit_name}: {key}={dep}"));
                }
            }
        }
    }

    // Explicitly require graphical desktop user targets when greetd/niri is configured
    let mut missing_desktop_targets = Vec::new();
    let is_desktop = gen.join("etc/greetd/config.toml").exists()
        || user_units_present.contains("niri.service");
    if is_desktop {
        for req_target in [
            "graphical-session.target",
            "graphical-session-pre.target",
            "xdg-desktop-autostart.target",
        ] {
            if !user_units_present.contains(req_target) {
                missing_desktop_targets.push(req_target.to_string());
            }
        }
    }

    // 3. .desktop files in sw/share/applications/
    let mut desktop_files_checked = 0usize;
    let mut missing_desktop_exec = Vec::new();
    let apps_dir = gen.join("sw/share/applications");
    if let Ok(rd) = fs::read_dir(&apps_dir) {
        let mut files: Vec<PathBuf> = rd
            .flatten()
            .map(|e| e.path())
            .filter(|p| p.extension().and_then(|s| s.to_str()) == Some("desktop"))
            .collect();
        files.sort();
        for p in files {
            desktop_files_checked += 1;
            let fname = p
                .file_name()
                .map(|s| s.to_string_lossy().into_owned())
                .unwrap_or_default();
            let Ok(content) = fs::read_to_string(&p) else {
                missing_desktop_exec.push(format!("{fname}: unreadable"));
                continue;
            };
            let mut in_desktop_entry = false;
            for raw_line in content.lines() {
                let line = raw_line.trim();
                if line.starts_with('[') && line.ends_with(']') {
                    in_desktop_entry = line == "[Desktop Entry]";
                    continue;
                }
                if !in_desktop_entry {
                    continue;
                }
                if let Some(val) = line.strip_prefix("Exec=") {
                    let mut tok = first_shell_token(val);
                    // Handle `env VAR=val cmd ...`
                    if tok == "env" || tok == "/usr/bin/env" {
                        for part in val.split_whitespace().skip(1) {
                            if !part.contains('=') && !part.starts_with('-') {
                                tok = part.trim_matches('"').trim_matches('\'').to_string();
                                break;
                            }
                        }
                    }
                    if !resolve_exec_binary(
                        &tok,
                        gen,
                        &sw_bin,
                        &wrappers,
                        has_envfs,
                        envfs_fallback.as_deref(),
                    ) {
                        missing_desktop_exec.push(format!("{fname}: {tok}"));
                    }
                    break;
                }
            }
        }
    }

    let passed = dangling_sw_bin.is_empty()
        && missing_pt_interp.is_empty()
        && missing_exec_start.is_empty()
        && missing_unit_deps.is_empty()
        && missing_desktop_targets.is_empty()
        && missing_desktop_exec.is_empty();

    ClosureReport {
        passed,
        sw_bin_total,
        sw_bin_elfs,
        dangling_sw_bin,
        missing_pt_interp,
        missing_exec_start,
        missing_unit_deps,
        missing_desktop_targets,
        missing_desktop_exec,
        desktop_files_checked,
        systemd_units_checked,
    }
}

fn format_closure_json(r: &ClosureReport) -> String {
    let mut fields = BTreeMap::new();
    fields.insert("passed", if r.passed { "true".into() } else { "false".into() });
    fields.insert("sw_bin_total", r.sw_bin_total.to_string());
    fields.insert("sw_bin_elfs", r.sw_bin_elfs.to_string());
    fields.insert("systemd_units_checked", r.systemd_units_checked.to_string());
    fields.insert("desktop_files_checked", r.desktop_files_checked.to_string());
    fields.insert("dangling_sw_bin", json_str_list(&r.dangling_sw_bin));
    fields.insert("missing_pt_interp", json_str_list(&r.missing_pt_interp));
    fields.insert("missing_exec_start", json_str_list(&r.missing_exec_start));
    fields.insert("missing_unit_deps", json_str_list(&r.missing_unit_deps));
    fields.insert(
        "missing_desktop_targets",
        json_str_list(&r.missing_desktop_targets),
    );
    fields.insert(
        "missing_desktop_exec",
        json_str_list(&r.missing_desktop_exec),
    );
    let pairs: Vec<String> = fields
        .into_iter()
        .map(|(k, v)| format!("{}:{}", json_escape(k), v))
        .collect();
    format!("{{{}}}", pairs.join(","))
}

// ---------------------------------------------------------------------------
// Native POSIX libdl + PAM probe (zero external crates)
// ---------------------------------------------------------------------------

const RTLD_NOW: c_int = 2;
const PAM_PROMPT_ECHO_OFF: c_int = 1;
const PAM_PROMPT_ECHO_ON: c_int = 2;
const PAM_SUCCESS: c_int = 0;
const PAM_CONV_ERR: c_int = 19;

#[repr(C)]
struct PamMessage {
    msg_style: c_int,
    msg: *const c_char,
}

#[repr(C)]
struct PamResponse {
    resp: *mut c_char,
    resp_retcode: c_int,
}

type PamConvFn = unsafe extern "C" fn(
    num_msg: c_int,
    msg: *mut *const PamMessage,
    resp: *mut *mut PamResponse,
    appdata_ptr: *mut c_void,
) -> c_int;

#[repr(C)]
struct PamConv {
    conv: PamConvFn,
    appdata_ptr: *mut c_void,
}

extern "C" {
    fn dlopen(filename: *const c_char, flags: c_int) -> *mut c_void;
    fn dlsym(handle: *mut c_void, symbol: *const c_char) -> *mut c_void;
    fn dlerror() -> *const c_char;
    fn calloc(nmemb: usize, size: usize) -> *mut c_void;
    fn strdup(s: *const c_char) -> *mut c_char;
}

unsafe extern "C" fn pam_conv_callback(
    num_msg: c_int,
    msg: *mut *const PamMessage,
    resp: *mut *mut PamResponse,
    appdata_ptr: *mut c_void,
) -> c_int {
    if num_msg <= 0 || msg.is_null() || resp.is_null() || appdata_ptr.is_null() {
        return PAM_CONV_ERR;
    }
    let arr = calloc(num_msg as usize, std::mem::size_of::<PamResponse>()) as *mut PamResponse;
    if arr.is_null() {
        return PAM_CONV_ERR;
    }
    let pw_ptr = appdata_ptr as *const c_char;
    for i in 0..(num_msg as usize) {
        let m = *msg.add(i);
        if m.is_null() {
            return PAM_CONV_ERR;
        }
        let style = (*m).msg_style;
        let entry = &mut *arr.add(i);
        if style == PAM_PROMPT_ECHO_OFF || style == PAM_PROMPT_ECHO_ON {
            let dup = strdup(pw_ptr);
            if dup.is_null() {
                return PAM_CONV_ERR;
            }
            entry.resp = dup;
        } else {
            entry.resp = ptr::null_mut();
        }
        entry.resp_retcode = 0;
    }
    *resp = arr;
    PAM_SUCCESS
}

fn run_pam_probe(libpam_path: &str, service: &str, user: &str, password: &str) -> Result<String, String> {
    let c_lib = CString::new(libpam_path).map_err(|_| "invalid libpam path")?;
    let c_svc = CString::new(service).map_err(|_| "invalid service")?;
    let c_usr = CString::new(user).map_err(|_| "invalid user")?;
    let c_pw = CString::new(password).map_err(|_| "invalid password")?;

    unsafe {
        let handle = dlopen(c_lib.as_ptr(), RTLD_NOW);
        if handle.is_null() {
            let err = dlerror();
            let msg = if err.is_null() {
                "dlopen failed".to_string()
            } else {
                CStr::from_ptr(err).to_string_lossy().into_owned()
            };
            return Err(msg);
        }

        type PamStartFn = unsafe extern "C" fn(
            *const c_char,
            *const c_char,
            *const PamConv,
            *mut *mut c_void,
        ) -> c_int;
        type PamAuthFn = unsafe extern "C" fn(*mut c_void, c_int) -> c_int;
        type PamStrerrorFn = unsafe extern "C" fn(*mut c_void, c_int) -> *const c_char;

        let load_sym = |name: &str| -> Result<*mut c_void, String> {
            let c_name = CString::new(name).unwrap();
            let sym = dlsym(handle, c_name.as_ptr());
            if sym.is_null() {
                Err(format!("missing symbol {name}"))
            } else {
                Ok(sym)
            }
        };

        let pam_start: PamStartFn = std::mem::transmute(load_sym("pam_start")?);
        let pam_authenticate: PamAuthFn = std::mem::transmute(load_sym("pam_authenticate")?);
        let pam_acct_mgmt: PamAuthFn = std::mem::transmute(load_sym("pam_acct_mgmt")?);
        let pam_end: PamAuthFn = std::mem::transmute(load_sym("pam_end")?);
        let pam_strerror: PamStrerrorFn = std::mem::transmute(load_sym("pam_strerror")?);

        let conv = PamConv {
            conv: pam_conv_callback,
            appdata_ptr: c_pw.as_ptr() as *mut c_void,
        };
        let mut pamh: *mut c_void = ptr::null_mut();
        let rc = pam_start(c_svc.as_ptr(), c_usr.as_ptr(), &conv, &mut pamh);
        if rc != PAM_SUCCESS {
            return Ok(format!(
                "{{\"ok\":false,\"stage\":\"pam_start\",\"code\":{rc}}}"
            ));
        }

        let auth_rc = pam_authenticate(pamh, 0);
        let auth_err_ptr = pam_strerror(pamh, auth_rc);
        let auth_err = if auth_rc == PAM_SUCCESS || auth_err_ptr.is_null() {
            String::new()
        } else {
            CStr::from_ptr(auth_err_ptr).to_string_lossy().into_owned()
        };

        let (acct_rc_json, acct_err, end_rc, ok) = if auth_rc == PAM_SUCCESS {
            let arc = pam_acct_mgmt(pamh, 0);
            let aerr_ptr = pam_strerror(pamh, arc);
            let aerr = if arc == PAM_SUCCESS || aerr_ptr.is_null() {
                String::new()
            } else {
                CStr::from_ptr(aerr_ptr).to_string_lossy().into_owned()
            };
            (arc.to_string(), aerr, arc, arc == PAM_SUCCESS)
        } else {
            ("null".to_string(), String::new(), auth_rc, false)
        };

        pam_end(pamh, end_rc);

        Ok(format!(
            "{{\"ok\":{ok},\"auth_rc\":{auth_rc},\"auth_error\":{},\"acct_rc\":{acct_rc_json},\"acct_error\":{}}}",
            json_escape(&auth_err),
            json_escape(&acct_err)
        ))
    }
}

fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() < 2 {
        eprintln!("Usage: boot-probe <elf-interp <path> | check-closure <gen> | pam-probe --libpam <p> --service <s> --user <u>>");
        process::exit(2);
    }

    match args[1].as_str() {
        "elf-interp" => {
            if args.len() != 3 {
                eprintln!("Usage: boot-probe elf-interp <path>");
                process::exit(2);
            }
            match read_elf_interp(Path::new(&args[2])) {
                Ok(ElfInterp::Interp(s)) => {
                    println!("{s}");
                    process::exit(0);
                }
                Ok(_) => process::exit(1),
                Err(e) => {
                    eprintln!("error: {e}");
                    process::exit(2);
                }
            }
        }
        "check-closure" => {
            if args.len() != 3 {
                eprintln!("Usage: boot-probe check-closure <gen>");
                process::exit(2);
            }
            let report = check_closure(Path::new(&args[2]));
            println!("{}", format_closure_json(&report));
            process::exit(if report.passed { 0 } else { 1 });
        }
        "pam-probe" => {
            let mut libpam = String::new();
            let mut service = String::new();
            let mut user = String::new();
            let mut i = 2;
            while i + 1 < args.len() {
                match args[i].as_str() {
                    "--libpam" => libpam = args[i + 1].clone(),
                    "--service" => service = args[i + 1].clone(),
                    "--user" => user = args[i + 1].clone(),
                    other => {
                        eprintln!("unknown option: {other}");
                        process::exit(2);
                    }
                }
                i += 2;
            }
            if libpam.is_empty() || service.is_empty() || user.is_empty() {
                eprintln!("pam-probe requires --libpam, --service, and --user");
                process::exit(2);
            }
            let mut pw = String::new();
            if let Err(e) = io::stdin().read_to_string(&mut pw) {
                eprintln!("failed reading password from stdin: {e}");
                process::exit(2);
            }
            let pw = pw.trim_end_matches(&['\r', '\n'][..]);
            match run_pam_probe(&libpam, &service, &user, pw) {
                Ok(json) => {
                    println!("{json}");
                    process::exit(0);
                }
                Err(e) => {
                    println!("{{\"ok\":false,\"error\":{}}}", json_escape(&e));
                    process::exit(1);
                }
            }
        }
        other => {
            eprintln!("unknown subcommand: {other}");
            process::exit(2);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;

    fn make_temp_dir(label: &str) -> PathBuf {
        let dir = env::temp_dir().join(format!(
            "boot-probe-test-{}-{}-{}",
            label,
            process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn write_exec(path: &Path, body: &str) {
        if let Some(p) = path.parent() {
            fs::create_dir_all(p).unwrap();
        }
        fs::write(path, body).unwrap();
        let mut perms = fs::metadata(path).unwrap().permissions();
        perms.set_mode(0o755);
        fs::set_permissions(path, perms).unwrap();
    }

    #[test]
    fn elf64_pt_interp_roundtrip() {
        let tmp = make_temp_dir("elf");
        let elf = tmp.join("dummy.elf");
        let interp = b"/nix/store/abc-glibc-2.44/lib/ld-linux-x86-64.so.2\0";
        let mut buf = vec![0u8; 64 + 56 + interp.len()];
        buf[0..4].copy_from_slice(b"\x7fELF");
        buf[4] = 2; // 64-bit
        buf[5] = 1; // little-endian
        buf[32..40].copy_from_slice(&64u64.to_le_bytes()); // e_phoff
        buf[54..56].copy_from_slice(&56u16.to_le_bytes()); // e_phentsize
        buf[56..58].copy_from_slice(&1u16.to_le_bytes()); // e_phnum
        // Program header 0: PT_INTERP (3)
        buf[64..68].copy_from_slice(&3u32.to_le_bytes());
        buf[72..80].copy_from_slice(&120u64.to_le_bytes()); // p_offset
        buf[96..104].copy_from_slice(&(interp.len() as u64).to_le_bytes()); // p_filesz
        buf[120..120 + interp.len()].copy_from_slice(interp);
        fs::write(&elf, &buf).unwrap();

        assert_eq!(
            read_elf_interp(&elf).unwrap(),
            ElfInterp::Interp("/nix/store/abc-glibc-2.44/lib/ld-linux-x86-64.so.2".to_string())
        );
        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn closure_catches_missing_desktop_targets_and_dangling_bins() {
        let gen = make_temp_dir("closure-fail");
        fs::create_dir_all(gen.join("sw/bin")).unwrap();
        fs::create_dir_all(gen.join("etc/systemd/system")).unwrap();
        fs::create_dir_all(gen.join("etc/systemd/user")).unwrap();
        fs::create_dir_all(gen.join("etc/greetd")).unwrap();
        fs::create_dir_all(gen.join("sw/share/applications")).unwrap();

        fs::write(gen.join("etc/greetd/config.toml"), "[default_session]\n").unwrap();
        symlink("/nix/store/does-not-exist/bin/foo", gen.join("sw/bin/broken-link")).unwrap();
        fs::write(
            gen.join("etc/systemd/system/broken.service"),
            "[Unit]\nRequires=missing.target\n[Service]\nExecStart=/run/current-system/sw/bin/nope\n",
        )
        .unwrap();
        fs::write(
            gen.join("sw/share/applications/app.desktop"),
            "[Desktop Entry]\nName=App\nExec=missing-gui-bin %U\n",
        )
        .unwrap();

        let report = check_closure(&gen);
        assert!(!report.passed);
        assert_eq!(report.dangling_sw_bin, vec!["broken-link"]);
        assert!(report
            .missing_exec_start
            .iter()
            .any(|s| s.contains("broken.service")));
        assert!(report
            .missing_unit_deps
            .iter()
            .any(|s| s.contains("missing.target")));
        assert!(report
            .missing_desktop_targets
            .contains(&"graphical-session.target".to_string()));
        assert!(report
            .missing_desktop_exec
            .iter()
            .any(|s| s.contains("missing-gui-bin")));
        let _ = fs::remove_dir_all(&gen);
    }

    #[test]
    fn closure_honors_dropin_execstart_reset_and_passes_valid_gen() {
        let gen = make_temp_dir("closure-pass");
        write_exec(&gen.join("sw/bin/my-app"), "#!/bin/sh\necho ok\n");
        fs::create_dir_all(gen.join("etc/systemd/system/app.service.d")).unwrap();
        fs::write(
            gen.join("etc/systemd/system/multi-user.target"),
            "[Unit]\nDescription=Multi-User\n",
        )
        .unwrap();
        fs::write(
            gen.join("etc/systemd/system/app.service"),
            "[Unit]\n[Service]\nExecStart=/usr/bin/nonexistent-overridden\n[Install]\nWantedBy=multi-user.target\n",
        )
        .unwrap();
        fs::write(
            gen.join("etc/systemd/system/app.service.d/override.conf"),
            "[Service]\nExecStart=\nExecStart=-/run/current-system/sw/bin/my-app --flag\n",
        )
        .unwrap();
        fs::create_dir_all(gen.join("sw/share/applications")).unwrap();
        fs::write(
            gen.join("sw/share/applications/my-app.desktop"),
            "[Desktop Entry]\nExec=my-app %U\n",
        )
        .unwrap();

        let report = check_closure(&gen);
        assert!(report.passed, "unexpected failures: {}", format_closure_json(&report));
        let _ = fs::remove_dir_all(&gen);
    }
}
