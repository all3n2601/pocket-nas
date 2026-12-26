use std::path::Path;

use axum::extract::State;
use axum::http::HeaderMap;
use axum::Json;
use serde::Serialize;
use sysinfo::Disks;

use crate::auth;
use crate::db;
use crate::error::ApiError;
use crate::AppState;

#[derive(Debug, Serialize)]
pub struct DiskOut {
    pub name: String,
    pub path: String,
    pub total_bytes: u64,
    pub free_bytes: u64,
    pub kind: &'static str,
    pub online: bool,
}

pub async fn list(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Vec<DiskOut>>, ApiError> {
    let setup_required = state.with_conn(|conn| Ok(db::user_count(conn)? == 0))?;
    if !setup_required {
        auth::require(&state, &headers)?;
    }
    Ok(Json(local_disks()))
}

pub fn local_disks() -> Vec<DiskOut> {
    let disks = Disks::new_with_refreshed_list();
    let mut found = Vec::new();
    for disk in disks.list() {
        let mount = disk.mount_point();
        if mount.as_os_str().is_empty() {
            continue;
        }
        let path = mount.to_string_lossy().into_owned();
        let raw_name = disk.name().to_string_lossy();
        let name = display_name(raw_name.as_ref(), &path);
        let kind = classify(mount, disk.is_removable());
        found.push(Found {
            device: raw_name.into_owned(),
            disk: DiskOut {
                name,
                path,
                total_bytes: disk.total_space(),
                free_bytes: disk.available_space(),
                kind,
                online: true,
            },
        });
    }
    dedupe_volumes(found, Platform::current())
}

/// Which rules decide that two mounts are one volume. Windows lists one entry per drive letter,
/// and two drives may share a label, so only the mount path counts there.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Platform {
    Windows,
    MacOs,
    Other,
}

impl Platform {
    fn current() -> Self {
        if cfg!(windows) {
            Platform::Windows
        } else if cfg!(target_os = "macos") {
            Platform::MacOs
        } else {
            Platform::Other
        }
    }
}

/// A mount as the operating system reports it. `device` is the name `sysinfo` gives the disk:
/// a device node such as `/dev/sda1` on Linux, a volume label on macOS and Windows.
struct Found {
    device: String,
    disk: DiskOut,
}

/// The mount where macOS keeps the user's data. It is firmlinked into `/`, so `/` and this mount
/// are two views of one volume.
const MACOS_DATA_MOUNT: &str = "/System/Volumes/Data";

/// Whether two mounts are the same storage, so listing both would show a disk twice and count its
/// free space twice.
fn same_volume(a: &Found, b: &Found, platform: Platform) -> bool {
    if a.disk.path.eq_ignore_ascii_case(&b.disk.path) {
        return true;
    }
    match platform {
        Platform::Windows => false,
        Platform::MacOs => {
            let (x, y) = (a.disk.path.as_str(), b.disk.path.as_str());
            let firmlinked =
                (x == "/" && y == MACOS_DATA_MOUNT) || (y == "/" && x == MACOS_DATA_MOUNT);
            // Other APFS volumes of the same container (VM, Preboot, Update) are system plumbing
            // that share the container's free space with `/`.
            let helper = (x == "/" && y.starts_with("/System/Volumes/"))
                || (y == "/" && x.starts_with("/System/Volumes/"));
            let same_figures = a.disk.total_bytes > 0
                && a.device == b.device
                && a.disk.total_bytes == b.disk.total_bytes
                && a.disk.free_bytes == b.disk.free_bytes;
            firmlinked || helper || same_figures
        }
        // One device mounted in several places (bind mounts, btrfs subvolumes, Docker's file mounts).
        Platform::Other => a.device.starts_with("/dev/") && a.device == b.device,
    }
}

