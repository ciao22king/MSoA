mod cli;
mod settings;
mod system;

use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

/// A window that does not open leaves nothing behind on screen: no dialog, no
/// message, no console. So every launch writes what it did to a file the user
/// can read afterwards — `~/Library/Logs/MSoA/gui.log` on macOS, which is the
/// folder Console.app already lists.
const LOG_LIMIT: u64 = 256 * 1024;

/// `~/Library/Logs/MSoA/gui.log` on macOS, `%LOCALAPPDATA%\MSoA\gui.log` on
/// Windows, the XDG state folder everywhere else.
pub fn log_path() -> Option<PathBuf> {
    let home = std::env::var_os("HOME").map(PathBuf::from);
    if cfg!(target_os = "macos") {
        return home.map(|home| {
            home.join("Library")
                .join("Logs")
                .join("MSoA")
                .join("gui.log")
        });
    }
    if cfg!(windows) {
        return std::env::var_os("LOCALAPPDATA")
            .map(|base| PathBuf::from(base).join("MSoA").join("gui.log"));
    }
    home.map(|home| {
        home.join(".local")
            .join("state")
            .join("MSoA")
            .join("gui.log")
    })
}

/// One line, appended, and never fatal: a window that cannot start must not
/// fail again because its log could not be written. The same line goes to
/// stderr, so running the binary from Terminal shows it live.
pub fn log(line: &str) {
    eprintln!("msoa-gui: {line}");
    let Some(path) = log_path() else {
        return;
    };
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    // Keep the newest launch readable: one older file is enough to compare.
    if fs::metadata(&path)
        .map(|meta| meta.len() > LOG_LIMIT)
        .unwrap_or(false)
    {
        let _ = fs::rename(&path, path.with_extension("log.1"));
    }
    if let Ok(mut file) = OpenOptions::new().create(true).append(true).open(&path) {
        let _ = writeln!(file, "{} {}", stamp(), line);
    }
}

/// A panic in the window — a webview method this macOS does not have, an
/// unwrap on a missing file — is written down before the process dies.
fn install_panic_log() {
    let previous = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        let message = if let Some(text) = info.payload().downcast_ref::<&str>() {
            (*text).to_string()
        } else if let Some(text) = info.payload().downcast_ref::<String>() {
            text.clone()
        } else {
            "panic without a message".to_string()
        };
        let place = info
            .location()
            .map(|location| format!("{}:{}", location.file(), location.line()))
            .unwrap_or_else(|| "an unknown place".to_string());
        log(&format!("panic at {place}: {message}"));
        previous(info);
    }));
}

pub fn run() {
    install_panic_log();
    log(&format!(
        "starting MSoA {} on {} {}",
        env!("CARGO_PKG_VERSION"),
        std::env::consts::OS,
        system::os_version()
    ));
    log(&format!(
        "log file: {}",
        log_path()
            .map(|path| path.display().to_string())
            .unwrap_or_else(|| "none (no home folder)".to_string())
    ));

    let result = tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_opener::init())
        .manage(cli::Runs::default())
        .invoke_handler(tauri::generate_handler![
            cli::msoa_which,
            cli::msoa_probe,
            cli::msoa_run,
            cli::msoa_stop,
            cli::msoa_apps,
            cli::plugins_load,
            cli::plugins_save,
            cli::msoa_reports,
            cli::msoa_report_text,
            settings::settings_folder,
            settings::settings_load,
            settings::settings_save,
            system::system_info,
        ])
        .setup(|_app| {
            // Reached only when the event loop, the app delegate and the
            // window itself were made. A log that stops before this line
            // means the failure happened while starting Tauri, not in a
            // command the window asked for.
            log("setup: the app delegate is up and the window is being made");
            Ok(())
        })
        .run(tauri::generate_context!());

    match result {
        Ok(()) => log("the window closed, the app exits"),
        Err(error) => {
            log(&format!("the window could not be made: {error}"));
            std::process::exit(1);
        }
    }
}

fn stamp() -> String {
    let seconds = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|elapsed| elapsed.as_secs() as i64)
        .unwrap_or(0);
    let days = seconds.div_euclid(86_400);
    let rest = seconds.rem_euclid(86_400);
    let (year, month, day) = civil_from_days(days);
    format!(
        "{year:04}-{month:02}-{day:02}T{:02}:{:02}:{:02}Z",
        rest / 3_600,
        (rest % 3_600) / 60,
        rest % 60
    )
}

/// Days since 1970 to a civil date (Howard Hinnant's algorithm), so the log
/// carries a date without a date crate.
fn civil_from_days(days: i64) -> (i64, u32, u32) {
    let shifted = days + 719_468;
    let era = shifted.div_euclid(146_097);
    let day_of_era = shifted.rem_euclid(146_097);
    let year_of_era =
        (day_of_era - day_of_era / 1_460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let year = year_of_era + era * 400;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let month_position = (5 * day_of_year + 2) / 153;
    let day = (day_of_year - (153 * month_position + 2) / 5 + 1) as u32;
    let month = if month_position < 10 {
        month_position + 3
    } else {
        month_position - 9
    } as u32;
    (if month <= 2 { year + 1 } else { year }, month, day)
}
