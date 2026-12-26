//! `GET /api/v1/search` and the index status and rescan endpoints.

use axum::extract::{Query, State};
use axum::http::HeaderMap;
use axum::Json;
use rusqlite::types::Value as SqlValue;
use serde::Deserialize;
use serde_json::{json, Value};

use crate::error::{db_err, ApiError};
use crate::index::{self, IndexStatus};
use crate::{auth, AppState};

#[derive(Debug, Deserialize)]
pub struct SearchQuery {
    q: Option<String>,
    #[serde(rename = "type")]
    kind: Option<String>,
    share_id: Option<i64>,
    after: Option<String>,
    before: Option<String>,
    limit: Option<u32>,
    offset: Option<u32>,
    sort: Option<String>,
    min_size: Option<u64>,
}

/// Turns what a person typed into an FTS5 query of quoted prefix terms, or `None` when
/// nothing searchable is left. Only letters and digits survive, so no operator, quote or
/// column filter can reach the query engine.
pub(crate) fn fts_query(q: &str) -> Option<String> {
    let cleaned: String = q
        .chars()
        .map(|c| if c.is_alphanumeric() { c } else { ' ' })
        .collect();
    let terms: Vec<String> = cleaned
        .split_whitespace()
        .take(16)
        .map(|word| format!("\"{}\"*", word.chars().take(64).collect::<String>()))
        .collect();
    if terms.is_empty() {
        None
    } else {
        Some(terms.join(" "))
    }
}

pub(crate) const KINDS: &[&str] = &[
    "folder", "image", "video", "audio", "doc", "sheet", "archive", "code", "other",
];

/// `YYYY-MM-DD` as the start of that day in UTC, in the same format the index stores.
fn day_start(day: &str) -> Result<String, ApiError> {
    let date = chrono::NaiveDate::parse_from_str(day, "%Y-%m-%d")
        .map_err(|_| ApiError::bad("invalid date"))?;
    Ok(format!("{date}T00:00:00Z"))
}

