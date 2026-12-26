//! Where the server keeps its data, and the lock that keeps two servers off the same data folder.

use std::fs::{self, File, OpenOptions, TryLockError};
use std::io;
use std::path::{Path, PathBuf};

/// Held for as long as a server runs. The operating system drops the lock when the process ends,
/// even after a crash, so it can never be left behind.
pub const LOCK_FILE: &str = "pocket-nas.lock";
/// The running server's port, so a second launch can open the right page. It is a separate file
/// because Windows does not let other handles read a locked file.
pub const PORT_FILE: &str = "pocket-nas.port";

// ---------------------------------------------------------------------------------------------
// Data folder choice
// ---------------------------------------------------------------------------------------------

/// Everything [`choose_data_dir`] needs to know, gathered by [`DataDirInputs::detect`].
#[derive(Debug, Clone)]
pub struct DataDirInputs {
    /// `POCKET_NAS_DATA_DIR` (or an older name), when set and not empty.
    pub env_override: Option<PathBuf>,
    /// The source checkout the process was started in (current folder or its parent), if any.
    pub dev_checkout_root: Option<PathBuf>,
    /// The folder the program file is in.
    pub exe_dir: PathBuf,
    /// `<exe_dir>/data` already holds a Pocket NAS database.
    pub existing_next_to_exe: bool,
    /// The program file sits inside a source checkout or a cargo `target` folder.
    pub exe_in_dev_tree: bool,
    /// Per-user application folder for Pocket NAS, on the platforms that have one.
    pub app_support: Option<PathBuf>,
}

/// The data folder, most specific rule first:
///
/// 1. `POCKET_NAS_DATA_DIR`.
/// 2. `data` in the source checkout you started the server from (development).
/// 3. `data` next to the program, when it already has a database (installs that predate the
///    per-user folder keep working, nothing is moved).
/// 4. `data` next to the program, when the program is a development build.
/// 5. The per-user folder: `%APPDATA%\PocketNAS` on Windows, `~/Library/Application Support/PocketNAS`
///    on macOS. A program folder such as Program Files or an app bundle is often read-only.
/// 6. `data` next to the program (Linux and anything else, as before).
pub fn choose_data_dir(inputs: &DataDirInputs) -> PathBuf {
    if let Some(dir) = &inputs.env_override {
        return dir.clone();
    }
    if let Some(root) = &inputs.dev_checkout_root {
        return root.join("data");
    }
    let beside_exe = inputs.exe_dir.join("data");
    if inputs.existing_next_to_exe || inputs.exe_in_dev_tree {
        return beside_exe;
    }
    inputs.app_support.clone().unwrap_or(beside_exe)
}

/// `PocketNAS` inside the user's application data folder, for `os` as in `std::env::consts::OS`.
/// `get` reads an environment variable. Linux and other systems have none (they keep `data`).
pub fn app_support_dir(os: &str, get: impl Fn(&str) -> Option<String>) -> Option<PathBuf> {
    let non_empty = |key: &str| {
        get(key)
            .map(|v| v.trim().to_string())
            .filter(|v| !v.is_empty())
    };
    match os {
        "windows" => non_empty("APPDATA").map(|dir| PathBuf::from(dir).join("PocketNAS")),
        "macos" => non_empty("HOME").map(|home| {
            PathBuf::from(home)
                .join("Library")
                .join("Application Support")
                .join("PocketNAS")
        }),
        _ => None,
    }
}

/// True when `exe_dir` or a folder above it is a Pocket NAS source checkout (it has both `server`
/// and `web`) or a cargo `target` folder next to a `Cargo.toml`. `is_dir` and `is_file` answer
/// questions about the disk, so tests can fake them.
pub fn in_dev_tree(
    exe_dir: &Path,
    is_dir: impl Fn(&Path) -> bool,
    is_file: impl Fn(&Path) -> bool,
) -> bool {
    exe_dir.ancestors().any(|dir| {
        let checkout = is_dir(&dir.join("server")) && is_dir(&dir.join("web"));
        let cargo_target = dir.file_name().is_some_and(|name| name == "target")
            && dir
                .parent()
                .is_some_and(|parent| is_file(&parent.join("Cargo.toml")));
        checkout || cargo_target
    })
}

