use std::fs::OpenOptions;
use std::io::ErrorKind;
use std::path::{Component, Path, PathBuf};

use crate::error::ApiError;

#[derive(Debug)]
pub struct Resolved {
    /// Canonical path when the target exists and stays inside the share.
    /// When the target does not exist yet, the canonical parent plus the remaining safe segments.
    pub absolute: PathBuf,
    /// Share root joined with the normalized segments, without following the final symlink.
    pub lexical: PathBuf,
    pub relative: String,
}

pub fn same_path(a: &Path, b: &Path) -> bool {
    if cfg!(windows) {
        a.as_os_str().eq_ignore_ascii_case(b.as_os_str())
    } else {
        a == b
    }
}

/// Component-wise prefix. `...\share` does not contain `...\share2`.
pub fn is_inside(root: &Path, candidate: &Path) -> bool {
    let root = dunce::simplified(root);
    let candidate = dunce::simplified(candidate);
    let root_c: Vec<Component<'_>> = root.components().collect();
    let cand_c: Vec<Component<'_>> = candidate.components().collect();
    if root_c.is_empty() || cand_c.len() < root_c.len() {
        return false;
    }
    root_c
        .iter()
        .zip(cand_c.iter())
        .all(|(a, b)| components_eq(*a, *b))
}

fn components_eq(a: Component<'_>, b: Component<'_>) -> bool {
    match (a, b) {
        (Component::Prefix(left), Component::Prefix(right)) => {
            if cfg!(windows) {
                left.as_os_str().eq_ignore_ascii_case(right.as_os_str())
            } else {
                left.as_os_str() == right.as_os_str()
            }
        }
        (Component::RootDir, Component::RootDir) => true,
        (Component::CurDir, Component::CurDir) => true,
        (Component::ParentDir, Component::ParentDir) => false,
        (Component::Normal(left), Component::Normal(right)) => {
            if cfg!(windows) {
                left.eq_ignore_ascii_case(right)
            } else {
                left == right
            }
        }
        _ => false,
    }
}

/// Data folders of the servers running in this process. A share made before the data-folder
/// check existed may still overlap one; nothing inside it (account database, assistant key,
/// partial uploads, version copies) may be reached through a share.
static DATA_DIRS: std::sync::Mutex<Vec<PathBuf>> = std::sync::Mutex::new(Vec::new());

/// Registers the server's data folder so share paths cannot reach into it.
pub fn protect_data_dir(data_dir: &Path) {
    if let Ok(canon) = dunce::canonicalize(data_dir) {
        let mut dirs = DATA_DIRS.lock().unwrap_or_else(|e| e.into_inner());
        if !dirs.iter().any(|known| same_path(known, &canon)) {
            dirs.push(canon);
        }
    }
}

/// True for the data folder and everything inside it. Walkers that already hold a canonical
/// path (zip, copy, the indexer) skip these entries.
///
/// The one exception is the sample-files folder (`<data>/sample-files`, see `sample.rs`). The
/// server creates it itself, it only ever holds generated demo files, and "Add sample files"
/// registers it as a share, so it must stay reachable.
pub fn in_data_dir(path: &Path) -> bool {
    let dirs = DATA_DIRS.lock().unwrap_or_else(|e| e.into_inner());
    dirs.iter()
        .any(|dir| is_inside(dir, path) && !is_inside(&dir.join(crate::sample::DIR_NAME), path))
}

/// True for the data folder and every folder that contains it. Renaming, moving or trashing one
/// of these would take the database with it.
pub fn holds_data_dir(path: &Path) -> bool {
    let dirs = DATA_DIRS.lock().unwrap_or_else(|e| e.into_inner());
    dirs.iter().any(|dir| is_inside(path, dir))
}

pub fn prepare_share_dir(path: &str) -> Result<PathBuf, ApiError> {
    if path.is_empty() || path.contains('\0') {
        return Err(ApiError::bad("invalid share path"));
    }
    let canon =
        dunce::canonicalize(Path::new(path)).map_err(|_| ApiError::bad("share path not found"))?;
    if !canon.is_dir() {
        return Err(ApiError::bad("share path is not a directory"));
    }
    std::fs::read_dir(&canon).map_err(|_| ApiError::bad("cannot open share path"))?;
    Ok(canon)
}

/// Folder at the root of every share that holds deleted items. Clients never see it.
pub const TRASH_DIR: &str = ".hearth-trash";

