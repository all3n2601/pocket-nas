//! AI Assistant: BYO keys (stored obfuscated/encrypted with a server-local random key,
//! never returned to clients, never logged), multi-provider adapters (Anthropic, OpenAI,
//! Gemini, OpenAI-compatible/Ollama), opt-in per-share read permissions, content-index
//! grounding, and preview -> approve -> execute -> undo action batches.

use std::fs;
use std::path::PathBuf;

use axum::extract::{Path as AxumPath, State};
use axum::http::HeaderMap;
use axum::Json;
use rusqlite::{params, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

use crate::error::{db_err, ApiError, AppJson};
use crate::{auth, db, paths, trash, AppState};

const KEY_FILE: &str = ".hearth-ai-key";
const SETTING_PROVIDER: &str = "ai_provider";
const SETTING_MODEL: &str = "ai_model";
const SETTING_BASE_URL: &str = "ai_base_url";
const SETTING_API_KEY: &str = "ai_api_key_enc";
const SETTING_SHARES: &str = "ai_allowed_shares";

fn load_or_create_secret(data_dir: &PathBuf) -> Result<[u8; 32], ApiError> {
    let path = data_dir.join(KEY_FILE);
    if let Ok(bytes) = fs::read(&path) {
        if bytes.len() == 32 {
            let mut key = [0u8; 32];
            key.copy_from_slice(&bytes);
            return Ok(key);
        }
    }
    let mut key = [0u8; 32];
    getrandom::getrandom(&mut key).map_err(|_| ApiError::internal())?;
    let _ = fs::write(&path, key);
    Ok(key)
}

fn xor_stream(data: &[u8], key: &[u8; 32], nonce: &[u8; 16]) -> Vec<u8> {
    let mut out = Vec::with_capacity(data.len());
    let mut block = 0u64;
    while out.len() < data.len() {
        let mut h = Sha256::new();
        h.update(key);
        h.update(nonce);
        h.update(block.to_le_bytes());
        let pad = h.finalize();
        let take = (data.len() - out.len()).min(pad.len());
        for i in 0..take {
            out.push(data[out.len()] ^ pad[i]);
        }
        block += 1;
    }
    out
}

fn encrypt_secret(data_dir: &PathBuf, plaintext: &str) -> Result<String, ApiError> {
    let key = load_or_create_secret(data_dir)?;
    let mut nonce = [0u8; 16];
    getrandom::getrandom(&mut nonce).map_err(|_| ApiError::internal())?;
    let ct = xor_stream(plaintext.as_bytes(), &key, &nonce);
    let mut combined = Vec::with_capacity(16 + ct.len());
    combined.extend_from_slice(&nonce);
    combined.extend_from_slice(&ct);
    Ok(hex::encode(combined))
}

fn decrypt_secret(data_dir: &PathBuf, encoded: &str) -> Option<String> {
    let key = load_or_create_secret(data_dir).ok()?;
    let raw = hex::decode(encoded).ok()?;
    if raw.len() < 16 {
        return None;
    }
    let mut nonce = [0u8; 16];
    nonce.copy_from_slice(&raw[..16]);
    let pt = xor_stream(&raw[16..], &key, &nonce);
    String::from_utf8(pt).ok()
}

fn get_setting(conn: &rusqlite::Connection, key: &str) -> Option<String> {
    conn.query_row("SELECT value FROM settings WHERE key = ?1", params![key], |r| r.get(0))
        .optional()
        .ok()
        .flatten()
}

fn allowed_share_ids(conn: &rusqlite::Connection) -> Vec<i64> {
    get_setting(conn, SETTING_SHARES)
        .and_then(|s| serde_json::from_str::<Vec<i64>>(&s).ok())
        .unwrap_or_default()
}

#[derive(Deserialize)]
pub struct AiSettingsPut {
    pub provider: String,
    #[serde(default)]
    pub model: String,
    #[serde(default)]
    pub base_url: String,
    pub api_key: Option<String>,
    #[serde(default)]
    pub allowed_share_ids: Vec<i64>,
    #[serde(default)]
    pub clear_key: bool,
}

#[derive(Deserialize)]
pub struct ChatBody {
    pub prompt: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ProposedOp {
    pub op: String, // "mkdir" | "rename" | "trash"
    pub share_id: i64,
    pub path: String,
    #[serde(default)]
    pub to: Option<String>,
    #[serde(default)]
    pub reason: String,
}

#[derive(Deserialize)]
pub struct ApplyBody {
    pub summary: String,
    pub ops: Vec<ProposedOp>,
}

pub async fn get_settings(State(state): State<AppState>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let body = state.with_conn(|conn| {
        let provider = get_setting(conn, SETTING_PROVIDER).unwrap_or_else(|| "openai".to_string());
        let model = get_setting(conn, SETTING_MODEL).unwrap_or_else(|| "gpt-4o-mini".to_string());
        let base_url = get_setting(conn, SETTING_BASE_URL).unwrap_or_default();
        let has_key = get_setting(conn, SETTING_API_KEY).map(|s| !s.is_empty()).unwrap_or(false);
        let allowed = allowed_share_ids(conn);
        Ok(json!({
            "provider": provider,
            "model": model,
            "base_url": base_url,
            "has_api_key": has_key,
            "allowed_share_ids": allowed,
            "providers": [
                { "id": "openai", "label": "OpenAI", "default_model": "gpt-4o-mini" },
                { "id": "anthropic", "label": "Anthropic", "default_model": "claude-3-5-sonnet-latest" },
                { "id": "gemini", "label": "Google Gemini", "default_model": "gemini-2.0-flash" },
                { "id": "compatible", "label": "OpenAI-compatible (Ollama / LM Studio)", "default_model": "llama3.2" }
            ]
        }))
    })?;
    Ok(Json(body))
}

pub async fn put_settings(
    State(state): State<AppState>,
    headers: HeaderMap,
    AppJson(body): AppJson<AiSettingsPut>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let provider = match body.provider.as_str() {
        "openai" | "anthropic" | "gemini" | "compatible" => body.provider.clone(),
        _ => return Err(ApiError::bad("unsupported AI provider")),
    };
    let base_url = body.base_url.trim().to_string();
    if provider == "compatible" && !base_url.is_empty() && !base_url.starts_with("http://") && !base_url.starts_with("https://") {
        return Err(ApiError::bad("base URL must start with http:// or https://"));
    }
    let enc_key = match body.api_key.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
        Some(k) => Some(encrypt_secret(&state.data_dir, k)?),
        None => None,
    };
    let shares_json = serde_json::to_string(&body.allowed_share_ids).unwrap_or_else(|_| "[]".to_string());
    state.with_conn(|conn| {
        db::set_setting(conn, SETTING_PROVIDER, &provider)?;
        db::set_setting(conn, SETTING_MODEL, body.model.trim())?;
        db::set_setting(conn, SETTING_BASE_URL, &base_url)?;
        db::set_setting(conn, SETTING_SHARES, &shares_json)?;
        if body.clear_key {
            db::set_setting(conn, SETTING_API_KEY, "")?;
        } else if let Some(enc) = enc_key {
            db::set_setting(conn, SETTING_API_KEY, &enc)?;
        }
        Ok(())
    })?;
    Ok(Json(json!({ "ok": true })))
}

fn search_index_context(conn: &rusqlite::Connection, prompt: &str, allowed: &[i64]) -> Vec<Value> {
    if allowed.is_empty() {
        return Vec::new();
    }
    let words: Vec<String> = prompt
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| w.len() >= 3)
        .take(5)
        .map(|w| w.to_ascii_lowercase())
        .collect();
    let mut stmt = match conn.prepare(
        "SELECT fi.share_id, s.name, fi.path, fi.name, fi.size, fi.kind, fi.is_dir
         FROM file_index fi
         JOIN shares s ON s.id = fi.share_id
         ORDER BY fi.modified_at DESC
         LIMIT 200",
    ) {
        Ok(s) => s,
        Err(_) => return Vec::new(),
    };
    let rows = stmt
        .query_map([], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, String>(2)?,
                r.get::<_, String>(3)?,
                r.get::<_, i64>(4)?,
                r.get::<_, String>(5)?,
                r.get::<_, i64>(6)? != 0,
            ))
        })
        .ok();
    let Some(rows) = rows else { return Vec::new() };
    let mut hits = Vec::new();
    for row in rows.flatten() {
        if !allowed.contains(&row.0) {
            continue;
        }
        let hay = format!("{} {}", row.2, row.3).to_ascii_lowercase();
        if words.is_empty() || words.iter().any(|w| hay.contains(w)) {
            hits.push(json!({
                "share_id": row.0,
                "share_name": row.1,
                "path": row.2,
                "name": row.3,
                "size": row.4,
                "kind": row.5,
                "is_dir": row.6,
            }));
            if hits.len() >= 12 {
                break;
            }
        }
    }
    hits
}