impl DataDirInputs {
    /// Reads the real environment and disk.
    pub fn detect() -> Self {
        let env_override = ["POCKET_NAS_DATA_DIR", "HEARTH_DATA_DIR", "NAS_DATA_DIR"]
            .into_iter()
            .find_map(|key| std::env::var(key).ok().filter(|value| !value.is_empty()))
            .map(PathBuf::from);
        let is_checkout = |dir: &Path| dir.join("server").is_dir() && dir.join("web").is_dir();
        let dev_checkout_root = std::env::current_dir().ok().and_then(|cwd| {
            if is_checkout(&cwd) {
                Some(cwd)
            } else {
                cwd.parent()
                    .filter(|parent| is_checkout(parent))
                    .map(Path::to_path_buf)
            }
        });
        let exe_dir = std::env::current_exe()
            .ok()
            .and_then(|path| path.parent().map(Path::to_path_buf))
            .unwrap_or_else(|| PathBuf::from("."));
        let beside = exe_dir.join("data");
        let existing_next_to_exe =
            beside.join("hearth.db").is_file() || beside.join("nas.db").is_file();
        let exe_in_dev_tree = in_dev_tree(&exe_dir, |p| p.is_dir(), |p| p.is_file());
        let app_support = app_support_dir(std::env::consts::OS, |key| std::env::var(key).ok());
        DataDirInputs {
            env_override,
            dev_checkout_root,
            exe_dir,
            existing_next_to_exe,
            exe_in_dev_tree,
            app_support,
        }
    }
}

// ---------------------------------------------------------------------------------------------
// One server per data folder
// ---------------------------------------------------------------------------------------------

#[derive(Debug)]
pub enum LockError {
    /// Another server holds the lock. `port` is the one it listens on, when it has said so yet.
    AlreadyRunning { port: Option<u16> },
    /// The lock could not be taken (read-only folder, a file system without locks).
    Io(io::Error),
}

#[derive(Debug)]
pub struct InstanceLock {
    _file: File,
    port_path: PathBuf,
}

/// Takes the lock for `data_dir`, creating the folder if needed.
pub fn acquire(data_dir: &Path) -> Result<InstanceLock, LockError> {
    fs::create_dir_all(data_dir).map_err(LockError::Io)?;
    let file = OpenOptions::new()
        .create(true)
        .truncate(false)
        .write(true)
        .open(data_dir.join(LOCK_FILE))
        .map_err(LockError::Io)?;
    let port_path = data_dir.join(PORT_FILE);
    match file.try_lock() {
        Ok(()) => {
            // Whatever is in the port file is left from an earlier run that is now gone.
            let _ = fs::remove_file(&port_path);
            Ok(InstanceLock {
                _file: file,
                port_path,
            })
        }
        Err(TryLockError::WouldBlock) => Err(LockError::AlreadyRunning {
            port: read_port(&port_path),
        }),
        Err(TryLockError::Error(err)) => Err(LockError::Io(err)),
    }
}

fn read_port(path: &Path) -> Option<u16> {
    parse_port(&fs::read_to_string(path).ok()?)
}

fn parse_port(text: &str) -> Option<u16> {
    text.trim().parse::<u16>().ok().filter(|port| *port != 0)
}

impl InstanceLock {
    /// Tells a later launch which port to send the browser to. Not being able to write it is fine.
    pub fn record_port(&self, port: u16) {
        let _ = fs::write(&self.port_path, port.to_string());
    }
}

