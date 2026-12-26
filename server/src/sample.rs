//! Optional sample files, so a fresh install has something to look at.
//!
//! Nothing here runs on its own. An admin asks for it (`POST /api/v1/sample`, or the
//! `sample_files` flag in first-run setup) and removes it again the same way
//! (`DELETE /api/v1/sample`). Everything is generated from the code below: no downloads,
//! no personal data, a few kilobytes in total.
//!
//! Safety rules, in the order they matter:
//!
//! * The files only ever go into `<data dir>/sample-files`, never anywhere else.
//! * Installing never overwrites a file that is already there.
//! * Removing only deletes a file whose path, size and SHA-256 are exactly what this
//!   module generates. Anything the owner changed or added is left alone, and the folder is
//!   only removed with `remove_dir`, never `remove_dir_all`.
//! * Removing refuses a sample folder that is a symlink, or that does not canonicalise to
//!   exactly `<data dir>/sample-files`.

use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{Duration, SystemTime};

use axum::extract::State;
use axum::http::{HeaderMap, StatusCode};
use axum::Json;
use serde::Serialize;
use sha2::{Digest, Sha256};

use crate::db;
use crate::error::ApiError;
use crate::files::{self, ShareOut};
use crate::{auth, index, paths, sharing, AppState};

/// The only folder the sample files are written to, inside the data directory.
pub(crate) const DIR_NAME: &str = "sample-files";
/// Name of the share that points at the sample folder.
pub(crate) const SHARE_NAME: &str = "Sample files";

/// Installing and removing take turns, so two clicks cannot register the share twice.
static LOCK: Mutex<()> = Mutex::new(());

fn lock() -> std::sync::MutexGuard<'static, ()> {
    LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

pub(crate) fn sample_dir(data_dir: &Path) -> PathBuf {
    data_dir.join(DIR_NAME)
}

// ---------------------------------------------------------------------------------------
// What gets generated
// ---------------------------------------------------------------------------------------

pub(crate) struct SampleFile {
    pub rel: String,
    pub bytes: Vec<u8>,
    /// How long ago the file was last changed, so Recent and the old files list look real.
    pub age_days: u64,
}

pub(crate) struct Plan {
    /// Folders to create, parents before children, relative to the sample folder.
    pub dirs: Vec<String>,
    pub files: Vec<SampleFile>,
}

impl Plan {
    fn file(&self, rel: &str) -> Option<&SampleFile> {
        self.files.iter().find(|f| f.rel == rel)
    }
}

struct Scene {
    title: &'static str,
    sky: (&'static str, &'static str),
    sun: &'static str,
    sun_at: (u32, u32),
    far: &'static str,
    near: &'static str,
}

fn svg(scene: &Scene) -> String {
    let Scene {
        title,
        sky,
        sun,
        sun_at,
        far,
        near,
    } = scene;
    let (sky_top, sky_bottom) = sky;
    let (sun_x, sun_y) = sun_at;
    format!(
        r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 400" width="640" height="400" role="img" aria-label="{title}">
  <title>{title}</title>
  <desc>A simple illustration drawn by Pocket NAS for its sample folder.</desc>
  <defs>
    <linearGradient id="sky" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="{sky_top}"/>
      <stop offset="1" stop-color="{sky_bottom}"/>
    </linearGradient>
  </defs>
  <rect width="640" height="400" fill="url(#sky)"/>
  <circle cx="{sun_x}" cy="{sun_y}" r="46" fill="{sun}" opacity="0.92"/>
  <g fill="#ffffff" opacity="0.7">
    <ellipse cx="140" cy="86" rx="54" ry="14"/>
    <ellipse cx="176" cy="76" rx="38" ry="12"/>
    <ellipse cx="470" cy="128" rx="60" ry="14"/>
    <ellipse cx="506" cy="118" rx="34" ry="11"/>
  </g>
  <path d="M0 270 C 120 210 220 250 330 225 S 540 200 640 250 V400 H0 Z" fill="{far}"/>
  <path d="M0 320 C 140 280 260 330 380 300 S 560 290 640 320 V400 H0 Z" fill="{near}"/>
  <text x="32" y="368" font-family="Helvetica, Arial, sans-serif" font-size="28" fill="#ffffff" opacity="0.94">{title}</text>
</svg>
"##
    )
}