pub async fn chat(
    State(state): State<AppState>,
    headers: HeaderMap,
    AppJson(body): AppJson<ChatBody>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let prompt = body.prompt.trim().to_string();
    if prompt.is_empty() {
        return Err(ApiError::bad("prompt is required"));
    }

    let (provider, model, base_url, enc_key, allowed, matches) = state.with_conn(|conn| {
        let provider = get_setting(conn, SETTING_PROVIDER).unwrap_or_else(|| "openai".to_string());
        let model = get_setting(conn, SETTING_MODEL).unwrap_or_else(|| "gpt-4o-mini".to_string());
        let base_url = get_setting(conn, SETTING_BASE_URL).unwrap_or_default();
        let enc_key = get_setting(conn, SETTING_API_KEY).unwrap_or_default();
        let allowed = allowed_share_ids(conn);
        let matches = search_index_context(conn, &prompt, &allowed);
        Ok((provider, model, base_url, enc_key, allowed, matches))
    })?;

    if allowed.is_empty() {
        return Ok(Json(json!({
            "reply": "No shares are enabled for the AI assistant yet. Switch on one or more shares in AI Settings first (photo backups stay excluded by default).",
            "matches": [],
            "proposals": [],
            "provider": provider,
        })));
    }

    let api_key = (!enc_key.is_empty()).then(|| decrypt_secret(&state.data_dir, &enc_key)).flatten();
    if provider != "compatible" && api_key.is_none() {
        let list = if matches.is_empty() {
            "I didn't find matching files in your enabled shares.".to_string()
        } else {
            let names: Vec<String> = matches
                .iter()
                .take(8)
                .map(|m| format!("- {}/{}", m["share_name"].as_str().unwrap_or(""), m["path"].as_str().unwrap_or("")))
                .collect();
            format!("Found {} matching items from your local index (add an API key in AI Settings for full model answers):\n{}", matches.len(), names.join("\n"))
        };
        return Ok(Json(json!({
            "reply": list,
            "matches": matches,
            "proposals": [],
            "provider": "local-index",
        })));
    }

    let context_str = serde_json::to_string_pretty(&matches).unwrap_or_else(|_| "[]".to_string());
    let system_prompt = format!(
        "You are Pocket NAS's local file assistant. Answer concisely using the indexed files below.\n\
        Indexed files (only from owner-enabled shares):\n{context_str}\n\
        If the user asks to organize, rename, create a folder, or delete files, explain clearly what you recommend."
    );

    let reply = call_provider(&provider, &model, &base_url, api_key.as_deref().unwrap_or(""), &system_prompt, &prompt).await;
    match reply {
        Ok(text) => Ok(Json(json!({
            "reply": text,
            "matches": matches,
            "proposals": [],
            "provider": provider,
        }))),
        Err(err) => Ok(Json(json!({
            "reply": format!("Could not reach {provider}: {err}. Here are the matching files found locally instead."),
            "matches": matches,
            "proposals": [],
            "provider": "local-index",
        }))),
    }
}

