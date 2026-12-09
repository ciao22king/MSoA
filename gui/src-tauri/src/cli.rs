use serde::Serialize;
use std::collections::HashMap;
use std::env;
use std::fs;
use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};
use tauri::{AppHandle, Emitter, Manager, State};

pub const NO_CLI: &str = "no msoa command found — set its path in Settings";

/// How long the run waiter still waits for the output pipes to drain after
/// the child has exited, before it reports the run as done. A grandchild the
/// child started can keep stdout open indefinitely; without a deadline the
/// `done` event would not fire until that writer closes the pipe.
const DRAIN_TIMEOUT: Duration = Duration::from_secs(2);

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

/// One line of the registry the CLI keeps in `apps.tsv`: apps it translated.
#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TranslatedApp {
    pub name: String,
    pub path: String,
    pub version: String,
    pub bundle_id: String,
    pub recorded_at: String,
}

/// `path` empty means "ignore the path in Settings and look again" (the Detect
/// button); no argument at all means "use the path in Settings if it is there".
#[tauri::command]
pub fn msoa_which(app: AppHandle, path: Option<String>) -> Option<String> {
    resolve(&app, path.as_deref()).map(|found| found.display().to_string())
}

/// What the Test button in Settings reads for the path in the field: whether it
/// runs, and the version and data folder that command reports for itself.
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CliProbe {
    pub path: Option<String>,
    pub version: Option<String>,
    pub data_dir: Option<String>,
    pub error: Option<String>,
}

#[tauri::command]
pub fn msoa_probe(app: AppHandle, path: Option<String>) -> CliProbe {
    let typed = path
        .as_deref()
        .map(str::trim)
        .filter(|value| !value.is_empty());
    match resolve(&app, typed) {
        Some(found) => {
            let version = crate::system::version_of(&found);
            let data_dir = crate::system::data_dir_of(&found).map(|dir| dir.display().to_string());
            let resolved = found.display().to_string();
            // A file that runs is not necessarily MSoA: the probe asks it, and
            // says what it got back instead of accepting any binary.
            let error = if version.is_none() {
                Some(format!("{resolved} did not answer --version like msoa"))
            } else {
                None
            };
            CliProbe {
                path: Some(resolved),
                version,
                data_dir,
                error,
            }
        }
        None => CliProbe {
            path: None,
            version: None,
            data_dir: None,
            error: Some(match typed {
                Some(value) => format!("{value} is not a file the window can run"),
                None => NO_CLI.to_string(),
            }),
        },
    }
}