/// A leading `~` is an ordinary file name (Office writes `~$lock.docx`): paths are never
/// shell-expanded, and every segment is joined under the share root and re-checked.
pub fn normalize_relative(input: &str) -> Result<Vec<String>, ApiError> {
    if input.len() > 8192 || input.contains('\0') {
        return Err(ApiError::escape());
    }
    let unified = input.replace('\\', "/");
    if unified.starts_with('/') || has_drive_prefix(&unified) {
        return Err(ApiError::escape());
    }
    let mut parts = Vec::new();
    for seg in unified.split('/') {
        if seg.is_empty() || seg == "." {
            continue;
        }
        if !is_single_segment(seg) {
            return Err(ApiError::escape());
        }
        parts.push(seg.to_string());
    }
    if parts.len() > 128 {
        return Err(ApiError::escape());
    }
    if parts
        .first()
        .is_some_and(|first| first.eq_ignore_ascii_case(TRASH_DIR))
    {
        return Err(ApiError::bad("reserved name"));
    }
    Ok(parts)
}

pub fn normalize_folder(folder: &str) -> Result<String, ApiError> {
    let folder = folder.trim();
    if folder.is_empty() {
        return Err(ApiError::bad("invalid backup folder"));
    }
    let parts = normalize_relative(folder)?;
    if parts.is_empty() {
        return Err(ApiError::bad("invalid backup folder"));
    }
    Ok(parts.join("/"))
}

fn has_drive_prefix(value: &str) -> bool {
    let bytes = value.as_bytes();
    bytes.len() >= 2 && bytes[0].is_ascii_alphabetic() && bytes[1] == b':'
}

/// Names Windows treats as devices (`CON`, `NUL`, `COM1`, `aux.txt`, ...) or silently rewrites
/// (a trailing dot or space is dropped, so `.hearth-trash.` would reach `.hearth-trash`).
/// Opening a device name in a share folder does not create a file. Enforced on Windows only, where
/// it matters; Linux and macOS may name files `con.txt`.
pub fn windows_unsafe_name(seg: &str) -> bool {
    if seg.ends_with('.') || seg.ends_with(' ') {
        return true;
    }
    let stem = seg
        .split('.')
        .next()
        .unwrap_or(seg)
        .trim_end_matches(' ')
        .to_ascii_uppercase();
    matches!(
        stem.as_str(),
        "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$" | "CLOCK$"
    ) || ((stem.starts_with("COM") || stem.starts_with("LPT"))
        && stem.len() == 4
        && stem.as_bytes()[3].is_ascii_digit()
        && stem.as_bytes()[3] != b'0')
}

fn is_single_segment(seg: &str) -> bool {
    if seg.is_empty() || seg == "." || seg == ".." {
        return false;
    }
    if cfg!(windows) && windows_unsafe_name(seg) {
        return false;
    }
    if seg.contains(['\\', '/', ':', '\0']) {
        return false;
    }
    if Path::new(seg).is_absolute() {
        return false;
    }
    true
}

pub fn resolve_in_share(
    share_root: &Path,
    rel: &str,
    must_exist: bool,
) -> Result<Resolved, ApiError> {
    let parts = normalize_relative(rel)?;
    let root = dunce::canonicalize(share_root).map_err(|_| ApiError::escape())?;

    let mut existing = root.clone();
    let mut idx = 0usize;
    while idx < parts.len() {
        let next = existing.join(&parts[idx]);
        match std::fs::symlink_metadata(&next) {
            Ok(_) => {
                existing = next;
                idx += 1;
            }
            Err(err) if err.kind() == ErrorKind::NotFound => break,
            Err(err) => return Err(err.into()),
        }
    }

    let existing_canon = dunce::canonicalize(&existing).map_err(|_| ApiError::escape())?;
    if !is_inside(&root, &existing_canon) {
        return Err(ApiError::escape());
    }
    if idx < parts.len() && !existing_canon.is_dir() {
        return Err(ApiError::bad("not a directory"));
    }

    let mut absolute = existing_canon;
    for part in &parts[idx..] {
        absolute.push(part);
    }

    if idx < parts.len() && must_exist {
        return Err(ApiError::not_found("not found"));
    }

    if idx == parts.len() || absolute.exists() {
        if let Ok(canon) = dunce::canonicalize(&absolute) {
            if !is_inside(&root, &canon) {
                return Err(ApiError::escape());
            }
            absolute = canon;
        }
    }

    // The name check above is lexical. This one is on the real path, so a symlink back into the
    // share, a trailing dot or a short name on Windows cannot reach the trash by another name.
    if is_inside(&root.join(TRASH_DIR), &absolute) {
        return Err(ApiError::bad("reserved name"));
    }

    if in_data_dir(&absolute) {
        return Err(ApiError::escape());
    }

    let mut lexical = root.clone();
    for part in &parts {
        lexical.push(part);
    }

    Ok(Resolved {
        absolute,
        lexical,
        relative: parts.join("/"),
    })
}