const SCENES: &[(&str, Scene)] = &[
    (
        "Photos/Holiday/Beach.svg",
        Scene {
            title: "Beach",
            sky: ("#7cc4f2", "#e6f6ff"),
            sun: "#ffd25e",
            sun_at: (500, 96),
            far: "#3f9fb5",
            near: "#f0d9a0",
        },
    ),
    (
        "Photos/Holiday/Mountains.svg",
        Scene {
            title: "Mountains",
            sky: ("#5b86c9", "#cfe0f7"),
            sun: "#fff1b8",
            sun_at: (130, 110),
            far: "#6d7fa8",
            near: "#3e5a46",
        },
    ),
    (
        "Photos/Holiday/Lake.svg",
        Scene {
            title: "Lake at dawn",
            sky: ("#f4a6a0", "#fde8c8"),
            sun: "#fff6d6",
            sun_at: (320, 150),
            far: "#4e7a8c",
            near: "#2f5560",
        },
    ),
    (
        "Photos/Holiday/Sunset.svg",
        Scene {
            title: "Sunset",
            sky: ("#e8575f", "#ffb86b"),
            sun: "#fff2a8",
            sun_at: (440, 190),
            far: "#7b3f6e",
            near: "#3a2a4f",
        },
    ),
    (
        "Photos/Pets/Sleepy cat.svg",
        Scene {
            title: "Sleepy cat",
            sky: ("#f3d9c2", "#fff4ea"),
            sun: "#f7b267",
            sun_at: (110, 90),
            far: "#c9a27e",
            near: "#8f6b4f",
        },
    ),
    (
        "Photos/Pets/Dog in the park.svg",
        Scene {
            title: "Dog in the park",
            sky: ("#8fd3a8", "#e8f8d8"),
            sun: "#ffe066",
            sun_at: (540, 80),
            far: "#4fa66a",
            near: "#2f7d4c",
        },
    ),
    (
        "Photos/City/Old town.svg",
        Scene {
            title: "Old town",
            sky: ("#b7a6d9", "#f1e7ff"),
            sun: "#ffe6a8",
            sun_at: (96, 120),
            far: "#8e7ab0",
            near: "#5c4a80",
        },
    ),
    (
        "Photos/City/Harbour.svg",
        Scene {
            title: "Harbour",
            sky: ("#6fb1d8", "#dff1fb"),
            sun: "#fff0b0",
            sun_at: (560, 110),
            far: "#33779c",
            near: "#1f4f6e",
        },
    ),
    (
        "Photos/City/Night skyline.svg",
        Scene {
            title: "Night skyline",
            sky: ("#141b3d", "#3b3f7a"),
            sun: "#f4f1d0",
            sun_at: (500, 90),
            far: "#2a2f5c",
            near: "#161a38",
        },
    ),
    (
        "Photos/Nature/Garden in bloom.svg",
        Scene {
            title: "Garden in bloom",
            sky: ("#bfe7f7", "#f5fff0"),
            sun: "#ffd966",
            sun_at: (150, 90),
            far: "#79c27a",
            near: "#e47a9c",
        },
    ),
    (
        "Photos/Nature/Forest path.svg",
        Scene {
            title: "Forest path",
            sky: ("#a9d6b5", "#e7f6e3"),
            sun: "#fffbc4",
            sun_at: (330, 100),
            far: "#3f8a5a",
            near: "#235a3a",
        },
    ),
    (
        "Photos/Nature/Winter walk.svg",
        Scene {
            title: "Winter walk",
            sky: ("#c9d9ee", "#f7fbff"),
            sun: "#fffdf2",
            sun_at: (520, 100),
            far: "#b7c8de",
            near: "#e9f1fa",
        },
    ),
];

fn text(s: &str) -> Vec<u8> {
    s.as_bytes().to_vec()
}

const WELCOME: &str = "# Welcome to Pocket NAS

This folder is a **sample**. Pocket NAS made it just now so you have something to click on.
Nothing in it is real: the photos are drawings, the notes are made up, and it all lives in
one folder inside your Pocket NAS data folder.

## Things to try

- **Files**: open a folder, upload something, rename it, move it, star it.
- **Search**: look for `lemon`, `budget` or `garden`. Search reads the text inside notes
  as well as file names.
- **Recent**: with nothing typed, Search lists the files that changed most lately.
- **Tidy up**: scan for duplicate photos, junk files (`.DS_Store`, `Thumbs.db`), an empty
  file, an empty folder and files that have not been touched for over a year.
- **Trash**: delete anything you like. It moves to the trash and stays there for 30 days,
  so you can bring it back.
- **Favorites**: star a file or folder and it shows up in one place.

## When you are done

Open **Settings**, find the folders list and choose **Remove sample files**. Pocket NAS
takes this folder off your shares and deletes only the files it created. Anything you added
or changed yourself is left where it is.

Your own files never go anywhere unless you add a folder to share.
";

const MEETING_NOTES: &str = "# Weekly catch-up

Date: a Tuesday, not long ago

## Agreed

- Move the family photos from the old laptop to the home server.
- Pick a lemon pasta night for Friday (see Recipes).
- Check the budget sheet before booking the trip.

## Open questions

- Who has the spare router cable?
- Should the garden plan include a bench?

## Next time

Review the reading list and the garden plan.
";

const READING_LIST: &str = "# Reading list

- The Overstory
- A Short History of Nearly Everything
- Braiding Sweetgrass
- Four Thousand Weeks
- The Pragmatic Programmer

Tip: star this file in Files and it appears under Favorites.
";

const BUDGET: &str = "Month,Rent,Food,Transport,Fun,Savings
January,900,310,60,80,250
February,900,290,55,60,250
March,900,335,60,95,250
April,900,300,70,120,250
May,900,320,65,70,300
June,900,345,80,140,300
";

const CONTACTS: &str = "Name,City,Note
Alex Example,Springfield,Neighbour with the ladder
Sam Sample,Rivertown,Birthday in June
Jo Placeholder,Lakeside,Knows a good plumber
";

const LEMON_PASTA: &str = "# Lemon pasta

Serves two. Twenty minutes.

