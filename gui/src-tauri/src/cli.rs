use serde::Serialize;
use std::collections::HashMap;
use std::env;
use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};
use tauri::{AppHandle, Emitter, Manager, State};

pub const NO_CLI: &str = "no msoa command found — set its path in Settings";

/// Every run the window started, so a Stop can find its child.
#[derive(Default)]
pub struct Runs(pub Mutex<HashMap<String, Arc<Run>>>);

pub struct Run {
    child: Mutex<Child>,
    stopped: AtomicBool,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct OutputEvent {
    run_id: String,
    stream: &'static str,
    line: String,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct DoneEvent {
    run_id: String,
    code: i32,
    ms: u64,
}

/// `path` empty means "ignore the path in Settings and look again" (the Detect
/// button); no argument at all means "use the path in Settings if it is there".
#[tauri::command]
pub fn msoa_which(app: AppHandle, path: Option<String>) -> Option<String> {
    resolve(&app, path.as_deref()).map(|found| found.display().to_string())
}

/// Starts the CLI and returns at once: the lines arrive as `msoa://output`
/// events and the exit code as `msoa://done`.
#[tauri::command]
pub fn msoa_run(
    app: AppHandle,
    runs: State<'_, Runs>,
    argv: Vec<String>,
    run_id: String,
) -> Result<(), String> {
    {
        let table = runs
            .0
            .lock()
            .map_err(|_| "the run table is locked".to_string())?;
        if table.contains_key(&run_id) {
            return Err(format!("{run_id} is already running"));
        }
    }

    let settings = crate::settings::read(&app);
    let program = resolve(&app, None).ok_or_else(|| NO_CLI.to_string())?;

    let mut command = command_for(&program);
    command
        .args(&argv)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .env("MSOA_LANG", language(&settings));
    let data_dir = settings.data_dir.trim();
    if !data_dir.is_empty() {
        // The CLI's own overrides: the macOS script reads MSOAg_DATA, the
        // Windows port reads MSOA_DATA.
        command
            .env("MSOAg_DATA", data_dir)
            .env("MSOA_DATA", data_dir);
    }
    hide_console(&mut command);

    let mut child = command
        .spawn()
        .map_err(|error| format!("could not start {}: {error}", program.display()))?;
    let stdout = child
        .stdout
        .take()
        .ok_or_else(|| format!("{} gave no stdout", program.display()))?;
    let stderr = child
        .stderr
        .take()
        .ok_or_else(|| format!("{} gave no stderr", program.display()))?;

    let run = Arc::new(Run {
        child: Mutex::new(child),
        stopped: AtomicBool::new(false),
    });
    runs.0
        .lock()
        .map_err(|_| "the run table is locked".to_string())?
        .insert(run_id.clone(), Arc::clone(&run));

    let out_app = app.clone();
    let out_id = run_id.clone();
    let out_thread = thread::spawn(move || {
        pump(stdout, |line| {
            let _ = out_app.emit(
                "msoa://output",
                OutputEvent {
                    run_id: out_id.clone(),
                    stream: "stdout",
                    line,
                },
            );
        });
    });

    let err_app = app.clone();
    let err_id = run_id.clone();
    let err_thread = thread::spawn(move || {
        pump(stderr, |line| {
            let _ = err_app.emit(
                "msoa://output",
                OutputEvent {
                    run_id: err_id.clone(),
                    stream: "stderr",
                    line,
                },
            );
        });
    });

    thread::spawn(move || {
        let started = Instant::now();
        let mut code = -1;
        loop {
            let exit = {
                let mut child = match run.child.lock() {
                    Ok(child) => child,
                    Err(_) => break,
                };
                match child.try_wait() {
                    Ok(Some(status)) => Some(status.code().unwrap_or(-1)),
                    Ok(None) => None,
                    Err(_) => Some(-1),
                }
            };
            match exit {
                Some(found) => {
                    code = found;
                    break;
                }
                None => thread::sleep(Duration::from_millis(40)),
            }
        }

        // The readers drain the pipes before the last event, so the log is
        // complete by the time the window is told the run ended.
        let _ = out_thread.join();
        let _ = err_thread.join();

        let code = if run.stopped.load(Ordering::SeqCst) {
            124
        } else {
            code
        };
        let _ = app.emit(
            "msoa://done",
            DoneEvent {
                run_id: run_id.clone(),
                code,
                ms: started.elapsed().as_millis() as u64,
            },
        );
        if let Some(state) = app.try_state::<Runs>() {
            if let Ok(mut table) = state.0.lock() {
                table.remove(&run_id);
            }
        }
    });

    Ok(())
}

#[tauri::command]
pub fn msoa_stop(runs: State<'_, Runs>, run_id: String) -> Result<(), String> {
    let run = {
        let table = runs
            .0
            .lock()
            .map_err(|_| "the run table is locked".to_string())?;
        table.get(&run_id).cloned()
    };
    let run = run.ok_or_else(|| format!("no run called {run_id}"))?;
    run.stopped.store(true, Ordering::SeqCst);

    let mut child = run
        .child
        .lock()
        .map_err(|_| "the run is locked".to_string())?;
    match child.kill() {
        Ok(()) => Ok(()),
        // Already gone: the waiter has the code and will report 124.
        Err(error)
            if matches!(
                error.kind(),
                std::io::ErrorKind::NotFound | std::io::ErrorKind::InvalidInput
            ) =>
        {
            Ok(())
        }
        Err(error) => Err(format!("could not stop the run: {error}")),
    }
}

fn language(settings: &crate::settings::Settings) -> String {
    match settings.language.as_str() {
        "en" | "it" | "ja" => settings.language.clone(),
        _ => env::var("MSOA_LANG").unwrap_or_else(|_| "en".to_string()),
    }
}

/// One line at a time, lossy on bytes that are not UTF-8: a log is not worth a
/// panic, and a Windows tool can still emit a stray code page byte.
fn pump<R: Read>(reader: R, mut send: impl FnMut(String)) {
    let mut reader = BufReader::new(reader);
    let mut bytes: Vec<u8> = Vec::new();
    loop {
        bytes.clear();
        match reader.read_until(b'\n', &mut bytes) {
            Ok(0) => break,
            Ok(_) => {
                while bytes
                    .last()
                    .map(|byte| *byte == b'\n' || *byte == b'\r')
                    .unwrap_or(false)
                {
                    bytes.pop();
                }
                send(String::from_utf8_lossy(&bytes).into_owned());
            }
            Err(_) => break,
        }
    }
}

/// The order the spec asks for: the override, then PATH, then the fixed places,
/// then the checkout this window was built from.
pub(crate) fn resolve(app: &AppHandle, explicit: Option<&str>) -> Option<PathBuf> {
    if let Some(value) = explicit {
        let trimmed = value.trim();
        if trimmed.is_empty() {
            return detect();
        }
        let candidate = PathBuf::from(trimmed);
        return if candidate.is_file() {
            Some(candidate)
        } else {
            None
        };
    }

    let configured = crate::settings::read(app).cli_path;
    let trimmed = configured.trim();
    if !trimmed.is_empty() {
        let candidate = PathBuf::from(trimmed);
        if candidate.is_file() {
            return Some(candidate);
        }
    }
    detect()
}

fn detect() -> Option<PathBuf> {
    if let Some(found) = from_path() {
        return Some(found);
    }
    for fixed in fixed_locations() {
        if fixed.is_file() {
            return Some(fixed);
        }
    }
    checkout_locations()
        .into_iter()
        .find(|candidate| candidate.is_file())
}

fn from_path() -> Option<PathBuf> {
    let path = env::var_os("PATH")?;
    for dir in env::split_paths(&path) {
        for name in program_names() {
            let candidate = dir.join(name);
            if candidate.is_file() {
                return Some(candidate);
            }
        }
    }
    None
}

fn fixed_locations() -> Vec<PathBuf> {
    let mut places: Vec<PathBuf> = Vec::new();
    if cfg!(unix) {
        places.push(PathBuf::from("/usr/local/bin/msoa"));
    }
    if cfg!(target_os = "macos") {
        places.push(PathBuf::from("/opt/homebrew/bin/msoa"));
    }
    if cfg!(windows) {
        if let Some(base) = env::var_os("LOCALAPPDATA") {
            places.push(PathBuf::from(base).join("MSoA").join("msoa.exe"));
        }
    }
    places
}

fn checkout_locations() -> Vec<PathBuf> {
    let mut roots: Vec<PathBuf> = Vec::new();
    // gui/src-tauri -> gui -> the repository.
    roots.push(
        PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("..")
            .join(".."),
    );
    if let Ok(executable) = env::current_exe() {
        if let Some(dir) = executable.parent() {
            roots.push(dir.to_path_buf());
            roots.push(dir.join("..").join("..").join(".."));
        }
    }
    if let Ok(cwd) = env::current_dir() {
        roots.push(cwd);
    }

    let mut places: Vec<PathBuf> = Vec::new();
    for root in roots {
        for script in checkout_scripts() {
            places.push(root.join(script));
        }
    }
    places
}

#[cfg(windows)]
fn program_names() -> &'static [&'static str] {
    &["msoa.exe", "msoa.cmd", "msoa.bat"]
}

#[cfg(not(windows))]
fn program_names() -> &'static [&'static str] {
    &["msoa"]
}

