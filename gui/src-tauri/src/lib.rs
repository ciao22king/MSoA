mod cli;
mod settings;
mod system;

pub fn run() {
    tauri::Builder::default()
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
        .run(tauri::generate_context!())
        .expect("MSoA could not start");
}