1. Boil 200 g spaghetti in salted water.
2. Melt a knob of butter, add the zest and juice of one lemon.
3. Toss the pasta with the sauce and a splash of the pasta water.
4. Finish with black pepper, parmesan and a few basil leaves.
";

const PANCAKES: &str = "Pancakes

1 cup flour, 1 egg, 1 cup milk, a pinch of salt.
Whisk, rest for ten minutes, fry in a hot pan.
Serve with lemon and sugar, or berries.
";

const OLD_NOTES: &str = "Notes from a while ago

- Renew the library card.
- Back up the phone photos (Pocket NAS can do this for you).
- Buy a second charger.
";

const README_REDESIGN: &str = "# Website redesign

A pretend project, so the Projects folder has something in it.

- `tasks.csv` is the to-do list.
- `notes.txt` holds loose thoughts.

Goal: a calmer home page that loads in under a second.
";

const TASKS: &str = "Task,Owner,Status
Sketch the new header,Alex,done
Pick colours,Sam,in progress
Write the about page,Jo,todo
Test on a phone,Alex,todo
";

const REDESIGN_NOTES: &str = "Ideas

Fewer menu items. Bigger photos. A search box that is always visible.
Dark mode should look intentional, not just inverted.
";

const GARDEN_PLAN: &str = "# Garden plan

## Spring

Sow sweet peas along the fence and plant out the tomatoes once the frost is gone.

## Summer

Water early, pick herbs often, add a bench by the roses.

## Autumn

Plant bulbs for next year. Collect seeds for the garden swap.
";

const PLANT_LIST: &str = "Plant,Where,Sun
Tomato,Greenhouse,Full
Sweet pea,Fence,Full
Rosemary,Path,Full
Fern,Shady corner,Shade
Mint,Pot by the door,Part
";

const LISBON: &str = "# Trip to Lisbon

Three days, no rush.

- Day 1: wander Alfama, ride tram 28, eat custard tarts.
- Day 2: day trip to Sintra, the palaces and the forest paths.
- Day 3: ferry across the river, long lunch, early flight.

Packing list is in the same folder.
";

const PACKING: &str = "Packing list

Passport, charger, comfy shoes, sunscreen, a small umbrella, a good book.
";

fn travel_plan() -> String {
    let mut out = String::from("Travel plan\n\n");
    let days = [
        (
            "Friday",
            "Arrive, drop the bags, find dinner near the hotel.",
        ),
        (
            "Saturday",
            "Morning market, museum after lunch, sunset on the hill.",
        ),
        (
            "Sunday",
            "Slow breakfast, short walk, train home in the evening.",
        ),
        (
            "Monday",
            "Take the day off. Read in the park and eat something good.",
        ),
        (
            "Tuesday",
            "Back to work, with a long list of photos to sort on Pocket NAS.",
        ),
    ];
    for (day, plan) in days {
        out.push_str(&format!(
            "{day}\n  {plan}\n  Tickets: booked. Backup plan: stay somewhere warm and eat well.\n  Budget: see the sheet in Documents.\n  Pack: a light bag, a charger and a reusable water bottle.\n\n"
        ));
    }
    out.push_str("Remember: check the budget sheet in Documents before booking anything else.\n");
    out
}

/// Everything the sample folder holds. Pure: the same bytes every time.
pub(crate) fn plan() -> Plan {
    let mut files: Vec<SampleFile> = Vec::new();
    let mut add = |rel: &str, bytes: Vec<u8>, age_days: u64| {
        files.push(SampleFile {
            rel: rel.to_string(),
            bytes,
            age_days,
        });
    };

    add("Welcome to Pocket NAS.md", text(WELCOME), 2);

    let ages = [40, 75, 120, 200, 15, 30, 410, 450, 6, 90, 20, 12];
    for ((rel, scene), age) in SCENES.iter().zip(ages) {
        add(rel, text(&svg(scene)), age);
    }
    // Deliberate exact duplicates, for Tidy up.
    let beach = svg(&SCENES[0].1);
    add("Photos/Holiday/Beach copy.svg", text(&beach), 39);
    add("Photos/Nature/Beach (1).svg", text(&beach), 38);

    add("Documents/Meeting notes.md", text(MEETING_NOTES), 3);
    add("Documents/Budget 2026.csv", text(BUDGET), 18);
    add("Documents/Reading list.md", text(READING_LIST), 55);
    add("Documents/Travel plan.txt", text(&travel_plan()), 150);
    add(
        "Documents/Old/Travel plan (copy).txt",
        text(&travel_plan()),
        151,
    );
    add(
        "Documents/Old/Notes from a while ago.txt",
        text(OLD_NOTES),
        720,
    );
    add("Documents/Old/Contacts.csv", text(CONTACTS), 540);
    add("Documents/Recipes/Lemon pasta.md", text(LEMON_PASTA), 60);
    add("Documents/Recipes/Pancakes.txt", text(PANCAKES), 310);

    add(
        "Projects/Website redesign/README.md",
        text(README_REDESIGN),
        8,
    );
    add("Projects/Website redesign/tasks.csv", text(TASKS), 11);
    add(
        "Projects/Website redesign/notes.txt",
        text(REDESIGN_NOTES),
        24,
    );
    add(
        "Projects/Garden plan/Garden plan.md",
        text(GARDEN_PLAN),
        100,
    );
    add("Projects/Garden plan/Plant list.csv", text(PLANT_LIST), 430);
    add("Projects/Trip to Lisbon/Itinerary.md", text(LISBON), 70);
    add(
        "Projects/Trip to Lisbon/Packing list.txt",
        text(PACKING),
        69,
    );

    // Junk, for Tidy up to find.
    add(
        ".DS_Store",
        b"\0\0\0\x01Bud1\0\0\x10\0\0\0\x08\0\0\0\x10".to_vec(),
        60,
    );
    add(
        "Documents/Thumbs.db",
        b"Thumbs sample, safe to delete\n".to_vec(),
        80,
    );
    add("Documents/untitled.txt", Vec::new(), 45);

    let mut dirs: Vec<String> = vec!["Projects/Empty folder".to_string()];
    for file in &files {
        let mut parts: Vec<&str> = file.rel.split('/').collect();
        parts.pop();
        for i in 1..=parts.len() {
            dirs.push(parts[..i].join("/"));
        }
    }
    dirs.sort();
    dirs.dedup();
    Plan { dirs, files }
}

