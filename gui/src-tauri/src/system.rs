use serde::Serialize;
use std::path::{Path, PathBuf};
use std::process::Command;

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
    let output = crate::cli::command_for(program)
        .arg("--version")
        .env("MSOA_LANG", "en")
        .output()
        .ok()?;
    let text = String::from_utf8_lossy(&output.stdout);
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
    let output = Command::new(program).args(args).output().ok()?;
    let text = String::from_utf8_lossy(&output.stdout).trim().to_string();
    if text.is_empty() {
        None
    } else {
        Some(text)
    }
}