impl Drop for InstanceLock {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.port_path);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn inputs() -> DataDirInputs {
        DataDirInputs {
            env_override: None,
            dev_checkout_root: None,
            exe_dir: PathBuf::from("/opt/pocket-nas"),
            existing_next_to_exe: false,
            exe_in_dev_tree: false,
            app_support: Some(PathBuf::from(
                "/Users/a/Library/Application Support/PocketNAS",
            )),
        }
    }

    #[test]
    fn env_override_wins_over_everything() {
        let mut i = inputs();
        i.env_override = Some(PathBuf::from("/mnt/nas-data"));
        i.dev_checkout_root = Some(PathBuf::from("/src/pocket-nas"));
        i.existing_next_to_exe = true;
        assert_eq!(choose_data_dir(&i), PathBuf::from("/mnt/nas-data"));
    }

    #[test]
    fn source_checkout_uses_its_data_folder() {
        let mut i = inputs();
        i.dev_checkout_root = Some(PathBuf::from("/src/pocket-nas"));
        assert_eq!(choose_data_dir(&i), PathBuf::from("/src/pocket-nas/data"));
    }

    #[test]
    fn an_existing_install_next_to_the_program_keeps_its_data() {
        let mut i = inputs();
        i.existing_next_to_exe = true;
        assert_eq!(choose_data_dir(&i), PathBuf::from("/opt/pocket-nas/data"));
    }

    #[test]
    fn a_development_build_keeps_data_next_to_the_program() {
        let mut i = inputs();
        i.exe_in_dev_tree = true;
        assert_eq!(choose_data_dir(&i), PathBuf::from("/opt/pocket-nas/data"));
    }

    #[test]
    fn a_fresh_install_uses_the_per_user_folder() {
        assert_eq!(
            choose_data_dir(&inputs()),
            PathBuf::from("/Users/a/Library/Application Support/PocketNAS")
        );
    }

    #[test]
    fn without_a_per_user_folder_data_stays_next_to_the_program() {
        let mut i = inputs();
        i.app_support = None;
        assert_eq!(choose_data_dir(&i), PathBuf::from("/opt/pocket-nas/data"));
    }

    #[test]
    fn app_support_folders_per_platform() {
        let env = |key: &str| match key {
            "APPDATA" => Some(r"C:\Users\a\AppData\Roaming".to_string()),
            "HOME" => Some("/Users/a".to_string()),
            _ => None,
        };
        assert_eq!(
            app_support_dir("windows", env),
            Some(PathBuf::from(r"C:\Users\a\AppData\Roaming").join("PocketNAS"))
        );
        assert_eq!(
            app_support_dir("macos", env),
            Some(PathBuf::from(
                "/Users/a/Library/Application Support/PocketNAS"
            ))
        );
        assert_eq!(app_support_dir("linux", env), None);
        assert_eq!(app_support_dir("windows", |_| None), None);
        assert_eq!(app_support_dir("macos", |_| Some("  ".to_string())), None);
    }

    #[test]
    fn spots_checkouts_and_cargo_target_folders() {
        let dirs = |p: &Path| {
            p == Path::new("/src/pocket-nas/server") || p == Path::new("/src/pocket-nas/web")
        };
        let none = |_: &Path| false;
        assert!(in_dev_tree(
            Path::new("/src/pocket-nas/server/target/release"),
            dirs,
            none
        ));
        let cargo = |p: &Path| p == Path::new("/work/tool/Cargo.toml");
        assert!(in_dev_tree(
            Path::new("/work/tool/target/debug"),
            none,
            cargo
        ));
        assert!(!in_dev_tree(
            Path::new("/Applications/Pocket NAS"),
            none,
            none
        ));
        // A folder that is only called "target" is not a cargo target folder.
        assert!(!in_dev_tree(Path::new("/home/a/target/bin"), none, none));
    }

    #[test]
    fn second_server_on_the_same_folder_is_refused_until_the_first_stops() {
        let dir = tempfile::tempdir().expect("temp dir");
        let first = acquire(dir.path()).expect("first lock");
        first.record_port(8787);
        match acquire(dir.path()) {
            Err(LockError::AlreadyRunning { port }) => assert_eq!(port, Some(8787)),
            other => panic!("expected AlreadyRunning, got {other:?}"),
        }
        drop(first);
        let again = acquire(dir.path()).expect("lock is free after the first one stops");
        // The port of the stopped server is gone.
        assert!(!dir.path().join(PORT_FILE).exists());
        drop(again);
    }

    #[test]
    fn different_folders_do_not_block_each_other() {
        let a = tempfile::tempdir().expect("temp dir");
        let b = tempfile::tempdir().expect("temp dir");
        let _first = acquire(a.path()).expect("lock a");
        let _second = acquire(b.path()).expect("lock b");
    }

    #[test]
    fn creates_the_data_folder_and_reports_unknown_port() {
        let dir = tempfile::tempdir().expect("temp dir");
        let data = dir.path().join("nested").join("data");
        let _first = acquire(&data).expect("lock");
        match acquire(&data) {
            Err(LockError::AlreadyRunning { port }) => assert_eq!(port, None),
            other => panic!("expected AlreadyRunning, got {other:?}"),
        }
    }

    #[test]
    fn parses_ports() {
        assert_eq!(parse_port("8787\n"), Some(8787));
        assert_eq!(parse_port(""), None);
        assert_eq!(parse_port("0"), None);
        assert_eq!(parse_port("99999"), None);
        assert_eq!(parse_port("abc"), None);
    }
}
