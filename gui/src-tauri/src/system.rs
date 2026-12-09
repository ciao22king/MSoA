use serde::Serialize;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::thread;
use std::time::{Duration, Instant};

/// A probe must never hang the window: the path in Settings can be any file,
/// and a file that prints its version and then sleeps held `system_info` and
/// the Settings Test button for as long as it ran. Five seconds is far more
/// than `--version` or `sw_vers` needs. The output is also capped, so a
/// program that prints without stopping cannot fill memory waiting.
const PROBE_TIMEOUT: Duration = Duration::from_secs(5);
const PROBE_OUTPUT_LIMIT: usize = 64 * 1024;

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SystemInfo {
    pub os: String,
    pub os_version: String,
    pub cli_path: Option<String>,
    pub msoa_version: Option<String>,
    pub data_dir: Option<String>,
    pub model_present: bool,
}

/// Everything here is read from the machine or from the CLI itself: the window
/// shows no number it did not receive.
#[tauri::command]
pub async fn system_info(app: tauri::AppHandle) -> SystemInfo {
    let cli = crate::cli::resolve(&app, None);
    let version = cli.as_deref().and_then(version_of);
    let data_dir = cli.as_deref().and_then(data_dir_of);
    let model_present = data_dir
        .as_ref()
        .map(|dir| dir.join("ai").join("student.tsv").is_file())
        .unwrap_or(false);

    SystemInfo {
        os: os_name().to_string(),
        os_version: os_version(),
        cli_path: cli.map(|path| path.display().to_string()),
        msoa_version: version,
        data_dir: data_dir.map(|dir| dir.display().to_string()),
        model_present,
    }
}

/// `msoa --version` prints its own line, and the language is pinned to English
/// for this probe so the label stays the one the code looks for.
pub(crate) fn version_of(program: &Path) -> Option<String> {
    let mut command = crate::cli::command_for(program);
    command.arg("--version").env("MSOA_LANG", "en");
    let stdout = run_capped(&mut command, PROBE_TIMEOUT)?;
    let text = String::from_utf8_lossy(&stdout);
    for line in text.lines() {
        let trimmed = line.trim();
        if let Some(rest) = trimmed.strip_prefix("version:") {
            let value = rest.trim();
            // "no release tag installed (msoa --selfupdate ...)" is long: the
            // parenthesis is help, not part of the state.
            let short = value.split('(').next().unwrap_or(value).trim();
            if !short.is_empty() {
                return Some(short.to_string());
            }
        }
    }
    None
}

/// The CLI keeps its files next to itself: <root>/data for a checkout or an
/// install, <root>/../data for the Windows port inside the repository.
pub(crate) fn data_dir_of(program: &Path) -> Option<PathBuf> {
    let resolved = std::fs::canonicalize(program).unwrap_or_else(|_| program.to_path_buf());
    let bin = resolved.parent()?;
    let root = bin.parent()?;

    let mut candidates: Vec<PathBuf> = Vec::new();
    candidates.push(root.join("data"));
    candidates.push(bin.join("data"));
    if let Some(parent) = root.parent() {
        candidates.push(parent.join("data"));
    }
    candidates.into_iter().find(|candidate| candidate.is_dir())
}

fn os_name() -> &'static str {
    match std::env::consts::OS {
        "macos" => "macOS",
        "windows" => "Windows",
        "linux" => "Linux",
        other => other,
    }
}

#[cfg(target_os = "macos")]
pub(crate) fn os_version() -> String {
    capture("sw_vers", &["-productVersion"]).unwrap_or_else(|| "unknown".to_string())
}

#[cfg(all(unix, not(target_os = "macos")))]
pub(crate) fn os_version() -> String {
    capture("uname", &["-r"]).unwrap_or_else(|| "unknown".to_string())
}

#[cfg(windows)]
pub(crate) fn os_version() -> String {
    // ver prints "Microsoft Windows [Version 10.0.19045.3803]".
    let text = capture("cmd", &["/C", "ver"]).unwrap_or_default();
    if let Some(start) = text.find("[Version ") {
        let rest = &text[start + "[Version ".len()..];
        if let Some(end) = rest.find(']') {
            return rest[..end].trim().to_string();
        }
    }
    "unknown".to_string()
}