pub fn resolve_existing_dir(share_root: &Path, rel: &str) -> Result<Resolved, ApiError> {
    let resolved = resolve_in_share(share_root, rel, true)?;
    if !resolved.absolute.is_dir() {
        return Err(ApiError::bad("not a directory"));
    }
    Ok(resolved)
}

pub fn resolve_existing_file(share_root: &Path, rel: &str) -> Result<Resolved, ApiError> {
    let resolved = resolve_in_share(share_root, rel, true)?;
    if resolved.absolute.is_dir() {
        return Err(ApiError::bad("not a file"));
    }
    if !resolved.absolute.is_file() {
        return Err(ApiError::not_found("not found"));
    }
    Ok(resolved)
}

pub fn join_rel(dir: &str, name: &str) -> String {
    if dir.is_empty() {
        name.to_string()
    } else {
        format!("{dir}/{name}")
    }
}

pub fn split_filename(filename: &str) -> (&str, &str) {
    if let Some(index) = filename.rfind('.') {
        if index > 0 && index + 1 < filename.len() {
            return (&filename[..index], &filename[index + 1..]);
        }
    }
    (filename, "")
}

pub fn collision_candidate(filename: &str, n: u32) -> String {
    if n <= 1 {
        return filename.to_string();
    }
    let (stem, ext) = split_filename(filename);
    if ext.is_empty() {
        format!("{stem} ({n})")
    } else {
        format!("{stem} ({n}).{ext}")
    }
}

/// Create a new file in `dir` using the collision rule. `n = 1` keeps the original name.
pub fn allocate_new_file(
    dir: &Path,
    filename: &str,
) -> Result<(String, std::fs::File, PathBuf), ApiError> {
    if !is_single_segment(filename) && filename != "." && filename != ".." {
        // Filenames produced by collision_candidate stay a single segment.
        // Reject anything that is not a plain segment before we touch the disk.
        if filename.is_empty()
            || filename.contains(['/', '\\', ':', '\0'])
            || filename == "."
            || filename == ".."
        {
            return Err(ApiError::bad("invalid filename"));
        }
    }
    let mut n = 1u32;
    loop {
        if n > 100_000 {
            return Err(ApiError::conflict("too many files"));
        }
        let name = collision_candidate(filename, n);
        if name.contains(['/', '\\', '\0', ':']) || name == "." || name == ".." {
            return Err(ApiError::bad("invalid filename"));
        }
        let dest = dir.join(&name);
        match OpenOptions::new()
            .read(true)
            .write(true)
            .create_new(true)
            .open(&dest)
        {
            Ok(file) => return Ok((name, file, dest)),
            Err(err) if err.kind() == ErrorKind::AlreadyExists => n += 1,
            Err(err) => return Err(err.into()),
        }
    }
}

pub fn require_filename(name: &str) -> Result<String, ApiError> {
    let unified = name.replace('\\', "/");
    let seg = unified
        .rsplit('/')
        .find(|part| !part.is_empty())
        .unwrap_or("");
    if seg.is_empty()
        || seg == "."
        || seg == ".."
        || seg.contains([':', '\0', '/', '\\'])
        || seg.chars().count() > 240
        || seg.eq_ignore_ascii_case(TRASH_DIR)
        || (cfg!(windows) && windows_unsafe_name(seg))
    {
        return Err(ApiError::bad("invalid filename"));
    }
    Ok(seg.to_string())
}

/// Reduce a device name to one path segment. `../escape` cannot leave the share.
pub fn safe_device_name(name: &str) -> String {
    let unified = name.replace('\\', "/");
    let mut out = String::new();
    for seg in unified.split('/') {
        if seg.is_empty() || seg == "." || seg == ".." {
            continue;
        }
        for ch in seg.chars() {
            if matches!(ch, ':' | '*' | '?' | '"' | '<' | '>' | '|' | '\0') {
                continue;
            }
            out.push(ch);
        }
    }
    let trimmed = out.trim().trim_end_matches(['.', ' ']);
    if trimmed.is_empty() || trimmed == "." || trimmed == ".." {
        "device".to_string()
    } else {
        trimmed.to_string()
    }
}