/// Starts the CLI and returns at once: the lines arrive as `msoa://output`
/// events and the exit code as `msoa://done`.
///
/// `program` runs something else than the CLI through the same pipes: the Run
/// screen hands it a translated app bundle, because the CLI has no command that
/// launches one without translating it again. `cwd` is the working directory.
#[tauri::command]
pub fn msoa_run(
    app: AppHandle,
    runs: State<'_, Runs>,
    argv: Vec<String>,
    run_id: String,
    program: Option<String>,
    cwd: Option<String>,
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
    let requested = program
        .as_deref()
        .map(str::trim)
        .filter(|value| !value.is_empty());
    let program = match requested {
        Some(value) => app_executable(Path::new(value))?,
        None => resolve(&app, None).ok_or_else(|| NO_CLI.to_string())?,
    };

    let mut command = command_for(&program);
    command
        .args(&argv)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .env("MSOA_LANG", language(&settings));
    let mut directory = cwd
        .as_deref()
        .map(str::trim)
        .filter(|value| !value.is_empty())
        .map(PathBuf::from);
    if directory.is_none() && requested.is_some() {
        directory = program.parent().map(Path::to_path_buf);
    }
    if let Some(directory) = directory {
        command.current_dir(directory);
    }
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
    // Claim the id atomically, here where the child exists. The check at the
    // top of this command only gave an early error; between it and this
    // insert a second call with the same id could pass the check, spawn its
    // own child, and then overwrite the first entry here — leaving the first
    // run un-stoppable and its `done` event racing the second. So: insert
    // only into the free slot, and kill our own just-spawned child when the
    // slot was already taken.
    if let Err(error) = claim_run(&runs.0, &run_id, Arc::clone(&run)) {
        // We spawned a child we cannot register: kill and reap it so the
        // loser of the claim leaves no process behind.
        if let Ok(mut child) = run.child.lock() {
            let _ = child.kill();
            let _ = child.wait();
        }
        return Err(error);
    }

    // Each reader reports on this channel when its pipe reaches EOF. The
    // waiter below waits on it with a deadline (DRAIN_TIMEOUT): a child that
    // exits while a grandchild it started keeps the pipe open must not hold
    // the window in "running" until that writer closes it.
    let (drained_tx, drained_rx) = mpsc::channel::<()>();
    let out_app = app.clone();
    let out_id = run_id.clone();
    let out_tx = drained_tx.clone();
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
        let _ = out_tx.send(());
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
        let _ = drained_tx.send(());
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

        // The readers normally drain the pipes before the last event, so
        // the log is complete by the time the window is told the run ended.
        // But the wait is bounded: if a writer the child spawned outlives
        // it, the done event still fires after DRAIN_TIMEOUT. Joining the
        // reader threads is what no longer happens — their handles are
        // dropped here, and a reader still blocked on a live pipe ends on
        // its own when the pipe finally closes (its events keep the old
        // run id, so the window ignores any line that arrives late).
        let deadline = Instant::now() + DRAIN_TIMEOUT;
        for _ in 0..2 {
            let left = deadline.saturating_duration_since(Instant::now());
            if left.is_zero() || drained_rx.recv_timeout(left).is_err() {
                break;
            }
        }
        drop(out_thread);
        drop(err_thread);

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

/// Where the CLI keeps its own state: the registry of translated apps lives in
/// `apps.tsv` under it. `MSOAg_*` is the macOS name, `MSOA_STATE_DIR` the one
/// the Windows port reads; the rest are the platform defaults both use.
fn state_dirs() -> Vec<PathBuf> {
    let mut dirs: Vec<PathBuf> = Vec::new();
    for name in ["MSOAg_STATE_DIR", "MSOA_STATE_DIR"] {
        if let Some(value) = env::var_os(name) {
            dirs.push(PathBuf::from(value));
        }
    }
    if let Some(home) = env::var_os("HOME") {
        let home = PathBuf::from(home);
        if cfg!(target_os = "macos") {
            dirs.push(
                home.join("Library")
                    .join("Application Support")
                    .join("MSoA"),
            );
        }
        if cfg!(all(unix, not(target_os = "macos"))) {
            dirs.push(home.join(".config").join("MSoA"));
        }
    }
    if let Some(local) = env::var_os("LOCALAPPDATA") {
        dirs.push(PathBuf::from(local).join("MSoA"));
    }
    if let Some(config) = env::var_os("XDG_CONFIG_HOME") {
        dirs.push(PathBuf::from(config).join("MSoA"));
    }
    dirs
}

/// The apps the CLI recorded as translated, newest registry line last. Only
/// paths that still exist are listed: a deleted copy is not runnable.
#[tauri::command]
pub fn msoa_apps() -> Vec<TranslatedApp> {
    let mut apps: Vec<TranslatedApp> = Vec::new();
    for dir in state_dirs() {
        let text = match fs::read_to_string(dir.join("apps.tsv")) {
            Ok(text) => text,
            Err(_) => continue,
        };
        for line in text.lines() {
            let fields: Vec<&str> = line.split('\t').collect();
            let path = match fields.first() {
                Some(value) => value.trim(),
                None => continue,
            };
            if path.is_empty() || apps.iter().any(|app| app.path == path) {
                continue;
            }
            let bundle = Path::new(path);
            if !bundle.is_dir() {
                continue;
            }
            let name = bundle
                .file_stem()
                .and_then(|value| value.to_str())
                .unwrap_or(path)
                .to_string();
            apps.push(TranslatedApp {
                name,
                path: path.to_string(),
                version: fields.get(1).copied().unwrap_or("").trim().to_string(),
                bundle_id: fields.get(2).copied().unwrap_or("").trim().to_string(),
                recorded_at: fields.get(3).copied().unwrap_or("").trim().to_string(),
            });
        }
    }
    apps.sort_by(|left, right| {
        left.name
            .to_lowercase()
            .cmp(&right.name.to_lowercase())
            .then(left.path.cmp(&right.path))
    });
    apps
}

/// A bundle is started through the executable inside it: the one named like the
/// bundle, or the only one in `Contents/MacOS`. Files are started as they are.
fn app_executable(program: &Path) -> Result<PathBuf, String> {
    if !program.is_dir() {
        return Ok(program.to_path_buf());
    }
    let bin = program.join("Contents").join("MacOS");
    if !bin.is_dir() {
        return Err(format!("{} is not an app bundle", program.display()));
    }
    if let Some(stem) = program.file_stem() {
        let named = bin.join(stem);
        if named.is_file() {
            return Ok(named);
        }
    }
    let mut found: Vec<PathBuf> = Vec::new();
    if let Ok(entries) = fs::read_dir(&bin) {
        for entry in entries.flatten() {
            let path = entry.path();
            if path.is_file() {
                found.push(path);
            }
        }
    }
    if found.len() == 1 {
        return Ok(found.remove(0));
    }
    Err(format!("no single executable in {}", bin.display()))
}

/// The plugin file the CLI reads: `name<TAB>stage<TAB>command`. Overridable
/// with the same variables the shell and the PowerShell port honour.
fn plugins_path() -> PathBuf {
    for name in ["MSOAg_PLUGIN_FILE", "MSOA_PLUGIN_FILE"] {
        if let Some(value) = env::var_os(name) {
            let path = PathBuf::from(value);
            if !path.as_os_str().is_empty() {
                return path;
            }
        }
    }
    if cfg!(target_os = "macos") || !cfg!(windows) {
        if let Some(home) = env::var_os("HOME") {
            return PathBuf::from(home).join(".msoa").join("plugins.tsv");
        }
    }
    if let Some(appdata) = env::var_os("APPDATA") {
        return PathBuf::from(appdata).join("MSoA").join("plugins.tsv");
    }
    if let Some(home) = env::var_os("HOME") {
        return PathBuf::from(home).join(".msoa").join("plugins.tsv");
    }
    PathBuf::from("plugins.tsv")
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PluginFile {
    pub path: String,
    pub text: String,
}

/// The plugin file as it is on disk: the window edits the same lines the CLI
/// runs, comments and order included.
#[tauri::command]
pub fn plugins_load() -> PluginFile {
    let path = plugins_path();
    let text = fs::read_to_string(&path).unwrap_or_default();
    PluginFile {
        path: path.display().to_string(),
        text,
    }
}

/// Writes the whole file back — comments, blank lines and order included — in
/// one move, so the CLI never reads a half-written plugin list.
#[tauri::command]
pub fn plugins_save(text: String) -> Result<PluginFile, String> {
    let path = plugins_path();
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)
            .map_err(|error| format!("could not create {}: {error}", parent.display()))?;
    }
    let staged = path.with_extension("tsv.new");
    fs::write(&staged, &text)
        .map_err(|error| format!("could not write {}: {error}", staged.display()))?;
    fs::rename(&staged, &path)
        .map_err(|error| format!("could not replace {}: {error}", path.display()))?;
    Ok(PluginFile {
        path: path.display().to_string(),
        text,
    })
}