fn capture(program: &str, args: &[&str]) -> Option<String> {
    let mut command = Command::new(program);
    command.args(args);
    let stdout = run_capped(&mut command, PROBE_TIMEOUT)?;
    let text = String::from_utf8_lossy(&stdout).trim().to_string();
    if text.is_empty() {
        None
    } else {
        Some(text)
    }
}

/// Run a short probe with a deadline. On timeout the child (and, on Unix, its
/// whole process group, so a shell script's own children die with it) is
/// killed and `None` is returned; the reader thread is left detached in that
/// case, because its pipe can stay open in a grandchild even after the kill,
/// and joining it would reintroduce the hang this guard removes. On success
/// the output is what the probe printed, up to `PROBE_OUTPUT_LIMIT` bytes.
fn run_capped(command: &mut Command, budget: Duration) -> Option<Vec<u8>> {
    command
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    #[cfg(unix)]
    {
        use std::os::unix::process::CommandExt;
        // SAFETY: the closure only calls setpgid(0, 0) on the child before
        // exec; it touches no Rust state.
        unsafe {
            command.pre_exec(|| {
                extern "C" {
                    fn setpgid(pid: i32, pgid: i32) -> i32;
                }
                if setpgid(0, 0) != 0 {
                    return Err(std::io::Error::last_os_error());
                }
                Ok(())
            });
        }
    }
    let mut child: Child = command.spawn().ok()?;
    let mut stdout = child.stdout.take()?;
    let reader = thread::spawn(move || {
        let mut buf: Vec<u8> = Vec::new();
        let mut chunk = [0u8; 4096];
        loop {
            match stdout.read(&mut chunk) {
                Ok(0) | Err(_) => break,
                Ok(n) => {
                    if buf.len() < PROBE_OUTPUT_LIMIT {
                        let keep = (PROBE_OUTPUT_LIMIT - buf.len()).min(n);
                        buf.extend_from_slice(&chunk[..keep]);
                    }
                }
            }
        }
        buf
    });
    let started = Instant::now();
    let mut timed_out = false;
    loop {
        match child.try_wait() {
            Ok(Some(_)) => break,
            Ok(None) => {
                if started.elapsed() >= budget {
                    timed_out = true;
                    kill_probe(&mut child);
                    let _ = child.wait();
                    break;
                }
                thread::sleep(Duration::from_millis(20));
            }
            Err(_) => {
                let _ = child.kill();
                break;
            }
        }
    }
    if timed_out {
        return None;
    }
    reader.join().ok()
}

#[cfg(unix)]
fn kill_probe(child: &mut Child) {
    // Negative pid: every process in the group the pre_exec set up.
    extern "C" {
        fn kill(pid: i32, sig: i32) -> i32;
    }
    const SIGKILL: i32 = 9;
    let pgid = child.id() as i32;
    let sent = unsafe { kill(-pgid, SIGKILL) };
    if sent != 0 {
        let _ = child.kill();
    }
}

#[cfg(not(unix))]
fn kill_probe(child: &mut Child) {
    let _ = child.kill();
}

#[cfg(test)]
mod tests {
    use super::*;

    fn probe_script(name: &str, body: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("msoa-probe-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("temp dir");
        let path = dir.join(name);
        std::fs::write(&path, body).expect("write probe");
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755))
                .expect("chmod probe");
        }
        path
    }

    #[cfg(unix)]
    #[test]
    fn a_probe_that_never_exits_times_out() {
        let script = probe_script("hang.sh", "#!/bin/sh\nprintf 'version: 9\\n'\nsleep 10\n");
        let started = Instant::now();
        let mut command = Command::new(&script);
        command.arg("--version");
        let out = run_capped(&mut command, Duration::from_millis(500));
        assert!(out.is_none(), "a hung probe must report nothing");
        assert!(
            started.elapsed() < Duration::from_secs(5),
            "a hung probe came back after {:?}",
            started.elapsed()
        );
    }

    #[cfg(unix)]
    #[test]
    fn a_fast_probe_still_answers() {
        let script = probe_script("ok.sh", "#!/bin/sh\nprintf 'version: 1.2.3\\n'\n");
        assert_eq!(version_of(&script).as_deref(), Some("1.2.3"));
    }
}