pub fn safe_filename(name: &str) -> Result<String, ApiError> {
    let unified = name.replace('\\', "/");
    let mut last = String::new();
    for seg in unified.split('/') {
        if seg.is_empty() || seg == "." || seg == ".." {
            continue;
        }
        last = seg
            .chars()
            .filter(|ch| {
                !matches!(
                    ch,
                    ':' | '*' | '?' | '"' | '<' | '>' | '|' | '\0' | '/' | '\\'
                )
            })
            .collect();
    }
    let cleaned = last.trim().trim_end_matches(['.', ' ']).to_string();
    if cleaned.is_empty()
        || cleaned == "."
        || cleaned == ".."
        || cleaned.chars().count() > 240
        || cleaned.eq_ignore_ascii_case(TRASH_DIR)
        || (cfg!(windows) && windows_unsafe_name(&cleaned))
    {
        return Err(ApiError::bad("invalid filename"));
    }
    Ok(cleaned)
}

pub fn remove_path(path: &Path) -> Result<(), ApiError> {
    let meta = std::fs::symlink_metadata(path)?;
    if meta.file_type().is_symlink() {
        if std::fs::remove_file(path).is_err() {
            std::fs::remove_dir(path)?;
        }
        return Ok(());
    }
    if meta.is_dir() {
        std::fs::remove_dir_all(path)?;
    } else {
        std::fs::remove_file(path)?;
    }
    Ok(())
}

pub fn content_type_for(filename: &str) -> &'static str {
    let lower = filename.to_ascii_lowercase();
    if lower.ends_with(".jpg") || lower.ends_with(".jpeg") {
        "image/jpeg"
    } else if lower.ends_with(".png") {
        "image/png"
    } else if lower.ends_with(".gif") {
        "image/gif"
    } else if lower.ends_with(".webp") {
        "image/webp"
    } else if lower.ends_with(".mp4") {
        "video/mp4"
    } else if lower.ends_with(".mov") {
        "video/quicktime"
    } else if lower.ends_with(".webm") {
        "video/webm"
    } else if lower.ends_with(".m4v") {
        "video/x-m4v"
    } else {
        "application/octet-stream"
    }
}

pub fn content_disposition(filename: &str) -> String {
    disposition(filename, "attachment")
}

pub fn inline_disposition(filename: &str) -> String {
    disposition(filename, "inline")
}

fn disposition(filename: &str, kind: &str) -> String {
    let mut fallback = String::new();
    for ch in filename.chars() {
        if ch.is_ascii() && ch != '"' && ch != '\\' && !ch.is_control() {
            fallback.push(ch);
        } else {
            fallback.push('_');
        }
    }
    if fallback.is_empty() {
        fallback.push_str("download");
    }
    let mut encoded = String::new();
    for byte in filename.bytes() {
        if byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'.' | b'_' | b'~') {
            encoded.push(byte as char);
        } else {
            encoded.push_str(&format!("%{byte:02X}"));
        }
    }
    format!("{kind}; filename=\"{fallback}\"; filename*=UTF-8''{encoded}")
}