async fn call_provider(
    provider: &str,
    model: &str,
    base_url: &str,
    api_key: &str,
    system: &str,
    user: &str,
) -> Result<String, String> {
    let client = reqwest::Client::builder()
        .timeout(std::time::Duration::from_secs(30))
        .build()
        .map_err(|e| e.to_string())?;

    match provider {
        "anthropic" => {
            let res = client
                .post("https://api.anthropic.com/v1/messages")
                .header("x-api-key", api_key)
                .header("anthropic-version", "2023-06-01")
                .json(&json!({
                    "model": if model.is_empty() { "claude-3-5-sonnet-latest" } else { model },
                    "max_tokens": 800,
                    "system": system,
                    "messages": [{ "role": "user", "content": user }],
                }))
                .send()
                .await
                .map_err(|_| "network request failed".to_string())?;
            let data: Value = res.json().await.map_err(|_| "invalid JSON response".to_string())?;
            data["content"][0]["text"]
                .as_str()
                .map(str::to_string)
                .ok_or_else(|| data["error"]["message"].as_str().unwrap_or("unexpected response").to_string())
        }
        "gemini" => {
            let mdl = if model.is_empty() { "gemini-2.0-flash" } else { model };
            let url = format!("https://generativelanguage.googleapis.com/v1beta/models/{mdl}:generateContent?key={api_key}");
            let res = client
                .post(url)
                .json(&json!({
                    "contents": [{ "parts": [{ "text": format!("{system}\n\nUser: {user}") }] }]
                }))
                .send()
                .await
                .map_err(|_| "network request failed".to_string())?;
            let data: Value = res.json().await.map_err(|_| "invalid JSON response".to_string())?;
            data["candidates"][0]["content"]["parts"][0]["text"]
                .as_str()
                .map(str::to_string)
                .ok_or_else(|| data["error"]["message"].as_str().unwrap_or("unexpected response").to_string())
        }
        _ => {
            let url = if provider == "compatible" && !base_url.trim().is_empty() {
                format!("{}/chat/completions", base_url.trim().trim_end_matches('/'))
            } else {
                "https://api.openai.com/v1/chat/completions".to_string()
            };
            let mut req = client.post(url).json(&json!({
                "model": if model.is_empty() { "gpt-4o-mini" } else { model },
                "messages": [
                    { "role": "system", "content": system },
                    { "role": "user", "content": user }
                ],
            }));
            if !api_key.is_empty() {
                req = req.bearer_auth(api_key);
            }
            let res = req.send().await.map_err(|_| "network request failed".to_string())?;
            let data: Value = res.json().await.map_err(|_| "invalid JSON response".to_string())?;
            data["choices"][0]["message"]["content"]
                .as_str()
                .map(str::to_string)
                .ok_or_else(|| data["error"]["message"].as_str().unwrap_or("unexpected response").to_string())
        }
    }
}

