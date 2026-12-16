//! In-memory tracking of failed logins, per username and per client address.

use std::collections::HashMap;
use std::sync::Mutex;

pub const MAX_USER_FAILURES: u32 = 5;
pub const MAX_IP_FAILURES: u32 = 20;
pub const WINDOW_SECS: u64 = 900;
pub const LOCK_SECS: u64 = 900;
pub const MAX_KEYS: usize = 10_000;

#[derive(Default)]
struct Entry {
    failures: Vec<u64>,
    locked_until: u64,
}

impl Entry {
    fn prune(&mut self, now: u64) {
        self.failures.retain(|t| now.saturating_sub(*t) < WINDOW_SECS);
    }

    fn last_activity(&self) -> u64 {
        self.failures.iter().copied().max().unwrap_or(0).max(self.locked_until)
    }
}

#[derive(Default)]
struct Inner {
    users: HashMap<String, Entry>,
    ips: HashMap<String, Entry>,
}

pub struct LoginLimiter {
    inner: Mutex<Inner>,
}

impl Default for LoginLimiter {
    fn default() -> Self {
        Self::new()
    }
}

fn user_key(username: &str) -> String {
    username.trim().to_lowercase()
}

fn remaining(entry: Option<&Entry>, now: u64) -> Option<u64> {
    let until = entry?.locked_until;
    (until > now).then(|| (until - now).max(1))
}

fn record(map: &mut HashMap<String, Entry>, key: String, limit: u32, now: u64) {
    if !map.contains_key(&key) && map.len() >= MAX_KEYS {
        make_room(map, now);
        if map.len() >= MAX_KEYS {
            // Every slot holds a live lock or live failures. Keep them all: forgetting
            // one would let a flood of new names reset someone's counter.
            return;
        }
    }
    let entry = map.entry(key).or_default();
    entry.prune(now);
    entry.failures.push(now);
    if entry.failures.len() as u32 >= limit {
        entry.locked_until = now + LOCK_SECS;
        entry.failures.clear();
    }
}

/// Drop what no longer matters; if that is not enough, drop the least valuable
/// unlocked entry (fewest failures, then oldest). Locked entries are never dropped.
fn make_room(map: &mut HashMap<String, Entry>, now: u64) {
    map.retain(|_, e| {
        e.prune(now);
        e.locked_until > now || !e.failures.is_empty()
    });
    if map.len() < MAX_KEYS {
        return;
    }
    let victim = map
        .iter()
        .filter(|(_, e)| e.locked_until <= now)
        .min_by_key(|(_, e)| (e.failures.len(), e.last_activity()))
        .map(|(k, _)| k.clone());
    if let Some(victim) = victim {
        map.remove(&victim);
    }
}

impl LoginLimiter {
    pub fn new() -> Self {
        Self { inner: Mutex::new(Inner::default()) }
    }

    /// `Err(seconds)` when the username or the address is locked at `now` (unix seconds).
    pub fn check(&self, username: &str, ip: &str, now: u64) -> Result<(), u64> {
        let inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        let user = remaining(inner.users.get(&user_key(username)), now);
        let addr = remaining(inner.ips.get(ip), now);
        match (user, addr) {
            (None, None) => Ok(()),
            (a, b) => Err(a.unwrap_or(0).max(b.unwrap_or(0))),
        }
    }

    pub fn record_failure(&self, username: &str, ip: &str, now: u64) {
        let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        record(&mut inner.users, user_key(username), MAX_USER_FAILURES, now);
        record(&mut inner.ips, ip.to_string(), MAX_IP_FAILURES, now);
    }

    /// A good login clears the username's counter. The address keeps its history.
    pub fn record_success(&self, username: &str) {
        let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        inner.users.remove(&user_key(username));
    }

