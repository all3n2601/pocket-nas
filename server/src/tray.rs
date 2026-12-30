//! Optional system tray icon (Windows) and menu bar icon (macOS).
//!
//! The icon lets someone who never opens a terminal see that Pocket NAS runs, open it, copy its
//! address, find its data folder, choose whether it starts at sign-in, and quit it.
//!
//! This module holds the logic that does not touch the screen: flags and environment, the text
//! and files used for "start when I sign in", and the address shown in the menu. It compiles
//! everywhere and is unit tested. The part that draws the icon is in `tray/gui.rs`, and exists
//! only on Windows and macOS builds with the `tray` feature. On every other build the tray never
//! starts and the server runs exactly as before.
//!
//! The icon adds no network listener, shows no secret, and "Copy address" copies the address only.

use std::path::{Path, PathBuf};

#[cfg(all(feature = "tray", any(windows, target_os = "macos")))]
mod gui;
#[cfg(all(feature = "tray", any(windows, target_os = "macos")))]
mod sys;

#[cfg(all(feature = "tray", any(windows, target_os = "macos")))]
pub use gui::{StopGuard, Tray};

/// What the tray needs to know about the running server.
pub struct TrayInfo {
    /// The port the server listens on.
    pub port: u16,
    /// The data folder, opened by "Open data folder" and used for the log file.
    pub data_dir: PathBuf,
    /// The server only listens on this computer (`POCKET_NAS_BIND=127.0.0.1:...`), so the LAN
    /// address would be wrong to show or copy.
    pub loopback_only: bool,
    /// Close the console window once the icon is up (Windows, started by double click).
    pub release_console: bool,
}

/// True in builds that can show a tray icon.
pub const SUPPORTED: bool = cfg!(all(feature = "tray", any(windows, target_os = "macos")));

/// Name of the log file in the data folder. Written when there is no console to print to.
pub const LOG_FILE: &str = "pocket-nas.log";

// ---------------------------------------------------------------------------------------------
// Builds without a tray: the same API, never active.
// ---------------------------------------------------------------------------------------------

#[cfg(not(all(feature = "tray", any(windows, target_os = "macos"))))]
pub struct Tray(std::convert::Infallible);

#[cfg(not(all(feature = "tray", any(windows, target_os = "macos"))))]
pub struct StopGuard;

#[cfg(not(all(feature = "tray", any(windows, target_os = "macos"))))]
impl Tray {
    pub fn prepare(_info: TrayInfo) -> Option<Tray> {
        None
    }

    pub fn stop_guard(&self) -> StopGuard {
        match self.0 {}
    }

    pub fn run(
        self,
        _quit: tokio::sync::oneshot::Sender<()>,
        _server: std::thread::JoinHandle<()>,
    ) -> ! {
        match self.0 {}
    }
}

// ---------------------------------------------------------------------------------------------
// Flags and environment
// ---------------------------------------------------------------------------------------------

/// Command line flags the server understands. Anything else is ignored, as it always was.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct CliOptions {
    /// `--no-tray`
    pub no_tray: bool,
    /// `--data-dir <folder>`: the same as `POCKET_NAS_DATA_DIR`, and wins over it.
    pub data_dir: Option<String>,
    /// `--bind <address>`: the same as `POCKET_NAS_BIND`, and wins over it.
    pub bind: Option<String>,
}

pub fn parse_args<I: IntoIterator<Item = String>>(args: I) -> CliOptions {
    let mut options = CliOptions::default();
    let mut args = args.into_iter();
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--no-tray" => options.no_tray = true,
            "--data-dir" => options.data_dir = args.next().filter(|v| !v.is_empty()),
            "--bind" => options.bind = args.next().filter(|v| !v.is_empty()),
            other => {
                if let Some(value) = other.strip_prefix("--data-dir=") {
                    options.data_dir = Some(value.to_string()).filter(|v| !v.is_empty());
                } else if let Some(value) = other.strip_prefix("--bind=") {
                    options.bind = Some(value.to_string()).filter(|v| !v.is_empty());
                }
            }
        }
    }
    options
}

/// What `POCKET_NAS_TRAY` asks for.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TrayPref {
    /// Not set: show the icon where it is supported and a desktop session seems to exist.
    Auto,
    /// `1`: show it where it is supported, even if the session looks remote.
    On,
    /// `0`: never.
    Off,
}

