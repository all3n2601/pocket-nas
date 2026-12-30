//! The tray icon and its menu. Windows and macOS only.
//!
//! The icon owns the main thread's event loop (macOS requires that). The server runs on its own
//! thread with its own Tokio runtime. They talk through a shutdown channel (tray to server) and
//! an event loop proxy (server to tray).

use std::io::Cursor;
use std::sync::Arc;
use std::thread::JoinHandle;

use tao::event::{Event, StartCause};
use tao::event_loop::{ControlFlow, EventLoop, EventLoopBuilder, EventLoopProxy};
use tokio::sync::oneshot;
use tray_icon::menu::{CheckMenuItem, Menu, MenuEvent, MenuItem, PredefinedMenuItem};
use tray_icon::{Icon, TrayIcon, TrayIconBuilder};

use super::{sys, TrayInfo};

#[cfg(target_os = "macos")]
const ICON_PNG: &[u8] = include_bytes!("../../assets/tray-template-44.png");
#[cfg(windows)]
const ICON_PNG: &[u8] = include_bytes!("../../assets/tray-color-64.png");

enum UserEvent {
    Menu(MenuEvent),
    ServerStopped,
}

/// Wakes the tray when dropped, so it can exit once the server is gone, however the server ended
/// (Ctrl+C, a signal, Quit, or a panic).
pub struct StopGuard(EventLoopProxy<UserEvent>);

impl Drop for StopGuard {
    fn drop(&mut self) {
        let _ = self.0.send_event(UserEvent::ServerStopped);
    }
}

pub struct Tray {
    event_loop: EventLoop<UserEvent>,
    info: TrayInfo,
}

impl Tray {
    /// Creates the event loop on the calling (main) thread. Returns `None`, after a warning, when
    /// this session cannot do that, and the server then runs without an icon.
    pub fn prepare(info: TrayInfo) -> Option<Tray> {
        let built = std::panic::catch_unwind(|| {
            #[allow(unused_mut)]
            let mut event_loop = EventLoopBuilder::<UserEvent>::with_user_event().build();
            #[cfg(target_os = "macos")]
            {
                use tao::platform::macos::{ActivationPolicy, EventLoopExtMacOS};
                // A menu bar item, not an app with a Dock icon or a menu bar of its own.
                event_loop.set_activation_policy(ActivationPolicy::Accessory);
                event_loop.set_dock_visibility(false);
            }
            event_loop
        });
        match built {
            Ok(event_loop) => Some(Tray { event_loop, info }),
            Err(_) => {
                tracing::warn!("no desktop session for the tray icon; serving without it");
                None
            }
        }
    }

    pub fn stop_guard(&self) -> StopGuard {
        StopGuard(self.event_loop.create_proxy())
    }

    /// Runs the menu until the server has stopped. `quit` asks the server to shut down, and
    /// `server` is joined before the process exits so shutdown finishes cleanly.
    pub fn run(self, quit: oneshot::Sender<()>, server: JoinHandle<()>) -> ! {
        let Tray { event_loop, info } = self;
        let proxy = event_loop.create_proxy();
        MenuEvent::set_event_handler(Some(Arc::new(move |event| {
            let _ = proxy.send_event(UserEvent::Menu(event));
        })));

        let mut quit = Some(quit);
        let mut server = Some(server);
        let mut ui: Option<Ui> = None;

        event_loop.run(move |event, _, control_flow| {
            *control_flow = ControlFlow::Wait;
            match event {
                // Create the icon once the loop is running; creating it earlier can fail on macOS.
                Event::NewEvents(StartCause::Init) => {
                    ui = Ui::build(&info);
                    if ui.is_some() {
                        if info.release_console {
                            sys::release_console();
                        }
                        wake_main_run_loop();
                    } else if info.release_console {
                        eprintln!("Pocket NAS could not show its tray icon and keeps running. See the log in the data folder.");
                    }
                }
                Event::UserEvent(UserEvent::Menu(event)) => {
                    if let Some(ui) = ui.as_ref() {
                        ui.handle(&event, &info, &mut quit);
                    }
                }
                Event::UserEvent(UserEvent::ServerStopped) => {
                    // Remove the icon, then wait for the server thread to finish its shutdown.
                    drop(ui.take());
                    if let Some(handle) = server.take() {
                        let _ = handle.join();
                    }
                    *control_flow = ControlFlow::Exit;
                }
                _ => {}
            }
        })
    }
}

/// The icon and menu items, kept together on the main thread.
struct Ui {
    _icon: TrayIcon,
    status: MenuItem,
    open: MenuItem,
    copy: MenuItem,
    folder: MenuItem,
    autostart: CheckMenuItem,
    quit: MenuItem,
}

impl Ui {
    fn build(info: &TrayInfo) -> Option<Ui> {
        match Ui::try_build(info) {
            Ok(ui) => Some(ui),
            Err(err) => {
                tracing::warn!("could not show the tray icon ({err}); serving without it");
                None
            }
        }
    }

