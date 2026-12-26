//! The operating system calls behind the tray menu. Windows and macOS only.
//!
//! Everything here runs a fixed program with fixed arguments (no shell), and only ever handles an
//! address, a folder the server owns, or the sign-in entry.

use std::io;
use std::path::Path;
use std::process::{Command, Stdio};

#[cfg(windows)]
use std::os::windows::process::CommandExt;

/// Keeps a console window from flashing when a helper program starts.
#[cfg(windows)]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

fn quiet(mut command: Command) -> Command {
    command
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    #[cfg(windows)]
    command.creation_flags(CREATE_NO_WINDOW);
    command
}

/// Opens an `http://` address in the default browser.
pub fn open_url(url: &str) -> io::Result<()> {
    if !url.starts_with("http://") && !url.starts_with("https://") {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "only http addresses can be opened",
        ));
    }
    #[cfg(target_os = "macos")]
    let mut command = Command::new("open");
    #[cfg(target_os = "macos")]
    command.arg(url);
    #[cfg(windows)]
    let mut command = Command::new("rundll32");
    #[cfg(windows)]
    command.args(["url.dll,FileProtocolHandler", url]);
    quiet(command).status().map(|_| ())
}

/// Opens a folder in Finder or Explorer.
pub fn open_folder(path: &Path) -> io::Result<()> {
    #[cfg(target_os = "macos")]
    let mut command = Command::new("open");
    #[cfg(windows)]
    let mut command = Command::new("explorer");
    command.arg(path);
    quiet(command).status().map(|_| ())
}

/// Puts plain text on the clipboard.
pub fn copy_text(text: &str) -> io::Result<()> {
    use std::io::Write;
    #[cfg(target_os = "macos")]
    let command = Command::new("pbcopy");
    #[cfg(windows)]
    let command = Command::new("clip");
    let mut command = quiet(command);
    command.stdin(Stdio::piped());
    let mut child = command.spawn()?;
    if let Some(mut stdin) = child.stdin.take() {
        stdin.write_all(text.as_bytes())?;
    }
    let status = child.wait()?;
    if status.success() {
        Ok(())
    } else {
        Err(io::Error::other("clipboard program failed"))
    }
}

/// "Start when I sign in", kept in the current user's own settings. No administrator rights.
pub mod autostart {
    use super::*;

    #[cfg(windows)]
    const RUN_KEY: &str = r"Software\Microsoft\Windows\CurrentVersion\Run";

    #[cfg(windows)]
    pub fn is_enabled() -> bool {
        use winreg::enums::HKEY_CURRENT_USER;
        use winreg::RegKey;
        RegKey::predef(HKEY_CURRENT_USER)
            .open_subkey(RUN_KEY)
            .and_then(|key| key.get_value::<String, _>(crate::tray::RUN_VALUE_NAME))
            .is_ok()
    }

    #[cfg(windows)]
    pub fn enable(exe: &Path, args: &[String], _log: &Path) -> Result<(), String> {
        use winreg::enums::HKEY_CURRENT_USER;
        use winreg::RegKey;
        let value = crate::tray::windows_run_value(exe, args)?;
        let (key, _) = RegKey::predef(HKEY_CURRENT_USER)
            .create_subkey(RUN_KEY)
            .map_err(|e| e.to_string())?;
        key.set_value(crate::tray::RUN_VALUE_NAME, &value)
            .map_err(|e| e.to_string())
    }

    #[cfg(windows)]
    pub fn disable() -> Result<(), String> {
        use winreg::enums::{HKEY_CURRENT_USER, KEY_SET_VALUE};
        use winreg::RegKey;
        let key = match RegKey::predef(HKEY_CURRENT_USER)
            .open_subkey_with_flags(RUN_KEY, KEY_SET_VALUE)
        {
            Ok(key) => key,
            Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(()),
            Err(err) => return Err(err.to_string()),
        };
        match key.delete_value(crate::tray::RUN_VALUE_NAME) {
            Ok(()) => Ok(()),
            Err(err) if err.kind() == io::ErrorKind::NotFound => Ok(()),
            Err(err) => Err(err.to_string()),
        }
    }

    #[cfg(target_os = "macos")]
    fn agent_path() -> Result<std::path::PathBuf, String> {
        let home = std::env::var_os("HOME")
            .map(std::path::PathBuf::from)
            .ok_or("HOME is not set")?;
        Ok(crate::tray::launch_agent_path(&home))
    }

    #[cfg(target_os = "macos")]
    pub fn is_enabled() -> bool {
        agent_path().is_ok_and(|path| path.is_file())
    }

    /// Writes the LaunchAgent. It is not loaded now (that would start a second server); macOS
    /// loads it at the next sign-in.
    #[cfg(target_os = "macos")]
    pub fn enable(exe: &Path, args: &[String], log: &Path) -> Result<(), String> {
        let path = agent_path()?;
        let plist = crate::tray::launch_agent_plist(exe, args, log)?;
        let dir = path.parent().ok_or("bad LaunchAgents path")?;
        std::fs::create_dir_all(dir).map_err(|e| e.to_string())?;
        // Write beside the target and rename, so a crash never leaves half a file.
        let temp = dir.join(format!(".{}.tmp", crate::tray::LAUNCH_AGENT_LABEL));
        std::fs::write(&temp, plist).map_err(|e| e.to_string())?;
        std::fs::rename(&temp, &path).map_err(|e| {
            let _ = std::fs::remove_file(&temp);
            e.to_string()
        })
    }

    #[cfg(target_os = "macos")]
    pub fn disable() -> Result<(), String> {
        match std::fs::remove_file(agent_path()?) {
            Ok(()) => Ok(()),
            Err(err) if err.kind() == io::ErrorKind::NotFound => Ok(()),
            Err(err) => Err(err.to_string()),
        }
    }
}

/// True when this process is the only one attached to its console window.
#[cfg(windows)]
pub fn console_owned_alone() -> bool {
    use windows::Win32::System::Console::GetConsoleProcessList;
    let mut list = [0u32; 2];
    // 0 means there is no console. 1 means only this process. More means a shell is attached.
    unsafe { GetConsoleProcessList(&mut list) == 1 }
}

/// Closes this process's console window. Output after this goes nowhere, which is why the caller
/// switches to the log file first.
#[cfg(windows)]
pub fn release_console() {
    use windows::Win32::System::Console::FreeConsole;
    let _ = unsafe { FreeConsole() };
}

#[cfg(target_os = "macos")]
pub fn release_console() {}