pub fn parse_tray_pref(value: Option<&str>) -> TrayPref {
    match value.map(|v| v.trim().to_ascii_lowercase()).as_deref() {
        Some("0" | "false" | "off" | "no") => TrayPref::Off,
        Some("1" | "true" | "on" | "yes") => TrayPref::On,
        _ => TrayPref::Auto,
    }
}

/// Whether to start the tray. `--no-tray` beats the environment. `Auto` skips remote sessions
/// (ssh), where there is no desktop to draw on. `On` tries anyway, and the server still runs
/// without an icon if it fails.
pub fn decide(supported: bool, no_tray_flag: bool, pref: TrayPref, remote_session: bool) -> bool {
    if !supported || no_tray_flag {
        return false;
    }
    match pref {
        TrayPref::Off => false,
        TrayPref::On => true,
        TrayPref::Auto => !remote_session,
    }
}

/// [`decide`] with the real build and environment.
pub fn should_start(cli: &CliOptions) -> bool {
    let pref = parse_tray_pref(std::env::var("POCKET_NAS_TRAY").ok().as_deref());
    let remote = ["SSH_CONNECTION", "SSH_TTY"]
        .into_iter()
        .any(|key| std::env::var(key).is_ok_and(|v| !v.is_empty()));
    decide(SUPPORTED, cli.no_tray, pref, remote)
}

// ---------------------------------------------------------------------------------------------
// Addresses
// ---------------------------------------------------------------------------------------------

/// Where "Open Pocket NAS" goes: always this computer, which works whatever the network does.
pub fn local_url(port: u16) -> String {
    format!("http://127.0.0.1:{port}")
}

/// The menu's first line, from an address such as `http://192.168.1.20:8787`. It says what to type
/// on another device. A server that only listens on this computer says so instead, because no
/// other device can reach it.
pub fn status_text(url: &str, loopback_only: bool) -> String {
    if loopback_only {
        format!("This computer only: {url}")
    } else {
        format!("Enter on other devices: {url}")
    }
}

/// The lines printed in the terminal when the server starts, so the person at the server computer
/// can read out the address to type on a phone or another computer.
pub fn startup_banner(port: u16, loopback_only: bool) -> String {
    banner_text(
        &local_url(port),
        &shown_url(port, loopback_only),
        loopback_only,
    )
}

fn banner_text(local: &str, shown: &str, loopback_only: bool) -> String {
    let mut text = String::from("\nPocket NAS is running.\n\n");
    text.push_str(&format!(
        "  On this computer, open:                 {local}\n"
    ));
    if loopback_only {
        text.push_str(
            "  Other devices:                          cannot connect (this server listens on this computer only)\n",
        );
    } else {
        text.push_str(&format!(
            "  On your phone or other computers, enter: {shown}\n"
        ));
        text.push_str("  (They must be on the same Wi-Fi or network as this computer.)\n");
    }
    text
}

/// The LAN address the Connect page shows first. The only thing "Copy address" copies.
pub fn lan_url(port: u16) -> String {
    crate::connect::primary_url(port)
}

/// The address the menu shows and copies: the LAN address from the Connect page, unless the server
/// only listens on this computer.
pub fn shown_url(port: u16, loopback_only: bool) -> String {
    pick_shown_url(port, loopback_only, || lan_url(port))
}

fn pick_shown_url(port: u16, loopback_only: bool, lan: impl FnOnce() -> String) -> String {
    if loopback_only {
        local_url(port)
    } else {
        lan()
    }
}

/// The bind address set by the environment, if any. Written into the sign-in entry so the server
/// starts on the same address.
pub fn explicit_bind() -> Option<String> {
    ["POCKET_NAS_BIND", "HEARTH_BIND", "NAS_BIND"]
        .into_iter()
        .find_map(|key| {
            std::env::var(key)
                .ok()
                .map(|value| value.trim().to_string())
                .filter(|value| !value.is_empty())
        })
}

/// The page of a server that is already running, for a second launch to open.
pub fn running_instance_url(recorded_port: Option<u16>) -> String {
    local_url(recorded_port.unwrap_or_else(crate::connect::server_port))
}