#[cfg(windows)]
fn checkout_scripts() -> &'static [&'static str] {
    &["win/bin/msoa.cmd", "win/bin/msoa.exe", "win/bin/msoa.ps1"]
}

#[cfg(not(windows))]
fn checkout_scripts() -> &'static [&'static str] {
    &["msoa.sh", "bin/msoa"]
}

pub(crate) fn command_for(program: &Path) -> Command {
    if let Some(command) = windows_wrapper(program) {
        return command;
    }
    Command::new(program)
}

/// Windows cannot start a .cmd or a .ps1 with CreateProcess, so those two go
/// through the shell wrapper that owns them — still with no shell string.
#[cfg(windows)]
fn windows_wrapper(program: &Path) -> Option<Command> {
    let extension = program
        .extension()
        .and_then(|value| value.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    if extension == "cmd" || extension == "bat" {
        let mut command = Command::new("cmd");
        command.arg("/C").arg(program);
        return Some(command);
    }
    if extension == "ps1" {
        let mut command = Command::new("powershell.exe");
        command
            .arg("-NoProfile")
            .arg("-ExecutionPolicy")
            .arg("Bypass")
            .arg("-File")
            .arg(program);
        return Some(command);
    }
    None
}

#[cfg(not(windows))]
fn windows_wrapper(_program: &Path) -> Option<Command> {
    None
}

#[cfg(windows)]
fn hide_console(command: &mut Command) {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    command.creation_flags(CREATE_NO_WINDOW);
}

#[cfg(not(windows))]
fn hide_console(_command: &mut Command) {}