// ---------------------------------------------------------------------------------------
// Writing
// ---------------------------------------------------------------------------------------

fn conflict_plain() -> ApiError {
    ApiError::conflict("sample folder is not a plain folder created by Pocket NAS")
}

/// Makes `path` exist as a real folder. A symlink, or a file, in its place is refused.
fn ensure_plain_dir(path: &Path) -> Result<(), ApiError> {
    match std::fs::symlink_metadata(path) {
        Ok(meta) if meta.is_dir() && !meta.file_type().is_symlink() => Ok(()),
        Ok(_) => Err(conflict_plain()),
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => match std::fs::create_dir(path) {
            Ok(()) => Ok(()),
            // Lost a race with ourselves or the owner: fine if it is now a real folder.
            Err(err) if err.kind() == std::io::ErrorKind::AlreadyExists => {
                ensure_plain_dir_exists(path)
            }
            Err(err) => Err(err.into()),
        },
        Err(err) => Err(err.into()),
    }
}

fn ensure_plain_dir_exists(path: &Path) -> Result<(), ApiError> {
    match std::fs::symlink_metadata(path) {
        Ok(meta) if meta.is_dir() && !meta.file_type().is_symlink() => Ok(()),
        _ => Err(conflict_plain()),
    }
}

/// Creates the (still empty) sample folder inside the data directory.
pub(crate) fn create_root(data_dir: &Path) -> Result<PathBuf, ApiError> {
    let dir = sample_dir(data_dir);
    ensure_plain_dir(&dir)?;
    Ok(dir)
}

/// Writes every sample file that is not there yet and returns how many it wrote.
/// Existing files are never touched, so this is safe to run again.
pub(crate) fn populate(dir: &Path) -> Result<usize, ApiError> {
    ensure_plain_dir(dir)?;
    let plan = plan();
    for rel in &plan.dirs {
        ensure_plain_dir(&dir.join(rel))?;
    }
    let now = SystemTime::now();
    let mut created = 0;
    for file in &plan.files {
        let path = dir.join(&file.rel);
        let opened = std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&path);
        let mut handle = match opened {
            Ok(handle) => handle,
            Err(err) if err.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(err) => return Err(err.into()),
        };
        handle.write_all(&file.bytes)?;
        let modified = now
            .checked_sub(Duration::from_secs(file.age_days * 86_400))
            .unwrap_or(now);
        handle.set_modified(modified)?;
        created += 1;
    }
    Ok(created)
}

// ---------------------------------------------------------------------------------------
// Removing
// ---------------------------------------------------------------------------------------

/// True when every folder on the way to `rel` (not the last segment) is a real folder.
fn parents_are_plain(root: &Path, rel: &str) -> bool {
    let mut current = root.to_path_buf();
    let parts: Vec<&str> = rel.split('/').collect();
    for part in &parts[..parts.len().saturating_sub(1)] {
        current.push(part);
        match std::fs::symlink_metadata(&current) {
            Ok(meta) if meta.is_dir() && !meta.file_type().is_symlink() => {}
            _ => return false,
        }
    }
    true
}

/// True when `path` is a regular file with exactly the bytes of `expected`.
fn is_untouched(path: &Path, expected: &SampleFile) -> bool {
    let Ok(meta) = std::fs::symlink_metadata(path) else {
        return false;
    };
    if !meta.is_file() || meta.len() != expected.bytes.len() as u64 {
        return false;
    }
    let Ok(on_disk) = std::fs::read(path) else {
        return false;
    };
    Sha256::digest(&on_disk) == Sha256::digest(&expected.bytes)
}