/// Opens `url` in the default browser. Only used for `http://127.0.0.1:<port>` addresses.
pub fn open_url(url: &str) -> std::io::Result<()> {
    #[cfg(all(feature = "tray", any(windows, target_os = "macos")))]
    {
        sys::open_url(url)
    }
    #[cfg(not(all(feature = "tray", any(windows, target_os = "macos"))))]
    {
        let _ = url;
        Err(std::io::Error::new(
            std::io::ErrorKind::Unsupported,
            "no tray support in this build",
        ))
    }
}

/// True on Windows when this process is the only one attached to its console, which means the
/// console window was created for it (a double click, or the sign-in entry) and nobody reads it.
pub fn console_owned_alone() -> bool {
    #[cfg(all(feature = "tray", windows))]
    {
        sys::console_owned_alone()
    }
    #[cfg(not(all(feature = "tray", windows)))]
    {
        false
    }
}

// ---------------------------------------------------------------------------------------------
// Start when I sign in
// ---------------------------------------------------------------------------------------------

/// Name of the value under `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` (Windows).
pub const RUN_VALUE_NAME: &str = "PocketNAS";
/// Label, and file name stem, of the LaunchAgent (macOS).
pub const LAUNCH_AGENT_LABEL: &str = "com.pocketnas.server";

/// Flags to start the server with at sign-in, so it finds the same data and port as now.
pub fn autostart_args(data_dir: &Path, bind: Option<&str>) -> Vec<String> {
    let mut args = vec![
        "--data-dir".to_string(),
        data_dir.to_string_lossy().into_owned(),
    ];
    if let Some(bind) = bind {
        args.push("--bind".to_string());
        args.push(bind.to_string());
    }
    args
}

fn checked_text<'a>(value: &'a str, what: &str) -> Result<&'a str, String> {
    if value.chars().any(char::is_control) {
        return Err(format!("{what} contains a control character"));
    }
    Ok(value)
}

fn path_text<'a>(path: &'a Path, what: &str) -> Result<&'a str, String> {
    checked_text(
        path.to_str()
            .ok_or_else(|| format!("{what} is not valid UTF-8"))?,
        what,
    )
}

/// One argument of a Windows command line, quoted so `CommandLineToArgvW` reads it back unchanged.
/// A double quote cannot be in a Windows file name, so one in the text is refused instead of
/// escaped.
pub fn quote_windows_arg(arg: &str) -> Result<String, String> {
    checked_text(arg, "argument")?;
    if arg.contains('"') {
        return Err("argument contains a double quote".to_string());
    }
    let trailing = arg.chars().rev().take_while(|c| *c == '\\').count();
    // Backslashes just before the closing quote would otherwise escape it.
    Ok(format!("\"{arg}{}\"", "\\".repeat(trailing)))
}

/// The value written to the Windows `Run` key: the program and its flags.
pub fn windows_run_value(exe: &Path, args: &[String]) -> Result<String, String> {
    let mut parts = vec![quote_windows_arg(path_text(exe, "program path")?)?];
    for arg in args {
        parts.push(quote_windows_arg(arg)?);
    }
    Ok(parts.join(" "))
}

pub fn xml_escape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for c in text.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&apos;"),
            c => out.push(c),
        }
    }
    out
}

/// The LaunchAgent file: run the program at sign-in, in the graphical session only, and keep its
/// output in `log`. No `KeepAlive`, so Quit in the menu really quits.
pub fn launch_agent_plist(exe: &Path, args: &[String], log: &Path) -> Result<String, String> {
    let mut program = vec![xml_escape(path_text(exe, "program path")?)];
    for arg in args {
        program.push(xml_escape(checked_text(arg, "argument")?));
    }
    let program_items: String = program
        .iter()
        .map(|item| format!("    <string>{item}</string>\n"))
        .collect();
    let log = xml_escape(path_text(log, "log path")?);
    let head = [
        r#"<?xml version="1.0" encoding="UTF-8"?>"#,
        r#"<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">"#,
        r#"<plist version="1.0">"#,
        "<dict>",
        "  <key>Label</key>",
        &format!("  <string>{LAUNCH_AGENT_LABEL}</string>"),
        "  <key>ProgramArguments</key>",
        "  <array>",
    ]
    .join("\n");
    let tail = [
        "  </array>",
        "  <key>RunAtLoad</key>",
        "  <true/>",
        "  <key>LimitLoadToSessionType</key>",
        "  <string>Aqua</string>",
        "  <key>StandardOutPath</key>",
        &format!("  <string>{log}</string>"),
        "  <key>StandardErrorPath</key>",
        &format!("  <string>{log}</string>"),
        "</dict>",
        "</plist>",
        "",
    ]
    .join("\n");
    Ok(format!("{head}\n{program_items}{tail}"))
}

