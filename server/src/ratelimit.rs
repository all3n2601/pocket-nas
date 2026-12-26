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
        self.failures
            .retain(|t| now.saturating_sub(*t) < WINDOW_SECS);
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
    username.trim().to_lowercase().chars().take(128).collect()
}

fn remaining(entry: Option<&Entry>, now: u64) -> Option<u64> {
    let until = entry?.locked_until;
    (until > now).then(|| (until - now).max(1))
}

fn record(map: &mut HashMap<String, Entry>, key: String, limit: u32, now: u64) {
    if !map.contains_key(&key) && map.len() >= MAX_KEYS {
        make_room(map, now, false);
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

/// Forget entries whose failures have aged out and whose lock has ended. For usernames live
/// entries are never dropped to make room: forgetting one would let a flood of new names reset it.
fn make_room(map: &mut HashMap<String, Entry>, now: u64, evict: bool) {
    map.retain(|_, e| {
        e.prune(now);
        e.locked_until > now || !e.failures.is_empty()
    });
    if !evict || map.len() < MAX_KEYS {
        return;
    }
    // Addresses only: forgetting an unlocked one costs an attacker nothing worth having, and
    // refusing newcomers here would let a flood of addresses lock the owner out. Locked entries stay.
    let victim = map
        .iter()
        .filter(|(_, e)| e.locked_until <= now)
        .min_by_key(|(_, e)| {
            (
                e.failures.len(),
                e.failures.iter().copied().max().unwrap_or(0),
            )
        })
        .map(|(k, _)| k.clone());
    if let Some(victim) = victim {
        map.remove(&victim);
    }
}

impl LoginLimiter {
    pub fn new() -> Self {
        Self {
            inner: Mutex::new(Inner::default()),
        }
    }

    /// Checks the lock and counts this attempt in one step, before any password is
    /// verified, so parallel guesses cannot all slip in ahead of the lock. A good login
    /// hands its count back with [`finish_success`]. `Err(seconds)` means refuse.
    pub fn begin_attempt(&self, username: &str, ip: &str, now: u64) -> Result<(), u64> {
        let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        let user = user_key(username);
        let Inner { users, ips } = &mut *inner;
        for (map, key, evict) in [(&mut *users, user.as_str(), false), (&mut *ips, ip, true)] {
            if let Some(seconds) = remaining(map.get(key), now) {
                return Err(seconds);
            }
            if !map.contains_key(key) && map.len() >= MAX_KEYS {
                make_room(map, now, evict);
                if map.len() >= MAX_KEYS {
                    // Every slot is held by live failures or a live lock. Refuse newcomers
                    // rather than forget anyone's count; room returns as entries expire.
                    return Err(60);
                }
            }
        }
        record(users, user, MAX_USER_FAILURES, now);
        record(ips, ip.to_string(), MAX_IP_FAILURES, now);
        Ok(())
    }

    /// A good login clears the username's counter and gives its own attempt back to the
    /// address. Earlier failures from that address stay on record.
    pub fn finish_success(&self, username: &str, ip: &str) {
        let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        inner.users.remove(&user_key(username));
        if let Some(entry) = inner.ips.get_mut(ip) {
            entry.failures.pop();
        }
    }

    #[cfg(test)]
    fn check(&self, username: &str, ip: &str, now: u64) -> Result<(), u64> {
        let inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        let user = remaining(inner.users.get(&user_key(username)), now);
        let addr = remaining(inner.ips.get(ip), now);
        match (user, addr) {
            (None, None) => Ok(()),
            (a, b) => Err(a.unwrap_or(0).max(b.unwrap_or(0))),
        }
    }

    #[cfg(test)]
    fn record_failure(&self, username: &str, ip: &str, now: u64) {
        let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        record(&mut inner.users, user_key(username), MAX_USER_FAILURES, now);
        record(&mut inner.ips, ip.to_string(), MAX_IP_FAILURES, now);
    }

    #[cfg(test)]
    fn record_success(&self, username: &str) {
        let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        inner.users.remove(&user_key(username));
    }

    #[cfg(test)]
    fn key_count(&self) -> usize {
        self.inner.lock().unwrap().users.len()
    }

    #[cfg(test)]
    fn longest_key(&self) -> usize {
        self.inner
            .lock()
            .unwrap()
            .users
            .keys()
            .map(|k| k.chars().count())
            .max()
            .unwrap_or(0)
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
        assert!(
            l.check("ada", "1.1.1.1", T0 + 600).is_err(),
            "ada's fifth failure must still lock"
        );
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
    fn attempts_are_counted_before_the_password_is_checked() {
        let l = LoginLimiter::new();
        let allowed = (0..50)
            .filter(|_| l.begin_attempt("ada", "1.1.1.1", T0).is_ok())
            .count();
        assert_eq!(allowed, 5, "parallel guesses must not outrun the lock");
    }

    #[test]
    fn a_good_login_gives_its_reservation_back_to_the_ip() {
        let l = LoginLimiter::new();
        for i in 0..10 {
            l.begin_attempt(&format!("other{i}"), "7.7.7.7", T0)
                .unwrap();
        }
        l.begin_attempt("ada", "7.7.7.7", T0).unwrap();
        l.finish_success("ada", "7.7.7.7");
        let allowed = (0..30)
            .filter(|i| l.begin_attempt(&format!("later{i}"), "7.7.7.7", T0).is_ok())
            .count();
        assert_eq!(allowed, 10);
        assert!(
            l.begin_attempt("ada", "9.9.9.9", T0).is_ok(),
            "ada herself is not locked"
        );
    }

    #[test]
    fn a_full_map_refuses_new_names_but_not_known_ones() {
        let l = LoginLimiter::new();
        for i in 0..MAX_KEYS as u64 {
            l.begin_attempt(&format!("user{i}"), &format!("ip{i}"), T0)
                .unwrap();
        }
        assert!(l.begin_attempt("newcomer", "fresh-ip", T0).is_err());
        assert!(
            l.begin_attempt("user0", "ip0", T0).is_ok(),
            "a name and address already tracked keep working"
        );
        assert!(
            l.begin_attempt("newcomer", "fresh-ip", T0 + 901).is_ok(),
            "room returns as entries expire"
        );
    }

    #[test]
    fn a_full_address_map_still_admits_new_addresses() {
        let l = LoginLimiter::new();
        for i in 0..MAX_KEYS as u64 {
            l.begin_attempt(&format!("user{i}"), &format!("ip{i}"), T0)
                .unwrap();
        }
        // user0 is already tracked, the address is not: forgetting some other address is harmless.
        assert!(l.begin_attempt("user0", "fresh-ip", T0).is_ok());
    }

    #[test]
    fn a_locked_address_is_never_forgotten_to_make_room() {
        let l = LoginLimiter::new();
        for i in 0..MAX_IP_FAILURES {
            l.begin_attempt(&format!("user{i}"), "bad-ip", T0).unwrap();
        }
        assert!(
            l.begin_attempt("user0", "bad-ip", T0).is_err(),
            "bad-ip is locked"
        );
        for i in 0..(MAX_KEYS as u64 + 5) {
            let _ = l.begin_attempt("user0", &format!("ip{i}"), T0 + 1);
        }
        assert!(
            l.begin_attempt("another", "bad-ip", T0 + 2).is_err(),
            "the lock must survive a flood of new addresses"
        );
    }

    #[test]
    fn huge_usernames_do_not_make_huge_keys() {
        let l = LoginLimiter::new();
        let huge = "A".repeat(1_000_000);
        for _ in 0..6 {
            let _ = l.begin_attempt(&huge, "1.1.1.1", T0);
        }
        assert!(l.begin_attempt(&huge, "2.2.2.2", T0).is_err());
        assert!(l.longest_key() <= 128);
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