    #[cfg(test)]
    fn key_count(&self) -> usize {
        self.inner.lock().unwrap().users.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const T0: u64 = 1_000;

    fn fail_n(l: &LoginLimiter, user: &str, ip: &str, n: u32, now: u64) {
        for _ in 0..n {
            l.record_failure(user, ip, now);
        }
    }

    #[test]
    fn four_failures_do_not_lock() {
        let l = LoginLimiter::new();
        fail_n(&l, "ada", "1.1.1.1", 4, T0);
        assert_eq!(l.check("ada", "1.1.1.1", T0), Ok(()));
    }

    #[test]
    fn fifth_failure_locks_with_full_retry_after() {
        let l = LoginLimiter::new();
        fail_n(&l, "ada", "1.1.1.1", 5, T0);
        assert_eq!(l.check("ada", "1.1.1.1", T0), Err(900));
    }

    #[test]
    fn retry_after_counts_down() {
        let l = LoginLimiter::new();
        fail_n(&l, "ada", "1.1.1.1", 5, T0);
        assert_eq!(l.check("ada", "1.1.1.1", T0 + 300), Err(600));
    }

    #[test]
    fn lock_expires() {
        let l = LoginLimiter::new();
        fail_n(&l, "ada", "1.1.1.1", 5, T0);
        assert_eq!(l.check("ada", "1.1.1.1", T0 + 900), Ok(()));
    }

    #[test]
    fn other_username_unaffected() {
        let l = LoginLimiter::new();
        fail_n(&l, "ada", "1.1.1.1", 5, T0);
        assert_eq!(l.check("bob", "2.2.2.2", T0), Ok(()));
    }

    #[test]
    fn usernames_are_case_and_space_insensitive() {
        let l = LoginLimiter::new();
        fail_n(&l, " Ada ", "1.1.1.1", 3, T0);
        fail_n(&l, "ada", "1.1.1.1", 2, T0);
        assert!(l.check("ADA", "9.9.9.9", T0).is_err());
    }

    #[test]
    fn ip_cap_applies_across_usernames() {
        let l = LoginLimiter::new();
        for i in 0..20 {
            l.record_failure(&format!("user{i}"), "5.5.5.5", T0);
        }
        assert!(l.check("brand-new", "5.5.5.5", T0).is_err());
        assert_eq!(l.check("brand-new", "6.6.6.6", T0), Ok(()));
    }

    #[test]
    fn success_clears_username_but_not_ip() {
        let l = LoginLimiter::new();
        fail_n(&l, "ada", "1.1.1.1", 4, T0);
        l.record_success("ada");
        fail_n(&l, "ada", "1.1.1.1", 4, T0);
        assert_eq!(l.check("ada", "1.1.1.1", T0), Ok(()));
        // 8 failures from that ip are still on record: 12 more reach the cap of 20.
        fail_n(&l, "other", "1.1.1.1", 12, T0);
        assert!(l.check("fresh", "1.1.1.1", T0).is_err());
    }

    #[test]
    fn old_failures_leave_the_window() {
        let l = LoginLimiter::new();
        fail_n(&l, "ada", "1.1.1.1", 4, T0);
        l.record_failure("ada", "1.1.1.1", T0 + 901);
        assert_eq!(l.check("ada", "1.1.1.1", T0 + 901), Ok(()));
    }

    #[test]
    fn lock_runs_from_the_failure_that_triggered_it() {
        let l = LoginLimiter::new();
        for i in 0..5u64 {
            l.record_failure("ada", "1.1.1.1", T0 + i * 100);
        }
        // fifth failure at T0 + 400; the lock lasts until T0 + 1300 even though the first failure aged out.
        assert_eq!(l.check("ada", "1.1.1.1", T0 + 950), Err(350));
    }

    #[test]
    fn a_flood_of_new_usernames_cannot_reset_a_counter() {
        let l = LoginLimiter::new();
        fail_n(&l, "ada", "1.1.1.1", 4, T0);
        for i in 0..(MAX_KEYS as u64 + 50) {
            l.record_failure(&format!("flood{i}"), &format!("ip{i}"), T0 + 1 + i % 500);
        }
        l.record_failure("ada", "1.1.1.1", T0 + 600);
        assert!(l.check("ada", "1.1.1.1", T0 + 600).is_err(), "ada's fifth failure must still lock");
    }

    #[test]
    fn a_flood_of_new_usernames_cannot_unlock_a_locked_one() {
        let l = LoginLimiter::new();
        fail_n(&l, "ada", "1.1.1.1", 5, T0);
        for i in 0..(MAX_KEYS as u64 + 50) {
            l.record_failure(&format!("flood{i}"), &format!("ip{i}"), T0 + 1 + i % 500);
        }
        assert!(l.check("ada", "1.1.1.1", T0 + 600).is_err());
    }

    #[test]
    fn expired_entries_make_room_before_anything_live_is_dropped() {
        let l = LoginLimiter::new();
        for i in 0..MAX_KEYS as u64 {
            l.record_failure(&format!("old{i}"), &format!("oldip{i}"), T0);
        }
        fail_n(&l, "ada", "1.1.1.1", 4, T0 + 2_000);
        l.record_failure("ada", "1.1.1.1", T0 + 2_001);
        assert!(l.check("ada", "1.1.1.1", T0 + 2_001).is_err());
        assert!(l.key_count() <= MAX_KEYS);
    }

    #[test]
    fn map_is_capped() {
        let l = LoginLimiter::new();
        for i in 0..(MAX_KEYS as u64 + 1) {
            l.record_failure(&format!("user{i}"), &format!("ip{i}"), T0 + i);
        }
        assert!(l.key_count() <= MAX_KEYS);
    }
}