/// `~/Library/LaunchAgents/com.pocketnas.server.plist`
pub fn launch_agent_path(home: &Path) -> PathBuf {
    home.join("Library")
        .join("LaunchAgents")
        .join(format!("{LAUNCH_AGENT_LABEL}.plist"))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(list: &[&str]) -> Vec<String> {
        list.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn parses_flags() {
        assert_eq!(parse_args(args(&[])), CliOptions::default());
        assert_eq!(
            parse_args(args(&["--no-tray"])),
            CliOptions {
                no_tray: true,
                ..Default::default()
            }
        );
        let all = parse_args(args(&[
            "--data-dir",
            "/srv/nas",
            "--bind=127.0.0.1:9000",
            "--no-tray",
        ]));
        assert_eq!(
            all,
            CliOptions {
                no_tray: true,
                data_dir: Some("/srv/nas".to_string()),
                bind: Some("127.0.0.1:9000".to_string()),
            }
        );
        assert_eq!(
            parse_args(args(&["--data-dir=/a b/c"])).data_dir.as_deref(),
            Some("/a b/c")
        );
    }

    #[test]
    fn ignores_unknown_and_incomplete_flags() {
        assert_eq!(
            parse_args(args(&["--verbose", "serve", "-x"])),
            CliOptions::default()
        );
        // A flag with no value, or an empty one, sets nothing.
        assert_eq!(parse_args(args(&["--data-dir"])), CliOptions::default());
        assert_eq!(parse_args(args(&["--bind", ""])), CliOptions::default());
    }

    #[test]
    fn parses_the_tray_variable() {
        assert_eq!(parse_tray_pref(None), TrayPref::Auto);
        assert_eq!(parse_tray_pref(Some("")), TrayPref::Auto);
        assert_eq!(parse_tray_pref(Some("maybe")), TrayPref::Auto);
        assert_eq!(parse_tray_pref(Some("0")), TrayPref::Off);
        assert_eq!(parse_tray_pref(Some(" OFF ")), TrayPref::Off);
        assert_eq!(parse_tray_pref(Some("1")), TrayPref::On);
        assert_eq!(parse_tray_pref(Some("True")), TrayPref::On);
    }

    #[test]
    fn decides_whether_to_start() {
        // Builds without a tray never start one, whatever is asked.
        assert!(!decide(false, false, TrayPref::On, false));
        // The flag beats the variable.
        assert!(!decide(true, true, TrayPref::On, false));
        assert!(!decide(true, false, TrayPref::Off, false));
        assert!(decide(true, false, TrayPref::Auto, false));
        // A remote session skips the icon unless it is forced.
        assert!(!decide(true, false, TrayPref::Auto, true));
        assert!(decide(true, false, TrayPref::On, true));
    }

    #[test]
    fn formats_addresses() {
        assert_eq!(local_url(8787), "http://127.0.0.1:8787");
        assert_eq!(
            status_text("http://192.168.1.20:8787", false),
            "Enter on other devices: http://192.168.1.20:8787"
        );
        assert_eq!(
            status_text("http://127.0.0.1:8787", true),
            "This computer only: http://127.0.0.1:8787"
        );
        assert_eq!(running_instance_url(Some(9001)), "http://127.0.0.1:9001");
    }

    #[test]
    fn banner_names_the_address_to_type_on_other_devices() {
        let text = banner_text("http://127.0.0.1:8787", "http://192.168.1.20:8787", false);
        assert!(text.contains("http://127.0.0.1:8787"));
        assert!(text.contains("enter: http://192.168.1.20:8787"));
        assert!(text.contains("same Wi-Fi"));
    }

    #[test]
    fn banner_says_when_no_other_device_can_connect() {
        let text = banner_text("http://127.0.0.1:8787", "http://127.0.0.1:8787", true);
        assert!(text.contains("cannot connect"));
        assert!(!text.contains("same Wi-Fi"));
    }

    #[test]
    fn shows_loopback_when_the_server_is_loopback_only() {
        assert_eq!(
            pick_shown_url(8787, true, || unreachable!("no LAN lookup needed")),
            "http://127.0.0.1:8787"
        );
        assert_eq!(
            pick_shown_url(8787, false, || "http://192.168.1.20:8787".to_string()),
            "http://192.168.1.20:8787"
        );
    }

    #[test]
    fn autostart_flags_keep_data_dir_and_bind() {
        assert_eq!(
            autostart_args(Path::new("/data"), None),
            args(&["--data-dir", "/data"])
        );
        assert_eq!(
            autostart_args(Path::new("/data"), Some("0.0.0.0:9000")),
            args(&["--data-dir", "/data", "--bind", "0.0.0.0:9000"])
        );
    }

    #[test]
    fn quotes_windows_arguments() {
        assert_eq!(
            quote_windows_arg(r"C:\Program Files\Pocket NAS\server.exe").unwrap(),
            r#""C:\Program Files\Pocket NAS\server.exe""#
        );
        // A trailing backslash must not swallow the closing quote.
        assert_eq!(quote_windows_arg(r"C:\data\").unwrap(), r#""C:\data\\""#);
        assert_eq!(quote_windows_arg("").unwrap(), r#""""#);
        assert!(quote_windows_arg("a\"b").is_err());
        assert!(quote_windows_arg("a\nb").is_err());
    }

    #[test]
    fn builds_the_windows_run_value() {
        let value = windows_run_value(
            Path::new(r"C:\Users\Ann Lee\pocket-nas.exe"),
            &args(&["--data-dir", r"C:\Users\Ann Lee\AppData\Roaming\PocketNAS"]),
        )
        .unwrap();
        assert_eq!(
            value,
            r#""C:\Users\Ann Lee\pocket-nas.exe" "--data-dir" "C:\Users\Ann Lee\AppData\Roaming\PocketNAS""#
        );
        assert!(windows_run_value(Path::new("a\"b.exe"), &[]).is_err());
    }

    #[test]
    fn escapes_xml() {
        assert_eq!(xml_escape("a&b<c>\"d'"), "a&amp;b&lt;c&gt;&quot;d&apos;");
        assert_eq!(xml_escape("plain"), "plain");
    }

    #[test]
    fn builds_the_launch_agent() {
        let plist = launch_agent_plist(
            Path::new("/Applications/Pocket & NAS/pocket-nas-server"),
            &args(&[
                "--data-dir",
                "/Users/a/Library/Application Support/PocketNAS",
            ]),
            Path::new("/Users/a/Library/Application Support/PocketNAS/pocket-nas.log"),
        )
        .unwrap();
        assert!(plist.starts_with("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"));
        assert!(plist.contains("<string>com.pocketnas.server</string>"));
        assert!(plist.contains("<string>/Applications/Pocket &amp; NAS/pocket-nas-server</string>"));
        assert!(plist.contains("<string>--data-dir</string>"));
        assert!(plist.contains("<key>RunAtLoad</key>\n  <true/>"));
        assert!(plist.contains("<key>LimitLoadToSessionType</key>"));
        assert!(plist.contains("<key>StandardErrorPath</key>"));
        // Quit must stay quit.
        assert!(!plist.contains("KeepAlive"));
        // The program comes first, then each flag, in order.
        let program = plist.find("pocket-nas-server").unwrap();
        let flag = plist.find("--data-dir").unwrap();
        assert!(program < flag);
        assert!(plist.ends_with("</plist>\n"));
    }

    #[test]
    fn refuses_control_characters_in_the_launch_agent() {
        assert!(launch_agent_plist(Path::new("/a\nb"), &[], Path::new("/log")).is_err());
        assert!(
            launch_agent_plist(Path::new("/a"), &args(&["x\u{1}"]), Path::new("/log")).is_err()
        );
    }

    #[test]
    fn launch_agent_lives_in_the_user_folder() {
        assert_eq!(
            launch_agent_path(Path::new("/Users/a")),
            PathBuf::from("/Users/a/Library/LaunchAgents/com.pocketnas.server.plist")
        );
    }

    #[test]
    fn this_build_reports_support_consistently() {
        // On Linux and in builds without the feature the tray must stay off even when forced.
        if !SUPPORTED {
            assert!(!should_start(&CliOptions::default()));
            assert!(Tray::prepare(TrayInfo {
                port: 1,
                data_dir: PathBuf::new(),
                loopback_only: false,
                release_console: false
            })
            .is_none());
        }
    }
}
