mod cli;
mod settings;
mod system;

pub fn run() {
    tauri::Builder::default()
        .manage(cli::Runs::default())
        .invoke_handler(tauri::generate_handler![
            cli::msoa_which,
            cli::msoa_run,
            cli::msoa_stop,
            settings::settings_load,
            settings::settings_save,
            system::system_info,
        ])
        .run(tauri::generate_context!())
        .expect("MSoA could not start");
}