/// Drops mounts that repeat a volume already listed. When several mounts show one volume the
/// shortest mount path is kept (`/` rather than `/System/Volumes/Data`), and the original order
/// of the survivors is preserved.
fn dedupe_volumes(found: Vec<Found>, platform: Platform) -> Vec<DiskOut> {
    let mut by_preference: Vec<usize> = (0..found.len()).collect();
    by_preference.sort_by_key(|&i| (found[i].disk.path.len(), i));
    let mut kept: Vec<usize> = Vec::new();
    for i in by_preference {
        if kept
            .iter()
            .any(|&k| same_volume(&found[k], &found[i], platform))
        {
            continue;
        }
        kept.push(i);
    }
    found
        .into_iter()
        .enumerate()
        .filter(|(i, _)| kept.contains(i))
        .map(|(_, f)| f.disk)
        .collect()
}

fn display_name(name: &str, mount: &str) -> String {
    let trimmed = name.trim();
    if trimmed.is_empty()
        || trimmed.contains("Volume{")
        || trimmed.starts_with(r"\\?\")
        || trimmed.starts_with(r"\\.\")
    {
        mount.to_string()
    } else {
        trimmed.to_string()
    }
}

#[cfg(windows)]
fn classify(mount: &Path, removable_hint: bool) -> &'static str {
    if removable_hint {
        return "external";
    }
    let Some(root) = drive_root(mount) else {
        return "unknown";
    };
    let dtype = drive_type(&root);
    const DRIVE_REMOVABLE: u32 = 2;
    const DRIVE_FIXED: u32 = 3;
    const DRIVE_REMOTE: u32 = 4;
    const DRIVE_CDROM: u32 = 5;
    if dtype == DRIVE_REMOVABLE || dtype == DRIVE_CDROM {
        return "external";
    }
    if dtype == DRIVE_REMOTE {
        return "unknown";
    }
    match bus_kind(&root) {
        Some(kind) => kind,
        None if dtype == DRIVE_FIXED => "unknown",
        None => "unknown",
    }
}

#[cfg(not(windows))]
fn classify(_mount: &Path, removable_hint: bool) -> &'static str {
    if removable_hint {
        "external"
    } else {
        "internal"
    }
}

#[cfg(windows)]
fn drive_root(mount: &Path) -> Option<String> {
    let text = mount.to_string_lossy();
    let mut chars = text.chars();
    let letter = chars.next()?;
    if !letter.is_ascii_alphabetic() {
        return None;
    }
    if chars.next() != Some(':') {
        return None;
    }
    Some(format!("{}:\\", letter.to_ascii_uppercase()))
}

#[cfg(windows)]
fn drive_type(root: &str) -> u32 {
    use std::ffi::OsStr;
    use std::os::windows::ffi::OsStrExt;
    use windows::core::PCWSTR;
    use windows::Win32::Storage::FileSystem::GetDriveTypeW;
    let wide: Vec<u16> = OsStr::new(root)
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();
    unsafe { GetDriveTypeW(PCWSTR(wide.as_ptr())) }
}

#[cfg(windows)]
fn bus_kind(root: &str) -> Option<&'static str> {
    use std::ffi::OsStr;
    use std::os::windows::ffi::OsStrExt;
    use windows::core::PCWSTR;
    use windows::Win32::Foundation::CloseHandle;
    use windows::Win32::Storage::FileSystem::{
        CreateFileW, FILE_SHARE_READ, FILE_SHARE_WRITE, OPEN_EXISTING,
    };
    use windows::Win32::System::Ioctl::{
        PropertyStandardQuery, StorageDeviceProperty, IOCTL_STORAGE_QUERY_PROPERTY,
        STORAGE_DEVICE_DESCRIPTOR, STORAGE_PROPERTY_QUERY,
    };
    use windows::Win32::System::IO::DeviceIoControl;

    let letter = root.chars().next()?;
    let device = format!(r"\\.\{letter}:");
    let wide: Vec<u16> = OsStr::new(&device)
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();
    let handle = unsafe {
        CreateFileW(
            PCWSTR(wide.as_ptr()),
            0,
            FILE_SHARE_READ | FILE_SHARE_WRITE,
            None,
            OPEN_EXISTING,
            Default::default(),
            None,
        )
    }
    .ok()?;

    let query = STORAGE_PROPERTY_QUERY {
        PropertyId: StorageDeviceProperty,
        QueryType: PropertyStandardQuery,
        AdditionalParameters: [0],
    };
    let mut out = vec![0u8; 1024];
    let mut returned = 0u32;
    let ok = unsafe {
        DeviceIoControl(
            handle,
            IOCTL_STORAGE_QUERY_PROPERTY,
            Some(&query as *const _ as *const _),
            std::mem::size_of_val(&query) as u32,
            Some(out.as_mut_ptr() as *mut _),
            out.len() as u32,
            Some(&mut returned),
            None,
        )
    };
    unsafe {
        let _ = CloseHandle(handle);
    }
    ok.ok()?;
    let need = std::mem::size_of::<STORAGE_DEVICE_DESCRIPTOR>().saturating_sub(1);
    if (returned as usize) < need {
        return None;
    }
    let desc =
        unsafe { std::ptr::read_unaligned(out.as_ptr() as *const STORAGE_DEVICE_DESCRIPTOR) };
    Some(kind_from_bus(desc.BusType.0))
}

