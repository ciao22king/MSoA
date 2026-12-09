use serde::{Deserialize, Serialize};
use std::fs;
use std::path::PathBuf;
use tauri::Manager;

/// The five things the window remembers. Unknown keys in the file are ignored,
/// and a value outside the allowed set falls back to the default instead of
/// taking the whole file down with it.
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Settings {
    pub language: String,
    pub theme: String,
    pub cli_path: String,
    pub data_dir: String,
    pub reduce_motion: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            language: "en".to_string(),
            theme: "system".to_string(),
            cli_path: String::new(),
            data_dir: String::new(),
            reduce_motion: false,
        }
    }
}

fn clean(mut settings: Settings) -> Settings {
    if !matches!(settings.language.as_str(), "en" | "it" | "ja") {
        settings.language = "en".to_string();
    }
    if !matches!(settings.theme.as_str(), "light" | "dark" | "system") {
        settings.theme = "system".to_string();
    }
    settings
}

fn file(app: &tauri::AppHandle) -> Result<PathBuf, String> {
    let dir = app
        .path()
        .app_config_dir()
        .map_err(|error| format!("no config folder: {error}"))?;
    Ok(dir.join("settings.json"))
}

/// Read for the bridge itself: a missing or broken file is the default, never
/// an error, because a bad settings file must not stop a run.
pub fn read(app: &tauri::AppHandle) -> Settings {
    match file(app) {
        Ok(path) => match fs::read_to_string(&path) {
            Ok(text) => serde_json::from_str::<Settings>(&text)
                .map(clean)
                .unwrap_or_default(),
            Err(_) => Settings::default(),
        },
        Err(_) => Settings::default(),
    }
}

/// The folder settings.json lives in, so Settings can open it in the file
/// manager without guessing the platform's paths.
#[tauri::command]
pub fn settings_folder(app: tauri::AppHandle) -> Result<String, String> {
    app.path()
        .app_config_dir()
        .map(|dir| dir.display().to_string())
        .map_err(|error| format!("no config folder: {error}"))
}

#[tauri::command]
pub fn settings_load(app: tauri::AppHandle) -> Settings {
    read(&app)
}

/// Write through a sibling temp file and rename, like `plugins_save`:
/// `fs::write` truncates `settings.json` first, so a crash or a kill in the
/// middle of the write left invalid JSON behind, and `read` then fell back
/// to defaults — losing the configured CLI path, language and theme. With
/// temp+rename the destination keeps the old complete file until the new
/// one is fully written. A leftover `.new` file is harmless: the next save
/// overwrites it.
#[tauri::command]
pub fn settings_save(app: tauri::AppHandle, settings: Settings) -> Result<(), String> {
    let path = file(&app)?;
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)
            .map_err(|error| format!("cannot create {}: {error}", parent.display()))?;
    }
    let text = serde_json::to_string_pretty(&clean(settings))
        .map_err(|error| format!("cannot encode the settings: {error}"))?;
    let staged = path.with_extension("json.new");
    fs::write(&staged, text + "\n")
        .map_err(|error| format!("cannot write {}: {error}", staged.display()))?;
    fs::rename(&staged, &path)
        .map_err(|error| format!("cannot replace {}: {error}", path.display()))
}