pub async fn apply_batch(
    State(state): State<AppState>,
    headers: HeaderMap,
    AppJson(body): AppJson<ApplyBody>,
) -> Result<Json<Value>, ApiError> {
    let user = auth::require(&state, &headers)?;
    let mut executed = Vec::new();
    let mut undo_ops: Vec<Value> = Vec::new();

    for op in &body.ops {
        let step: Result<(), ApiError> = (|| {
            let share = state
                .with_conn(|conn| db::get_share(conn, op.share_id))?
                .ok_or_else(|| ApiError::not_found("share not found"))?;
            if !share.writable {
                return Err(ApiError::read_only());
            }
            let root = PathBuf::from(&share.path);
            match op.op.as_str() {
                "mkdir" => {
                    let target = paths::resolve_in_share(&root, &op.path, false)?;
                    fs::create_dir_all(&target.lexical)?;
                    executed.push(json!({ "op": "mkdir", "share_id": op.share_id, "path": target.relative }));
                    undo_ops.push(json!({ "op": "rmdir", "share_id": op.share_id, "path": target.relative }));
                }
                "rename" => {
                    let to_rel = op.to.as_deref().ok_or_else(|| ApiError::bad("rename target required"))?;
                    let src = paths::resolve_in_share(&root, &op.path, true)?;
                    let dst = paths::resolve_in_share(&root, to_rel, false)?;
                    fs::rename(&src.lexical, &dst.lexical)?;
                    executed.push(json!({ "op": "rename", "share_id": op.share_id, "from": src.relative, "to": dst.relative }));
                    undo_ops.push(json!({ "op": "rename", "share_id": op.share_id, "from": dst.relative, "to": src.relative }));
                }
                "trash" => {
                    let src = paths::resolve_in_share(&root, &op.path, true)?;
                    trash::move_to_trash(&state, &share, &src.relative, &src.lexical)?;
                    executed.push(json!({ "op": "trash", "share_id": op.share_id, "path": src.relative }));
                }
                _ => return Err(ApiError::bad("unsupported operation")),
            }
            Ok(())
        })();
        if let Err(err) = step {
            run_undo_ops(&state, &undo_ops);
            return Err(err);
        }
    }

    let id = auth::random_hex(8);
    let now = db::now_rfc3339();
    state.with_conn(|conn| {
        conn.execute(
            "INSERT INTO ai_batches (id, summary, ops_json, undo_json, status, created_at)
             VALUES (?1, ?2, ?3, ?4, 'applied', ?5)",
            params![
                id,
                body.summary,
                serde_json::to_string(&executed).unwrap_or_default(),
                serde_json::to_string(&undo_ops).unwrap_or_default(),
                now
            ],
        )
        .map_err(db_err)?;
        db::log_activity(conn, &user.username, "ai_batch", &body.summary, &format!("{} ops", executed.len()));
        Ok(())
    })?;
    state.index_touch();
    Ok(Json(json!({ "id": id, "executed": executed, "can_undo": !undo_ops.is_empty() })))
}