/// Deletes the generated files under a trashed item, never anything else.
/// `original` is where the item lived in the share. Returns true when `stored` is gone.
fn purge_trashed(stored: &Path, original: &str, plan: &Plan, removed: &mut usize) -> bool {
    let Ok(meta) = std::fs::symlink_metadata(stored) else {
        return true;
    };
    if meta.file_type().is_symlink() {
        return false;
    }
    if meta.is_file() {
        if plan
            .file(original)
            .is_some_and(|expected| is_untouched(stored, expected))
            && std::fs::remove_file(stored).is_ok()
        {
            *removed += 1;
            return true;
        }
        return false;
    }
    if meta.is_dir() {
        let Ok(entries) = std::fs::read_dir(stored) else {
            return false;
        };
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().into_owned();
            purge_trashed(
                &entry.path(),
                &paths::join_rel(original, &name),
                plan,
                removed,
            );
        }
        return std::fs::remove_dir(stored).is_ok();
    }
    false
}

#[derive(Debug, Serialize)]
pub(crate) struct RemoveOut {
    /// The "Sample files" share was taken off the list of shares.
    share_removed: bool,
    /// Generated files that were deleted.
    removed_files: usize,
    /// Generated files that were left because the owner changed them.
    kept_files: Vec<String>,
    /// The sample folder itself is gone. False when something of the owner's is still in it.
    folder_removed: bool,
}

/// Checks the sample folder is exactly `<data dir>/sample-files` and a real folder.
/// `Ok(false)` means there is no such folder at all.
fn check_root(data_dir: &Path, dir: &Path) -> Result<bool, ApiError> {
    let meta = match std::fs::symlink_metadata(dir) {
        Ok(meta) => meta,
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => return Ok(false),
        Err(err) => return Err(err.into()),
    };
    if !meta.is_dir() || meta.file_type().is_symlink() {
        return Err(conflict_plain());
    }
    let canonical = dunce::canonicalize(dir)?;
    let expected = dunce::canonicalize(data_dir)?.join(DIR_NAME);
    if !paths::same_path(&canonical, &expected) {
        return Err(conflict_plain());
    }
    Ok(true)
}

fn find_share(state: &AppState, dir: &Path) -> Result<Option<db::ShareRecord>, ApiError> {
    let canonical = dunce::canonicalize(dir).unwrap_or_else(|_| dir.to_path_buf());
    state.with_conn(|conn| {
        Ok(db::list_shares(conn)?.into_iter().find(|share| {
            let stored = Path::new(&share.path);
            paths::same_path(stored, &canonical) || paths::same_path(stored, dir)
        }))
    })
}

fn remove_blocking(state: &AppState) -> Result<RemoveOut, ApiError> {
    let _turn = lock();
    let dir = sample_dir(&state.data_dir);
    let exists = check_root(&state.data_dir, &dir)?;
    let share = find_share(state, &dir)?;
    if !exists && share.is_none() {
        return Err(ApiError::not_found("sample files are not installed"));
    }
    let plan = plan();
    let mut removed = 0usize;
    let mut kept = Vec::new();

    if exists {
        for file in &plan.files {
            let path = dir.join(&file.rel);
            if std::fs::symlink_metadata(&path).is_err() && parents_are_plain(&dir, &file.rel) {
                continue; // already gone
            }
            if parents_are_plain(&dir, &file.rel)
                && is_untouched(&path, file)
                && std::fs::remove_file(&path).is_ok()
            {
                removed += 1;
            } else {
                kept.push(file.rel.clone());
            }
        }
    }

    // Items the owner deleted from the sample share sit in its trash. Clear out the
    // generated ones the same careful way and forget their rows.
    if let Some(share) = &share {
        let rows: Vec<db::TrashRecord> = state.with_conn(|conn| {
            Ok(db::list_trash(conn)?
                .into_iter()
                .filter(|row| row.share_id == share.id)
                .collect())
        })?;
        let trash_dir = dir.join(paths::TRASH_DIR);
        let trash_is_plain = std::fs::symlink_metadata(&trash_dir)
            .map(|m| m.is_dir() && !m.file_type().is_symlink())
            .unwrap_or(false);
        if exists && trash_is_plain {
            for row in rows {
                let gone = purge_trashed(
                    &trash_dir.join(&row.id),
                    &row.original_path,
                    &plan,
                    &mut removed,
                );
                if gone {
                    state.with_conn(|conn| db::delete_trash(conn, &row.id).map(|_| ()))?;
                }
            }
            let _ = std::fs::remove_dir(&trash_dir);
        }
    }

    let share_removed = match &share {
        Some(share) => state.with_conn(|conn| db::delete_share(conn, share.id))?,
        None => false,
    };

    // Empty folders go, deepest first. `remove_dir` refuses a folder with anything in it.
    let mut folder_removed = !exists;
    if exists {
        for rel in plan.dirs.iter().rev() {
            if parents_are_plain(&dir, &format!("{rel}/x")) {
                let _ = std::fs::remove_dir(dir.join(rel));
            }
        }
        folder_removed = std::fs::remove_dir(&dir).is_ok();
    }

    Ok(RemoveOut {
        share_removed,
        removed_files: removed,
        kept_files: kept,
        folder_removed,
    })
}

// ---------------------------------------------------------------------------------------
// HTTP
// ---------------------------------------------------------------------------------------

#[derive(Debug, Serialize)]
pub(crate) struct StatusOut {
    installed: bool,
    share_id: Option<i64>,
    /// Whether the signed-in user may add or remove the sample files.
    can_manage: bool,
}

