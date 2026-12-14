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
    let mut out = Vec::new();
    for disk in disks.list() {
        let mount = disk.mount_point();
        if mount.as_os_str().is_empty() {
            continue;
        }
        let path = mount.to_string_lossy().into_owned();
        if out.iter().any(|item: &DiskOut| item.path.eq_ignore_ascii_case(&path)) {
            continue;
        }
        let raw_name = disk.name().to_string_lossy();
        let name = display_name(raw_name.as_ref(), &path);
        let kind = classify(mount, disk.is_removable());
        out.push(DiskOut {
            name,
            path,
            total_bytes: disk.total_space(),
            free_bytes: disk.available_space(),
            kind,
            online: true,
        });
    }
    out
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
    use std::os::windows::ffi::OsStrExt;
    use std::ffi::OsStr;
    use windows::core::PCWSTR;
    use windows::Win32::Storage::FileSystem::GetDriveTypeW;
    let wide: Vec<u16> = OsStr::new(root).encode_wide().chain(std::iter::once(0)).collect();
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
    use windows::Win32::System::IO::DeviceIoControl;
    use windows::Win32::System::Ioctl::{
        IOCTL_STORAGE_QUERY_PROPERTY, PropertyStandardQuery, STORAGE_DEVICE_DESCRIPTOR,
        STORAGE_PROPERTY_QUERY, StorageDeviceProperty,
    };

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
    let desc = unsafe { std::ptr::read_unaligned(out.as_ptr() as *const STORAGE_DEVICE_DESCRIPTOR) };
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