    fn try_build(info: &TrayInfo) -> Result<Ui, String> {
        let status = MenuItem::new(
            super::status_text(
                &super::shown_url(info.port, info.loopback_only),
                info.loopback_only,
            ),
            false,
            None,
        );
        let open = MenuItem::new("Open Pocket NAS", true, None);
        let copy = MenuItem::new("Copy address", true, None);
        let folder = MenuItem::new("Open data folder", true, None);
        let autostart = CheckMenuItem::new(
            "Start when I sign in",
            true,
            sys::autostart::is_enabled(),
            None,
        );
        let quit = MenuItem::new("Quit Pocket NAS", true, None);
        let menu = Menu::new();
        menu.append_items(&[
            &status,
            &PredefinedMenuItem::separator(),
            &open,
            &copy,
            &folder,
            &PredefinedMenuItem::separator(),
            &autostart,
            &PredefinedMenuItem::separator(),
            &quit,
        ])
        .map_err(|e| e.to_string())?;

        let builder = TrayIconBuilder::new()
            .with_menu(Box::new(menu))
            .with_tooltip("Pocket NAS");
        #[cfg(target_os = "macos")]
        let builder = builder.with_icon_templated(load_icon()?);
        #[cfg(windows)]
        let builder = builder.with_icon(load_icon()?);
        let icon = builder.build().map_err(|e| e.to_string())?;
        Ok(Ui {
            _icon: icon,
            status,
            open,
            copy,
            folder,
            autostart,
            quit,
        })
    }

    fn handle(&self, event: &MenuEvent, info: &TrayInfo, quit: &mut Option<oneshot::Sender<()>>) {
        let id = &event.id;
        if *id == *self.open.id() {
            if let Err(err) = sys::open_url(&super::local_url(info.port)) {
                tracing::warn!("could not open the browser: {err}");
            }
        } else if *id == *self.copy.id() {
            // The address only. Never a token, a password or a session.
            let url = super::shown_url(info.port, info.loopback_only);
            self.status
                .set_text(super::status_text(&url, info.loopback_only));
            if let Err(err) = sys::copy_text(&url) {
                tracing::warn!("could not copy the address: {err}");
            }
        } else if *id == *self.folder.id() {
            if let Err(err) = sys::open_folder(&info.data_dir) {
                tracing::warn!("could not open the data folder: {err}");
            }
        } else if *id == *self.autostart.id() {
            // The item has already flipped itself. Undo that if the change could not be saved.
            let want = self.autostart.is_checked();
            if let Err(err) = set_autostart(want, info) {
                tracing::warn!("could not change start at sign-in: {err}");
                self.autostart.set_checked(!want);
            }
        } else if *id == *self.quit.id() {
            if let Some(quit) = quit.take() {
                let _ = quit.send(());
            }
            self.status.set_text("Shutting down...");
            for item in [&self.open, &self.copy, &self.folder, &self.quit] {
                item.set_enabled(false);
            }
            self.autostart.set_enabled(false);
        }
    }
}

fn set_autostart(enable: bool, info: &TrayInfo) -> Result<(), String> {
    if !enable {
        return sys::autostart::disable();
    }
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    // A relative folder would point somewhere else when started at sign-in.
    let data_dir = std::path::absolute(&info.data_dir).map_err(|e| e.to_string())?;
    let args = super::autostart_args(&data_dir, super::explicit_bind().as_deref());
    sys::autostart::enable(&exe, &args, &data_dir.join(super::LOG_FILE))
}

fn load_icon() -> Result<Icon, String> {
    let mut reader = png::Decoder::new(Cursor::new(ICON_PNG))
        .read_info()
        .map_err(|e| e.to_string())?;
    let mut buffer = vec![0; reader.output_buffer_size().ok_or("icon too large")?];
    let frame = reader.next_frame(&mut buffer).map_err(|e| e.to_string())?;
    if frame.color_type != png::ColorType::Rgba || frame.bit_depth != png::BitDepth::Eight {
        return Err("icon is not 8-bit RGBA".to_string());
    }
    buffer.truncate(frame.buffer_size());
    #[cfg(target_os = "macos")]
    let icon = Icon::from_rgba_with_scale(buffer, frame.width, frame.height, 2.0);
    #[cfg(windows)]
    let icon = Icon::from_rgba(buffer, frame.width, frame.height);
    icon.map_err(|e| e.to_string())
}

/// The icon only shows up on macOS once the main run loop is nudged.
fn wake_main_run_loop() {
    #[cfg(target_os = "macos")]
    if let Some(run_loop) = objc2_core_foundation::CFRunLoop::main() {
        run_loop.wake_up();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_bundled_icon_decodes() {
        assert!(load_icon().is_ok());
    }
}