#[cfg(windows)]
fn kind_from_bus(bus: i32) -> &'static str {
    // STORAGE_BUS_TYPE values from winioctl.h
    const USB: i32 = 7;
    const IEEE1394: i32 = 4;
    const SD: i32 = 12;
    const MMC: i32 = 13;
    const ATA: i32 = 3;
    const ATAPI: i32 = 2;
    const SCSI: i32 = 1;
    const RAID: i32 = 8;
    const SAS: i32 = 10;
    const SATA: i32 = 11;
    const VIRTUAL: i32 = 14;
    const FILE_BACKED: i32 = 15;
    const NVME: i32 = 17;
    match bus {
        USB | IEEE1394 | SD | MMC => "external",
        ATA | ATAPI | SCSI | RAID | SAS | SATA | VIRTUAL | FILE_BACKED | NVME => "internal",
        _ => "unknown",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn found(device: &str, name: &str, path: &str, total: u64, free: u64) -> Found {
        Found {
            device: device.to_string(),
            disk: DiskOut {
                name: name.to_string(),
                path: path.to_string(),
                total_bytes: total,
                free_bytes: free,
                kind: "internal",
                online: true,
            },
        }
    }

    fn paths(disks: &[DiskOut]) -> Vec<&str> {
        disks.iter().map(|d| d.path.as_str()).collect()
    }

    #[test]
    fn macos_root_and_data_volume_are_one_disk() {
        // As `sysinfo` reports an APFS boot volume group: same label, same container figures.
        let list = vec![
            found(
                "Macintosh HD",
                "Macintosh HD",
                "/System/Volumes/Data",
                994,
                256,
            ),
            found("Macintosh HD", "Macintosh HD", "/", 994, 256),
        ];
        let out = dedupe_volumes(list, Platform::MacOs);
        assert_eq!(paths(&out), ["/"]);
        assert_eq!(out[0].free_bytes, 256, "free space is counted once");
    }

    #[test]
    fn macos_data_volume_is_kept_when_root_is_not_listed() {
        let list = vec![found(
            "Macintosh HD - Data",
            "Macintosh HD - Data",
            "/System/Volumes/Data",
            994,
            256,
        )];
        assert_eq!(
            paths(&dedupe_volumes(list, Platform::MacOs)),
            ["/System/Volumes/Data"]
        );
    }

    #[test]
    fn macos_data_volume_with_a_different_label_is_still_the_root_volume() {
        let list = vec![
            found("Macintosh HD", "Macintosh HD", "/", 994, 256),
            found(
                "Macintosh HD - Data",
                "Macintosh HD - Data",
                "/System/Volumes/Data",
                994,
                255,
            ),
        ];
        assert_eq!(paths(&dedupe_volumes(list, Platform::MacOs)), ["/"]);
    }

    #[test]
    fn macos_keeps_a_separate_external_disk() {
        let list = vec![
            found("Macintosh HD", "Macintosh HD", "/", 994, 256),
            found(
                "Macintosh HD",
                "Macintosh HD",
                "/System/Volumes/Data",
                994,
                256,
            ),
            found("Backup", "Backup", "/Volumes/Backup", 2000, 1500),
        ];
        assert_eq!(
            paths(&dedupe_volumes(list, Platform::MacOs)),
            ["/", "/Volumes/Backup"]
        );
    }

    #[test]
    fn macos_drops_helper_volumes_of_the_root_container() {
        let list = vec![
            found("Macintosh HD", "Macintosh HD", "/", 994, 256),
            found("VM", "VM", "/System/Volumes/VM", 994, 256),
            found("Preboot", "Preboot", "/System/Volumes/Preboot", 994, 256),
        ];
        assert_eq!(paths(&dedupe_volumes(list, Platform::MacOs)), ["/"]);
    }

    #[test]
    fn macos_merges_same_label_and_identical_figures_elsewhere() {
        let list = vec![
            found("Photos", "Photos", "/Volumes/Photos", 500, 100),
            found("Photos", "Photos", "/Volumes/Photos 1", 500, 100),
        ];
        assert_eq!(
            paths(&dedupe_volumes(list, Platform::MacOs)),
            ["/Volumes/Photos"]
        );
    }

    #[test]
    fn macos_keeps_two_disks_with_the_same_label_but_different_figures() {
        let list = vec![
            found("Untitled", "Untitled", "/Volumes/Untitled", 500, 100),
            found("Untitled", "Untitled", "/Volumes/Untitled 1", 1000, 900),
        ];
        assert_eq!(dedupe_volumes(list, Platform::MacOs).len(), 2);
    }

    #[test]
    fn linux_bind_mounts_of_one_device_are_one_disk() {
        let list = vec![
            found("/dev/sda1", "/dev/sda1", "/etc/hosts", 100, 40),
            found("/dev/sda1", "/dev/sda1", "/", 100, 40),
            found("/dev/sdb1", "/dev/sdb1", "/mnt/media", 200, 20),
        ];
        assert_eq!(
            paths(&dedupe_volumes(list, Platform::Other)),
            ["/", "/mnt/media"]
        );
    }

    #[test]
    fn linux_mounts_without_a_device_node_are_not_merged() {
        let list = vec![
            found("tmpfs", "tmpfs", "/run", 100, 90),
            found("tmpfs", "tmpfs", "/dev/shm", 100, 90),
        ];
        assert_eq!(dedupe_volumes(list, Platform::Other).len(), 2);
    }

    #[test]
    fn the_same_mount_listed_twice_is_one_disk_everywhere() {
        for platform in [Platform::Windows, Platform::MacOs, Platform::Other] {
            let list = vec![
                found("a", "a", "/mnt/x", 1, 1),
                found("b", "b", "/MNT/X", 1, 1),
            ];
            assert_eq!(dedupe_volumes(list, platform).len(), 1, "{platform:?}");
        }
    }

    #[test]
    fn windows_drives_are_never_merged_by_label_or_size() {
        // Two drives with the same label and identical numbers are still two drive letters.
        let list = vec![
            found("Data", "Data", "C:\\", 500, 100),
            found("Data", "Data", "D:\\", 500, 100),
            found("Data", "Data", "E:\\", 500, 100),
        ];
        let out = dedupe_volumes(list, Platform::Windows);
        assert_eq!(paths(&out), ["C:\\", "D:\\", "E:\\"]);
    }

    #[test]
    fn windows_still_drops_a_repeated_drive_letter_ignoring_case() {
        let list = vec![
            found("Data", "Data", "C:\\", 500, 100),
            found("Data", "Data", "c:\\", 500, 100),
        ];
        assert_eq!(dedupe_volumes(list, Platform::Windows).len(), 1);
    }

    #[test]
    fn order_of_the_surviving_disks_is_kept() {
        let list = vec![
            found("/dev/sdb1", "/dev/sdb1", "/mnt/b", 1, 1),
            found("/dev/sda1", "/dev/sda1", "/", 1, 1),
            found("/dev/sdc1", "/dev/sdc1", "/mnt/c", 1, 1),
        ];
        assert_eq!(
            paths(&dedupe_volumes(list, Platform::Other)),
            ["/mnt/b", "/", "/mnt/c"]
        );
    }
}