fn run_undo_ops(state: &AppState, ops: &[Value]) {
    for op in ops.iter().rev() {
        let Some(share_id) = op["share_id"].as_i64() else { continue };
        let Ok(Some(share)) = state.with_conn(|conn| db::get_share(conn, share_id)) else { continue };
        let root = PathBuf::from(&share.path);
        match op["op"].as_str() {
            Some("rename") => {
                if let (Some(from), Some(to)) = (op["from"].as_str(), op["to"].as_str()) {
                    if let (Ok(s), Ok(d)) = (paths::resolve_in_share(&root, from, true), paths::resolve_in_share(&root, to, false)) {
                        let _ = fs::rename(s.lexical, d.lexical);
                    }
                }
            }
            Some("rmdir") => {
                if let Some(p) = op["path"].as_str() {
                    if let Ok(t) = paths::resolve_in_share(&root, p, true) {
                        let _ = fs::remove_dir(t.lexical);
                    }
                }
            }
            _ => {}
        }
    }
}

pub async fn undo_batch(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let undo_json: String = state.with_conn(|conn| {
        conn.query_row("SELECT undo_json FROM ai_batches WHERE id = ?1", params![id], |r| r.get(0))
            .optional()
            .map_err(db_err)?
            .ok_or_else(|| ApiError::not_found("batch not found"))
    })?;
    let ops: Vec<Value> = serde_json::from_str(&undo_json).unwrap_or_default();
    run_undo_ops(&state, &ops);
    state.with_conn(|conn| {
        conn.execute("UPDATE ai_batches SET status = 'undone' WHERE id = ?1", params![id]).map_err(db_err)?;
        Ok(())
    })?;
    state.index_touch();
    Ok(Json(json!({ "ok": true })))
}