/// One line of `msoa history`: a report file the CLI wrote.
#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Report {
    pub path: String,
    /// The file name without `.log`: YYYYMMDD-HHMMSS.
    pub name: String,
    pub when: String,
    pub input: String,
    pub host: String,
    pub version: String,
    pub result: String,
}

fn report_field(text: &str, key: &str) -> String {
    for line in text.lines() {
        if let Some((left, right)) = line.split_once(':') {
            if left.trim() == key {
                return right.trim().to_string();
            }
        }
    }
    String::new()
}

/// Every report under the CLI's own `reports` folder, newest first.
#[tauri::command]
pub fn msoa_reports() -> Vec<Report> {
    let mut reports: Vec<Report> = Vec::new();
    for dir in state_dirs() {
        let entries = match fs::read_dir(dir.join("reports")) {
            Ok(entries) => entries,
            Err(_) => continue,
        };
        for entry in entries.flatten() {
            let path = entry.path();
            if path.extension().and_then(|value| value.to_str()) != Some("log") {
                continue;
            }
            let shown = path.display().to_string();
            if reports.iter().any(|report| report.path == shown) {
                continue;
            }
            let text = fs::read_to_string(&path).unwrap_or_default();
            let name = path
                .file_stem()
                .and_then(|value| value.to_str())
                .unwrap_or("")
                .to_string();
            let version = text
                .lines()
                .next()
                .unwrap_or("")
                .trim()
                .trim_start_matches("MSoA ")
                .to_string();
            reports.push(Report {
                path: shown,
                name,
                when: report_field(&text, "date"),
                input: report_field(&text, "input"),
                host: report_field(&text, "host"),
                version,
                result: report_field(&text, "result"),
            });
        }
    }
    reports.sort_by(|left, right| right.name.cmp(&left.name));
    reports
}