pub(crate) struct Filters {
    pub(crate) kind: Option<String>,
    pub(crate) share_id: Option<i64>,
    /// Only these shares (the agent endpoint's per-token allowlist). `None` means all shares.
    pub(crate) shares: Option<Vec<i64>>,
    pub(crate) after: Option<String>,
    pub(crate) before: Option<String>,
    pub(crate) limit: i64,
    pub(crate) offset: i64,
    pub(crate) sort: Sort,
    pub(crate) min_size: Option<i64>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Sort {
    /// Relevance when there are words, newest first otherwise.
    Modified,
    Oldest,
    Size,
}

pub(crate) fn run_search(
    conn: &rusqlite::Connection,
    query: Option<&str>,
    f: &Filters,
) -> Result<Vec<Value>, ApiError> {
    let mut params: Vec<SqlValue> = Vec::new();
    let mut sql = if let Some(query) = query {
        params.push(SqlValue::Text(query.to_string()));
        "SELECT i.share_id, s.name, i.path, i.name, i.is_dir, i.size, i.modified_at, i.kind,
                CASE WHEN instr(snippet(file_fts, 1, char(2), char(3), '…', 12), char(2)) > 0
                     THEN snippet(file_fts, 1, char(2), char(3), '…', 12) END
         FROM file_fts JOIN file_index i ON i.id = file_fts.rowid JOIN shares s ON s.id = i.share_id
         WHERE file_fts MATCH ?"
            .to_string()
    } else {
        let mut base = "SELECT i.share_id, s.name, i.path, i.name, i.is_dir, i.size, i.modified_at, i.kind, NULL
                        FROM file_index i JOIN shares s ON s.id = i.share_id WHERE 1 = 1"
            .to_string();
        if f.kind.is_none() {
            base.push_str(" AND i.is_dir = 0");
        }
        base
    };
    if let Some(kind) = &f.kind {
        sql.push_str(" AND i.kind = ?");
        params.push(SqlValue::Text(kind.clone()));
    }
    if let Some(share) = f.share_id {
        sql.push_str(" AND i.share_id = ?");
        params.push(SqlValue::Integer(share));
    }
    if let Some(shares) = &f.shares {
        // Integers only, so there is nothing to escape; an empty list matches nothing.
        let list = shares
            .iter()
            .map(i64::to_string)
            .collect::<Vec<_>>()
            .join(",");
        sql.push_str(&format!(
            " AND i.share_id IN ({})",
            if list.is_empty() { "NULL" } else { &list }
        ));
    }
    if let Some(min) = f.min_size {
        sql.push_str(" AND i.size >= ?");
        params.push(SqlValue::Integer(min));
    }
    if let Some(after) = &f.after {
        sql.push_str(" AND i.modified_at >= ?");
        params.push(SqlValue::Text(after.clone()));
    }
    if let Some(before) = &f.before {
        sql.push_str(" AND i.modified_at < ?");
        params.push(SqlValue::Text(before.clone()));
    }
    sql.push_str(match (f.sort, query.is_some()) {
        (Sort::Oldest, _) => " ORDER BY i.modified_at ASC, i.id",
        (Sort::Size, _) => " ORDER BY i.size DESC, i.modified_at DESC, i.id",
        (Sort::Modified, true) => " ORDER BY bm25(file_fts, 10.0, 1.0), i.modified_at DESC, i.id",
        (Sort::Modified, false) => " ORDER BY i.modified_at DESC, i.id",
    });
    sql.push_str(" LIMIT ? OFFSET ?");
    params.push(SqlValue::Integer(f.limit + 1));
    params.push(SqlValue::Integer(f.offset));

    let mut stmt = conn.prepare(&sql).map_err(db_err)?;
    let rows = stmt
        .query_map(rusqlite::params_from_iter(params), |r| {
            Ok(json!({
                "share_id": r.get::<_, i64>(0)?,
                "share_name": r.get::<_, String>(1)?,
                "path": r.get::<_, String>(2)?,
                "name": r.get::<_, String>(3)?,
                "is_dir": r.get::<_, i64>(4)? != 0,
                "size": r.get::<_, i64>(5)?,
                "modified_at": r.get::<_, String>(6)?,
                "kind": r.get::<_, String>(7)?,
                "snippet": r.get::<_, Option<String>>(8)?,
            }))
        })
        .map_err(db_err)?
        .collect::<Result<Vec<_>, _>>()
        .map_err(db_err)?;
    Ok(rows)
}

pub async fn search(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(query): Query<SearchQuery>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let kind = match query.kind.as_deref() {
        None | Some("all") => None,
        Some(kind) if KINDS.contains(&kind) => Some(kind.to_string()),
        Some(_) => return Err(ApiError::bad("invalid type")),
    };
    let sort = match query.sort.as_deref() {
        None | Some("modified") => Sort::Modified,
        Some("oldest") => Sort::Oldest,
        Some("size") => Sort::Size,
        Some(_) => return Err(ApiError::bad("invalid sort")),
    };
    let filters = Filters {
        sort,
        min_size: query.min_size.map(|n| i64::try_from(n).unwrap_or(i64::MAX)),
        kind,
        share_id: query.share_id,
        shares: None,
        after: query.after.as_deref().map(day_start).transpose()?,
        before: query.before.as_deref().map(day_start).transpose()?,
        limit: i64::from(query.limit.unwrap_or(50).clamp(1, 200)),
        offset: i64::from(query.offset.unwrap_or(0)),
    };
    let expression = query.q.as_deref().and_then(fts_query);
    let mut results = state.with_conn(|conn| run_search(conn, expression.as_deref(), &filters))?;
    let has_more = results.len() as i64 > filters.limit;
    results.truncate(filters.limit as usize);
    Ok(Json(json!({ "results": results, "has_more": has_more })))
}

pub async fn index_status(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<IndexStatus>, ApiError> {
    auth::require(&state, &headers)?;
    Ok(Json(index::status(&state)?))
}

pub async fn rescan(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<IndexStatus>, ApiError> {
    auth::require(&state, &headers)?;
    let worker = state.clone();
    let status = tokio::task::spawn_blocking(move || index::scan_all(&worker))
        .await
        .map_err(|_| ApiError::internal())??;
    Ok(Json(status))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn words_become_quoted_prefix_terms() {
        assert_eq!(fts_query("tax 2023").as_deref(), Some("\"tax\"* \"2023\"*"));
        assert_eq!(fts_query("  Budget  ").as_deref(), Some("\"Budget\"*"));
    }

    #[test]
    fn nothing_searchable_is_none() {
        for q in ["", "  ", "\"\"\"", "*", "()", "😀", "-- ::"] {
            assert_eq!(fts_query(q), None, "{q:?}");
        }
    }

    #[test]
    fn punctuation_never_survives_outside_the_quotes() {
        let query = fts_query("it's a \"test\" NEAR(x) a-b OR").unwrap();
        for piece in query.split(' ') {
            assert!(piece.starts_with('"') && piece.ends_with("\"*"), "{piece}");
            let inner = &piece[1..piece.len() - 2];
            assert!(inner.chars().all(|c| c.is_alphanumeric()), "{piece}");
        }
        assert!(
            query.contains("\"it\"*")
                && query.contains("\"s\"*")
                && query.contains("\"a\"* \"b\"*")
        );
    }

    #[test]
    fn long_input_is_bounded() {
        let long = "a".repeat(5000);
        assert_eq!(
            fts_query(&long).unwrap(),
            format!("\"{}\"*", "a".repeat(64))
        );
        let many = (0..40)
            .map(|i| format!("w{i}"))
            .collect::<Vec<_>>()
            .join(" ");
        assert_eq!(fts_query(&many).unwrap().split(' ').count(), 16);
    }

    #[test]
    fn unicode_words_are_kept() {
        assert_eq!(
            fts_query("résumé 日本語").as_deref(),
            Some("\"résumé\"* \"日本語\"*")
        );
    }
}