pub fn validate_share_name(name: &str) -> Result<String, ApiError> {
    let name = name.trim();
    let len = name.chars().count();
    if !(1..=80).contains(&len) || name.chars().any(|ch| ch.is_control()) {
        return Err(ApiError::bad("invalid share name"));
    }
    Ok(name.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalize_relative_rejects_reserved_first_segment() {
        for bad in [
            ".hearth-trash",
            ".hearth-trash/x",
            ".hearth-trash\\x",
            "./.hearth-trash/a",
        ] {
            assert!(normalize_relative(bad).is_err(), "{bad} should be rejected");
        }
        assert_eq!(
            normalize_relative("a/.hearth-trash").unwrap(),
            ["a", ".hearth-trash"]
        );
        assert!(normalize_folder(".hearth-trash").is_err());
    }

    #[test]
    fn tilde_names_are_plain_file_names() {
        assert_eq!(
            normalize_relative("~$report.docx").unwrap(),
            ["~$report.docx"]
        );
        assert_eq!(normalize_relative("~").unwrap(), ["~"]);
        assert_eq!(normalize_relative("~/x").unwrap(), ["~", "x"]);
        assert_eq!(normalize_relative("~user\\a").unwrap(), ["~user", "a"]);
        for bad in [
            "/x", "\\x", "C:/x", "c:x", "../x", "a/../x", "~/../x", "~\\..\\x",
        ] {
            assert!(normalize_relative(bad).is_err(), "{bad} should be rejected");
        }
        let base = tempfile::tempdir().unwrap();
        std::fs::write(base.path().join("~$lock.docx"), b"x").unwrap();
        let hit = resolve_in_share(base.path(), "~$lock.docx", true).unwrap();
        assert!(hit.absolute.ends_with("~$lock.docx"));
        assert!(is_inside(
            &dunce::canonicalize(base.path()).unwrap(),
            &hit.absolute
        ));
    }

    #[test]
    fn collision_candidate_rules() {
        assert_eq!(collision_candidate("photo.jpg", 1), "photo.jpg");
        assert_eq!(collision_candidate("photo.jpg", 2), "photo (2).jpg");
        assert_eq!(collision_candidate("photo.jpg", 3), "photo (3).jpg");
        assert_eq!(
            collision_candidate("archive.tar.gz", 2),
            "archive.tar (2).gz"
        );
        assert_eq!(collision_candidate("README", 2), "README (2)");
        assert_eq!(collision_candidate(".gitignore", 2), ".gitignore (2)");
    }

    #[test]
    fn sibling_prefix_is_outside() {
        let base = tempfile::tempdir().unwrap();
        let share = base.path().join("share");
        let share2 = base.path().join("share2");
        std::fs::create_dir(&share).unwrap();
        std::fs::create_dir(&share2).unwrap();
        std::fs::write(share2.join("secret.txt"), b"secret").unwrap();
        let root = dunce::canonicalize(&share).unwrap();
        let sibling = dunce::canonicalize(&share2).unwrap();
        assert!(is_inside(&root, &root));
        assert!(!is_inside(&root, &sibling));
        let secret = dunce::canonicalize(share2.join("secret.txt")).unwrap();
        assert!(!is_inside(&root, &secret));
        let sibling_text = sibling.to_string_lossy().into_owned();
        let root_text = root.to_string_lossy().into_owned();
        assert!(sibling_text.starts_with(&root_text));

        let err = resolve_in_share(&share, "../share2/secret.txt", true).unwrap_err();
        assert_eq!(err.message, "path escapes share");
        let err = resolve_in_share(&share, r"..\share2\secret.txt", true).unwrap_err();
        assert_eq!(err.message, "path escapes share");
        let abs = share2.join("secret.txt");
        let err = resolve_in_share(&share, &abs.display().to_string(), true).unwrap_err();
        assert_eq!(err.message, "path escapes share");
        let err = resolve_in_share(&share, "foo/../../share2/secret.txt", true).unwrap_err();
        assert_eq!(err.message, "path escapes share");
    }

    #[test]
    fn windows_device_and_rewritten_names_are_recognised() {
        for bad in [
            "CON",
            "con",
            "Nul.txt",
            "aux.tar.gz",
            "COM1",
            "lpt9.log",
            "COM1 .txt",
            "name.",
            "name ",
            ".hearth-trash.",
            "CONIN$",
        ] {
            assert!(windows_unsafe_name(bad), "{bad}");
        }
        for ok in [
            "console",
            "COM0",
            "COM10",
            "LPT",
            "communication.txt",
            "a.con",
            "nul2",
            ".hearth-trash",
            "report.pdf",
        ] {
            assert!(!windows_unsafe_name(ok), "{ok}");
        }
    }

    #[test]
    fn the_trash_folder_name_cannot_be_uploaded_as_a_file() {
        for name in [".hearth-trash", ".HEARTH-TRASH", "dir/.hearth-trash"] {
            assert!(require_filename(name).is_err(), "{name}");
            assert!(safe_filename(name).is_err(), "{name}");
        }
        assert!(require_filename("a.hearth-trash").is_ok());
    }

    #[test]
    fn device_name_parent_segment_stays_one_segment() {
        assert_eq!(safe_device_name("../escape"), "escape");
        assert_eq!(safe_device_name(r"..\escape"), "escape");
        assert_eq!(safe_device_name(".."), "device");
        assert_eq!(safe_device_name("Pixel"), "Pixel");
    }
}
