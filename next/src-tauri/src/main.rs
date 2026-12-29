#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() >= 3 && args[1] == "--admin-task" {
        let rc = buttercream_launcher_next_lib::run_admin_task_cli(&args[2]);
        std::process::exit(rc);
    }
    buttercream_launcher_next_lib::run();
}