/// The text of one report. Only the files the listing just returned, so the
/// window cannot read anything else on the machine.
#[tauri::command]
pub fn msoa_report_text(path: String) -> Result<String, String> {
    let wanted = Path::new(&path);
    let parent = match wanted.parent() {
        Some(value) => value.to_path_buf(),
        None => return Err("not a report file".to_string()),
    };
    let mut allowed = false;
    for dir in state_dirs() {
        if parent == dir.join("reports") {
            allowed = true;
            break;
        }
    }
    if !allowed {
        return Err("not a report file".to_string());
    }
    fs::read_to_string(wanted)
        .map_err(|error| format!("could not read {}: {error}", wanted.display()))
}

/// Atomically claim `run_id` in the table: the first caller wins, the second
/// gets its id back as the error. `msoa_run` used a check-then-insert across
/// the spawn, which let two parallel calls with the same id both spawn (the
/// second insert overwrote the first run, leaving it un-stoppable).
fn claim_run(
    table: &Mutex<HashMap<String, Arc<Run>>>,
    run_id: &str,
    run: Arc<Run>,
) -> Result<(), String> {
    use std::collections::hash_map::Entry;
    let mut table = table
        .lock()
        .map_err(|_| "the run table is locked".to_string())?;
    match table.entry(run_id.to_string()) {
        Entry::Vacant(slot) => {
            slot.insert(run);
            Ok(())
        }
        Entry::Occupied(_) => Err(format!("{run_id} is already running")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::process::Command;

    fn dummy_run() -> Arc<Run> {
        let child = Command::new(if cfg!(windows) { "cmd" } else { "/bin/true" })
            .args(if cfg!(windows) {
                vec!["/C", "ver"]
            } else {
                vec![]
            })
            .spawn()
            .expect("dummy child");
        Arc::new(Run {
            child: Mutex::new(child),
            stopped: AtomicBool::new(false),
        })
    }

    #[test]
    fn a_run_id_can_be_claimed_once() {
        let table: Mutex<HashMap<String, Arc<Run>>> = Mutex::new(HashMap::new());
        let runs: Vec<Arc<Run>> = (0..8).map(|_| dummy_run()).collect();
        let outcomes: Vec<Result<(), String>> = runs
            .into_iter()
            .map(|run| claim_run(&table, "run-1", run))
            .collect();
        let won = outcomes.iter().filter(|r| r.is_ok()).count();
        assert_eq!(won, 1, "exactly one claim must win: {outcomes:?}");
        assert_eq!(table.lock().unwrap().len(), 1);
    }
}