#[derive(Debug, Serialize)]
pub(crate) struct InstallOut {
    share: ShareOut,
    /// Files written by this call. Zero when the sample share was already there.
    created_files: usize,
    already_installed: bool,
}

/// `GET /api/v1/sample`
pub(crate) async fn status(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<StatusOut>, ApiError> {
    let user = auth::require(&state, &headers)?;
    let share = find_share(&state, &sample_dir(&state.data_dir))?;
    Ok(Json(StatusOut {
        installed: share.is_some(),
        share_id: share.map(|s| s.id),
        can_manage: sharing::require_admin(&state, user.id).is_ok(),
    }))
}

fn install_blocking(state: &AppState) -> Result<InstallOut, ApiError> {
    let _turn = lock();
    let dir = sample_dir(&state.data_dir);
    if let Some(share) = find_share(state, &dir)? {
        return Ok(InstallOut {
            share: files::share_out(&share),
            created_files: 0,
            already_installed: true,
        });
    }
    // The share is not there, so this is a fresh start or a retry: fill in what is missing.
    create_root(&state.data_dir)?;
    let created = populate(&dir)?;
    let name = paths::validate_share_name(SHARE_NAME)?;
    let path = paths::prepare_share_dir(&dir.to_string_lossy())?;
    files::duplicate_share(state, &path, None)?;
    let share = state.with_conn(|conn| {
        let id = db::insert_share(
            conn,
            &name,
            &path.to_string_lossy(),
            true,
            &db::now_rfc3339(),
        )?;
        db::get_share(conn, id)?.ok_or_else(ApiError::internal)
    })?;
    // So Search, Recent and Tidy up work straight away.
    if let Err(err) = index::scan_all(state) {
        tracing::warn!(
            error = err.message,
            "index scan after adding sample files failed"
        );
    }
    Ok(InstallOut {
        share: files::share_out(&share),
        created_files: created,
        already_installed: false,
    })
}

/// `POST /api/v1/sample` (admin)
pub(crate) async fn install(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<(StatusCode, Json<InstallOut>), ApiError> {
    let user = auth::require(&state, &headers)?;
    sharing::require_admin(&state, user.id)?;
    let worker = state.clone();
    let out = tokio::task::spawn_blocking(move || install_blocking(&worker))
        .await
        .map_err(|_| ApiError::internal())??;
    let status = if out.already_installed {
        StatusCode::OK
    } else {
        StatusCode::CREATED
    };
    Ok((status, Json(out)))
}

/// `DELETE /api/v1/sample` (admin)
pub(crate) async fn remove(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<RemoveOut>, ApiError> {
    let user = auth::require(&state, &headers)?;
    sharing::require_admin(&state, user.id)?;
    let worker = state.clone();
    let out = tokio::task::spawn_blocking(move || remove_blocking(&worker))
        .await
        .map_err(|_| ApiError::internal())??;
    Ok(Json(out))
}

/// First-run setup with `sample_files: true`: makes the empty sample folder and returns its
/// path, to be registered as a share by the setup transaction itself. Refuses once setup is done.
pub(crate) fn prepare_for_setup(state: &AppState) -> Result<String, ApiError> {
    if state.with_conn(|conn| db::user_count(conn))? > 0 {
        return Err(ApiError::forbidden("setup already completed"));
    }
    let dir = create_root(&state.data_dir)?;
    Ok(dir.to_string_lossy().into_owned())
}

/// After setup committed: fill the sample folder and index it, so Search works the moment
/// the first page loads. A failure here is logged, not fatal: "Add sample files" tops it up later.
pub(crate) async fn finish_setup(state: &AppState) {
    let worker = state.clone();
    let done = tokio::task::spawn_blocking(move || {
        let _turn = lock();
        if let Err(err) = populate(&sample_dir(&worker.data_dir)) {
            tracing::warn!(error = err.message, "could not write the sample files");
        }
        if let Err(err) = index::scan_all(&worker) {
            tracing::warn!(error = err.message, "index scan after setup failed");
        }
    })
    .await;
    if done.is_err() {
        tracing::warn!("sample file setup task failed");
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    fn state() -> (tempfile::TempDir, AppState) {
        let tmp = tempfile::tempdir().unwrap();
        let state = crate::new_state(tmp.path().to_path_buf());
        (tmp, state)
    }

    #[test]
    fn plan_paths_are_safe_unique_and_relative() {
        let plan = plan();
        let mut seen = HashSet::new();
        for file in &plan.files {
            assert!(seen.insert(file.rel.clone()), "duplicate path {}", file.rel);
            assert!(
                !file.rel.starts_with('/') && !file.rel.contains(".."),
                "{}",
                file.rel
            );
            assert!(
                !file.rel.contains('\\') && !file.rel.contains(':'),
                "{}",
                file.rel
            );
            assert!(!file.rel.split('/').any(|p| p.is_empty()), "{}", file.rel);
            assert!(!file.rel.starts_with(paths::TRASH_DIR), "{}", file.rel);
        }
        for dir in &plan.dirs {
            assert!(!dir.contains("..") && !dir.starts_with('/'), "{dir}");
        }
    }

    #[test]
    fn plan_is_small_and_has_what_tidy_up_needs() {
        let plan = plan();
        let total: usize = plan.files.iter().map(|f| f.bytes.len()).sum();
        assert!(total < 200 * 1024, "{total} bytes");
        let images = plan
            .files
            .iter()
            .filter(|f| f.rel.ends_with(".svg"))
            .count();
        assert!(images >= 12);
        for junk in [".DS_Store", "Documents/Thumbs.db"] {
            assert!(plan.file(junk).is_some(), "{junk}");
        }
        assert!(
            plan.files.iter().any(|f| f.bytes.is_empty()),
            "an empty file"
        );
        assert!(
            plan.dirs.iter().any(|d| d == "Projects/Empty folder"),
            "an empty folder"
        );
        assert!(plan
            .files
            .iter()
            .all(|f| !f.rel.starts_with("Projects/Empty folder/")));
        // Duplicate groups are big enough for the duplicate scan (it skips files under 1 KiB).
        let beach = plan.file("Photos/Holiday/Beach.svg").unwrap();
        assert!(beach.bytes.len() >= 1024);
        assert_eq!(
            plan.file("Photos/Holiday/Beach copy.svg").unwrap().bytes,
            beach.bytes
        );
        assert_eq!(
            plan.file("Photos/Nature/Beach (1).svg").unwrap().bytes,
            beach.bytes
        );
        let travel = plan.file("Documents/Travel plan.txt").unwrap();
        assert!(travel.bytes.len() >= 1024);
        assert_eq!(
            plan.file("Documents/Old/Travel plan (copy).txt")
                .unwrap()
                .bytes,
            travel.bytes
        );
        // Dates: all within about two years, most within the last year, some older.
        assert!(plan.files.iter().all(|f| f.age_days < 800));
        assert!(plan.files.iter().filter(|f| f.age_days < 365).count() > plan.files.len() / 2);
        assert!(plan.files.iter().any(|f| f.age_days > 365));
    }

    #[test]
    fn populate_writes_the_plan_with_varied_dates_and_never_overwrites() {
        let tmp = tempfile::tempdir().unwrap();
        let dir = tmp.path().join("sample-files");
        let first = populate(&dir).unwrap();
        assert_eq!(first, plan().files.len());
        assert!(dir.join("Projects/Empty folder").is_dir());
        assert_eq!(
            std::fs::read_dir(dir.join("Projects/Empty folder"))
                .unwrap()
                .count(),
            0
        );

        let newest = std::fs::metadata(dir.join("Welcome to Pocket NAS.md"))
            .unwrap()
            .modified()
            .unwrap();
        let oldest = std::fs::metadata(dir.join("Documents/Old/Notes from a while ago.txt"))
            .unwrap()
            .modified()
            .unwrap();
        assert!(newest.duration_since(oldest).unwrap() > Duration::from_secs(300 * 86_400));

        let edited = dir.join("Documents/Meeting notes.md");
        std::fs::write(&edited, "my own words").unwrap();
        assert_eq!(populate(&dir).unwrap(), 0, "second run writes nothing");
        assert_eq!(std::fs::read_to_string(&edited).unwrap(), "my own words");

        std::fs::remove_file(dir.join("Documents/Budget 2026.csv")).unwrap();
        assert_eq!(populate(&dir).unwrap(), 1, "a missing file is restored");
        assert_eq!(std::fs::read_to_string(&edited).unwrap(), "my own words");
    }

    #[test]
    fn install_registers_a_writable_share_once_and_indexes_it() {
        let (tmp, state) = state();
        let first = install_blocking(&state).unwrap();
        assert!(!first.already_installed);
        assert_eq!(first.created_files, plan().files.len());
        assert_eq!(first.share.name, SHARE_NAME);
        assert!(first.share.writable && first.share.online);
        let dir = dunce::canonicalize(tmp.path()).unwrap().join(DIR_NAME);
        assert_eq!(Path::new(&first.share.path), dir);

        let again = install_blocking(&state).unwrap();
        assert!(again.already_installed);
        assert_eq!(again.created_files, 0);
        assert_eq!(again.share.id, first.share.id);
        assert_eq!(state.with_conn(|c| db::list_shares(c)).unwrap().len(), 1);

        let status = index::status(&state).unwrap();
        assert!(
            status.files as usize >= plan().files.len() - 3,
            "indexed {}",
            status.files
        );
    }

    #[test]
    fn remove_deletes_only_what_it_generated() {
        let (tmp, state) = state();
        install_blocking(&state).unwrap();
        let dir = tmp.path().join(DIR_NAME);
        std::fs::write(
            dir.join("Documents/Meeting notes.md"),
            "edited by the owner",
        )
        .unwrap();
        std::fs::write(dir.join("Documents/My own file.txt"), "mine").unwrap();
        std::fs::write(dir.join("Photos/Holiday/Lake.svg"), "<svg/>").unwrap();

        let out = remove_blocking(&state).unwrap();
        assert!(out.share_removed);
        assert!(!out.folder_removed);
        let mut kept = out.kept_files.clone();
        kept.sort();
        assert_eq!(
            kept,
            ["Documents/Meeting notes.md", "Photos/Holiday/Lake.svg"]
        );
        assert_eq!(
            std::fs::read_to_string(dir.join("Documents/My own file.txt")).unwrap(),
            "mine"
        );
        assert_eq!(
            std::fs::read_to_string(dir.join("Documents/Meeting notes.md")).unwrap(),
            "edited by the owner"
        );
        assert!(!dir.join("Welcome to Pocket NAS.md").exists());
        assert!(
            !dir.join("Photos/Pets").exists(),
            "empty generated folders go"
        );
        assert!(state.with_conn(|c| db::list_shares(c)).unwrap().is_empty());
    }

    #[test]
    fn remove_a_pristine_install_leaves_nothing_behind() {
        let (tmp, state) = state();
        install_blocking(&state).unwrap();
        let out = remove_blocking(&state).unwrap();
        assert!(out.share_removed && out.folder_removed);
        assert_eq!(out.removed_files, plan().files.len());
        assert!(out.kept_files.is_empty());
        assert!(!tmp.path().join(DIR_NAME).exists());
        assert!(
            tmp.path().exists(),
            "the data folder itself is never removed"
        );
        assert_eq!(
            remove_blocking(&state).unwrap_err().status,
            StatusCode::NOT_FOUND
        );
    }

    #[test]
    fn remove_clears_generated_files_from_the_trash_and_keeps_the_owners() {
        let (tmp, state) = state();
        let share = install_blocking(&state).unwrap().share;
        let dir = tmp.path().join(DIR_NAME);
        let record = state
            .with_conn(|c| db::get_share(c, share.id))
            .unwrap()
            .unwrap();
        crate::trash::move_to_trash(&state, &record, ".DS_Store", &dir.join(".DS_Store")).unwrap();
        std::fs::write(dir.join("Documents/diary.txt"), "private").unwrap();
        crate::trash::move_to_trash(
            &state,
            &record,
            "Documents/diary.txt",
            &dir.join("Documents/diary.txt"),
        )
        .unwrap();

        let out = remove_blocking(&state).unwrap();
        assert!(
            !out.folder_removed,
            "the owner's trashed file keeps the folder"
        );
        let trash = dir.join(paths::TRASH_DIR);
        let left: Vec<_> = std::fs::read_dir(&trash).unwrap().flatten().collect();
        assert_eq!(left.len(), 1);
        assert_eq!(std::fs::read_to_string(left[0].path()).unwrap(), "private");
        assert_eq!(state.with_conn(|c| db::list_trash(c)).unwrap().len(), 1);
    }

    #[cfg(unix)]
    #[test]
    fn remove_refuses_a_sample_folder_that_is_a_symlink() {
        let (tmp, state) = state();
        let foreign = tempfile::tempdir().unwrap();
        // Looks exactly like the sample folder, but lives somewhere else.
        populate(foreign.path()).unwrap();
        std::os::unix::fs::symlink(foreign.path(), tmp.path().join(DIR_NAME)).unwrap();
        let before = std::fs::read_dir(foreign.path()).unwrap().count();

        let err = remove_blocking(&state).unwrap_err();
        assert_eq!(err.status, StatusCode::CONFLICT);
        assert_eq!(std::fs::read_dir(foreign.path()).unwrap().count(), before);
        assert!(foreign.path().join("Welcome to Pocket NAS.md").exists());
        // And installing there is refused too.
        assert_eq!(
            install_blocking(&state).unwrap_err().status,
            StatusCode::CONFLICT
        );
    }

    #[cfg(unix)]
    #[test]
    fn remove_never_follows_a_symlinked_subfolder() {
        let (tmp, state) = state();
        install_blocking(&state).unwrap();
        let dir = tmp.path().join(DIR_NAME);
        let foreign = tempfile::tempdir().unwrap();
        populate(foreign.path()).unwrap();
        std::fs::remove_dir_all(dir.join("Photos")).unwrap();
        std::os::unix::fs::symlink(foreign.path().join("Photos"), dir.join("Photos")).unwrap();

        let out = remove_blocking(&state).unwrap();
        assert!(!out.folder_removed);
        assert!(foreign.path().join("Photos/Holiday/Beach.svg").exists());
        assert!(foreign.path().join("Welcome to Pocket NAS.md").exists());
        assert!(std::fs::symlink_metadata(dir.join("Photos"))
            .unwrap()
            .file_type()
            .is_symlink());
    }

    #[test]
    fn a_share_elsewhere_is_never_touched() {
        let (tmp, state) = state();
        let other = tempfile::tempdir().unwrap();
        std::fs::write(other.path().join("Welcome to Pocket NAS.md"), WELCOME).unwrap();
        state
            .with_conn(|c| {
                db::insert_share(
                    c,
                    SHARE_NAME,
                    &other.path().to_string_lossy(),
                    true,
                    &db::now_rfc3339(),
                )
                .map(|_| ())
            })
            .unwrap();
        // The sample folder does not exist, and no share points at it: nothing to remove.
        assert_eq!(
            remove_blocking(&state).unwrap_err().status,
            StatusCode::NOT_FOUND
        );
        assert!(other.path().join("Welcome to Pocket NAS.md").exists());
        assert_eq!(state.with_conn(|c| db::list_shares(c)).unwrap().len(), 1);
        assert!(!tmp.path().join(DIR_NAME).exists());
    }
}
