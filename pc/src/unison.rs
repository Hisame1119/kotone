//! BetterLyrics / Unison community client: ECDSA P-256 identity management,
//! vote casting/removal, issue reporting, and synced lyrics requests.
//!
//! Cryptographic format matches Kotone mobile (`unison_crypto.dart`) and the
//! BetterLyrics extension:
//! - Key ID: lowercase 64-hex `sha256(canonicalJson({crv, kty, x, y}))`
//! - Signature: IEEE P1363 64-byte raw `(r || s)` with low-S normalization, Base64-encoded
//! - Deterministic RFC 6979 HMAC-SHA256 signing over `canonicalJson(payload)`.

use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use base64::Engine as _;
use base64::engine::general_purpose::{STANDARD as B64, URL_SAFE_NO_PAD as B64URL};
use hmac::{Hmac, Mac};
use num_bigint::BigUint;
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};
use sha2::{Digest, Sha256};

const BASE_URL: &str = "https://unison.betterlyrics.org";
const IDENTITY_FILE: &str = "unison_identity.json";

/// Unison report reason codes (`better-lyrics/unison` `VALID_REPORT_REASONS`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ReportReason {
    WrongSong,
    BadSync,
    Offensive,
    Spam,
    Other,
}

impl ReportReason {
    pub const ALL: [Self; 5] = [Self::WrongSong, Self::BadSync, Self::Offensive, Self::Spam, Self::Other];

    pub fn api_value(self) -> &'static str {
        match self {
            Self::WrongSong => "wrong_song",
            Self::BadSync => "bad_sync",
            Self::Offensive => "offensive",
            Self::Spam => "spam",
            Self::Other => "other",
        }
    }

    pub fn label_ja(self) -> &'static str {
        match self {
            Self::WrongSong => "別の曲の歌詞",
            Self::BadSync => "タイミングずれ",
            Self::Offensive => "不適切な内容",
            Self::Spam => "スパム・無関係",
            Self::Other => "その他",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RequestStatus {
    Created,
    AlreadyRequested,
    AlreadyAvailable,
}

#[derive(Clone, Debug, Default)]
pub struct VoteUiState {
    pub user_vote: Option<i8>,
    pub score: Option<i32>,
    pub vote_count: Option<i32>,
    pub submitting: bool,
    pub reported: bool,
}

#[derive(Clone, Debug, Default)]
pub struct RequestUiState {
    pub submitting: bool,
    pub status: Option<RequestStatus>,
    pub request_count: Option<i32>,
}

impl RequestUiState {
    pub fn is_requested(&self) -> bool {
        matches!(self.status, Some(RequestStatus::Created | RequestStatus::AlreadyRequested))
    }
}

/// Stored ECDSA P-256 identity compatible with BetterLyrics extension JSON export.
/// Its `Debug` never shows the key material: identities must not reach a log.
#[derive(Clone, Serialize, Deserialize)]
pub struct StoredIdentity {
    pub key_id: String,
    pub x: String,
    pub y: String,
    pub d: String,
    pub created_at: i64,
    #[serde(default)]
    pub registered: bool,
}

impl std::fmt::Debug for StoredIdentity {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("StoredIdentity")
            .field("key_id", &"[redacted]")
            .field("x", &"[redacted]")
            .field("y", &"[redacted]")
            .field("d", &"[redacted]")
            .field("created_at", &self.created_at)
            .field("registered", &self.registered)
            .finish()
    }
}

impl StoredIdentity {
    pub fn public_jwk(&self) -> Value {
        json!({
            "crv": "P-256",
            "ext": true,
            "key_ops": ["verify"],
            "kty": "EC",
            "x": self.x,
            "y": self.y,
        })
    }

    pub fn to_export_json(&self) -> String {
        let exported = json!({
            "version": 1,
            "keyId": self.key_id,
            "exportedAt": now_millis(),
            "publicKey": self.public_jwk(),
            "privateKey": {
                "crv": "P-256",
                "d": self.d,
                "ext": true,
                "key_ops": ["sign"],
                "kty": "EC",
                "x": self.x,
                "y": self.y,
            }
        });
        serde_json::to_string_pretty(&exported).unwrap_or_default()
    }
}

// ------------------------------------------------------------------ secp256r1 math

struct Curve {
    p: BigUint,
    a: BigUint,
    b: BigUint,
    n: BigUint,
    half_n: BigUint,
    gx: BigUint,
    gy: BigUint,
}

fn curve() -> &'static Curve {
    static C: OnceLock<Curve> = OnceLock::new();
    C.get_or_init(|| {
        let hex = |s: &str| BigUint::parse_bytes(s.as_bytes(), 16).expect("valid hex");
        let n = hex("ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551");
        let half_n = &n >> 1usize;
        Curve {
            p: hex("ffffffff00000001000000000000000000000000ffffffffffffffffffffffff"),
            a: hex("ffffffff00000001000000000000000000000000fffffffffffffffffffffffc"),
            b: hex("5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b"),
            n,
            half_n,
            gx: hex("6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296"),
            gy: hex("4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5"),
        }
    })
}

fn mod_add(a: &BigUint, b: &BigUint, m: &BigUint) -> BigUint {
    (a + b) % m
}

fn mod_sub(a: &BigUint, b: &BigUint, m: &BigUint) -> BigUint {
    let a = a % m;
    let b = b % m;
    if a >= b { a - b } else { m - (b - a) }
}

fn mod_mul(a: &BigUint, b: &BigUint, m: &BigUint) -> BigUint {
    (a * b) % m
}

fn mod_inv(a: &BigUint, m: &BigUint) -> Option<BigUint> {
    if a == &BigUint::ZERO {
        return None;
    }
    let exp = m - BigUint::from(2u32);
    Some(a.modpow(&exp, m))
}

#[derive(Clone, Debug, PartialEq, Eq)]
enum Point {
    Infinity,
    Affine(BigUint, BigUint),
}

fn point_double(pt: &Point) -> Point {
    let c = curve();
    let Point::Affine(x, y) = pt else {
        return Point::Infinity;
    };
    if y == &BigUint::ZERO {
        return Point::Infinity;
    }
    let x2 = mod_mul(x, x, &c.p);
    let num = mod_add(&mod_mul(&BigUint::from(3u32), &x2, &c.p), &c.a, &c.p);
    let den = mod_mul(&BigUint::from(2u32), y, &c.p);
    let Some(inv) = mod_inv(&den, &c.p) else {
        return Point::Infinity;
    };
    let lam = mod_mul(&num, &inv, &c.p);
    let lam2 = mod_mul(&lam, &lam, &c.p);
    let x3 = mod_sub(&mod_sub(&lam2, x, &c.p), x, &c.p);
    let y3 = mod_sub(&mod_mul(&lam, &mod_sub(x, &x3, &c.p), &c.p), y, &c.p);
    Point::Affine(x3, y3)
}

fn point_add(p1: &Point, p2: &Point) -> Point {
    let c = curve();
    match (p1, p2) {
        (Point::Infinity, q) => q.clone(),
        (p, Point::Infinity) => p.clone(),
        (Point::Affine(x1, y1), Point::Affine(x2, y2)) => {
            if x1 == x2 {
                if y1 == y2 {
                    return point_double(p1);
                }
                return Point::Infinity;
            }
            let num = mod_sub(y2, y1, &c.p);
            let den = mod_sub(x2, x1, &c.p);
            let Some(inv) = mod_inv(&den, &c.p) else {
                return Point::Infinity;
            };
            let lam = mod_mul(&num, &inv, &c.p);
            let lam2 = mod_mul(&lam, &lam, &c.p);
            let x3 = mod_sub(&mod_sub(&lam2, x1, &c.p), x2, &c.p);
            let y3 = mod_sub(&mod_mul(&lam, &mod_sub(x1, &x3, &c.p), &c.p), y1, &c.p);
            Point::Affine(x3, y3)
        }
    }
}

fn point_mul(k: &BigUint, base: &Point) -> Point {
    let mut res = Point::Infinity;
    let mut addend = base.clone();
    let bits = k.bits();
    for i in 0..bits {
        if k.bit(i) {
            res = point_add(&res, &addend);
        }
        addend = point_double(&addend);
    }
    res
}

fn to_fixed_32(v: &BigUint) -> [u8; 32] {
    let raw = v.to_bytes_be();
    let mut out = [0u8; 32];
    if raw.len() >= 32 {
        out.copy_from_slice(&raw[raw.len() - 32..]);
    } else {
        out[32 - raw.len()..].copy_from_slice(&raw);
    }
    out
}

/// Canonical JSON matching BetterLyrics JS and Kotone mobile `UnisonCrypto.canonicalJson`.
pub fn canonical_json(value: &Value) -> String {
    match value {
        Value::Null | Value::Bool(_) | Value::Number(_) | Value::String(_) => serde_json::to_string(value).unwrap_or_default(),
        Value::Array(items) => {
            let inner: Vec<String> = items.iter().map(canonical_json).collect();
            format!("[{}]", inner.join(","))
        }
        Value::Object(map) => {
            let mut keys: Vec<&String> = map.keys().collect();
            keys.sort();
            let parts: Vec<String> = keys
                .into_iter()
                .map(|k| format!("{}:{}", serde_json::to_string(k).unwrap_or_default(), canonical_json(&map[k])))
                .collect();
            format!("{{{}}}", parts.join(","))
        }
    }
}

/// 64-char lowercase hex SHA-256 of canonical `{crv, kty, x, y}`.
pub fn hash_public_key(x: &str, y: &str) -> String {
    let norm = json!({
        "crv": "P-256",
        "kty": "EC",
        "x": x,
        "y": y,
    });
    let mut h = Sha256::new();
    h.update(canonical_json(&norm).as_bytes());
    hex_lower(&h.finalize())
}

fn hex_lower(bytes: &[u8]) -> String {
    let mut s = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        use std::fmt::Write;
        let _ = write!(&mut s, "{b:02x}");
    }
    s
}

fn now_millis() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as i64)
}

/// Generate a fresh ECDSA P-256 identity using OS cryptographic randomness.
pub fn generate_identity() -> StoredIdentity {
    let c = curve();
    let g = Point::Affine(c.gx.clone(), c.gy.clone());
    loop {
        let mut buf = [0u8; 32];
        if getrandom::fill(&mut buf).is_err() {
            continue;
        }
        let d = BigUint::from_bytes_be(&buf);
        if d < BigUint::from(1u32) || d >= c.n {
            continue;
        }
        let Point::Affine(qx, qy) = point_mul(&d, &g) else {
            continue;
        };
        let x = B64URL.encode(to_fixed_32(&qx));
        let y = B64URL.encode(to_fixed_32(&qy));
        let d_enc = B64URL.encode(to_fixed_32(&d));
        let key_id = hash_public_key(&x, &y);
        return StoredIdentity { key_id, x, y, d: d_enc, created_at: now_millis(), registered: false };
    }
}

/// RFC 6979 deterministic nonce `k` for P-256 + SHA-256.
fn rfc6979_k(d_bytes: &[u8; 32], h1: &[u8; 32]) -> BigUint {
    type HmacSha256 = Hmac<Sha256>;
    let c = curve();
    let h_int = BigUint::from_bytes_be(h1) % &c.n;
    let h_bytes = to_fixed_32(&h_int);

    let mut v = [0x01u8; 32];
    let mut k = [0x00u8; 32];

    let mut mac = <HmacSha256 as Mac>::new_from_slice(&k).expect("hmac");
    mac.update(&v);
    mac.update(&[0x00]);
    mac.update(d_bytes);
    mac.update(&h_bytes);
    k.copy_from_slice(&mac.finalize().into_bytes());

    let mut mac = <HmacSha256 as Mac>::new_from_slice(&k).expect("hmac");
    mac.update(&v);
    v.copy_from_slice(&mac.finalize().into_bytes());

    let mut mac = <HmacSha256 as Mac>::new_from_slice(&k).expect("hmac");
    mac.update(&v);
    mac.update(&[0x01]);
    mac.update(d_bytes);
    mac.update(&h_bytes);
    k.copy_from_slice(&mac.finalize().into_bytes());

    let mut mac = <HmacSha256 as Mac>::new_from_slice(&k).expect("hmac");
    mac.update(&v);
    v.copy_from_slice(&mac.finalize().into_bytes());

    loop {
        let mut mac = <HmacSha256 as Mac>::new_from_slice(&k).expect("hmac");
        mac.update(&v);
        v.copy_from_slice(&mac.finalize().into_bytes());
        let cand = BigUint::from_bytes_be(&v);
        if cand >= BigUint::from(1u32) && cand < c.n {
            return cand;
        }
        let mut mac = <HmacSha256 as Mac>::new_from_slice(&k).expect("hmac");
        mac.update(&v);
        mac.update(&[0x00]);
        k.copy_from_slice(&mac.finalize().into_bytes());

        let mut mac = <HmacSha256 as Mac>::new_from_slice(&k).expect("hmac");
        mac.update(&v);
        v.copy_from_slice(&mac.finalize().into_bytes());
    }
}

/// Sign `data` object with `timestamp`, `nonce`, and `keyId`, returning `(payload, base64_sig)`.
pub fn sign_payload(identity: &StoredIdentity, mut data: Map<String, Value>) -> anyhow::Result<(Value, String)> {
    let c = curve();
    data.insert("timestamp".into(), json!(now_millis()));
    data.insert("nonce".into(), json!(uuid::Uuid::new_v4().to_string()));
    data.insert("keyId".into(), json!(identity.key_id));
    let payload = Value::Object(data);
    let canon = canonical_json(&payload);

    let d_raw = B64URL.decode(&identity.d)?;
    if d_raw.len() != 32 {
        anyhow::bail!("invalid private key coordinate");
    }
    let mut d_bytes = [0u8; 32];
    d_bytes.copy_from_slice(&d_raw);
    let d = BigUint::from_bytes_be(&d_bytes);
    if d < BigUint::from(1u32) || d >= c.n {
        anyhow::bail!("private key out of range");
    }

    let hash_out = Sha256::digest(canon.as_bytes());
    let mut h1 = [0u8; 32];
    h1.copy_from_slice(&hash_out);
    let z = BigUint::from_bytes_be(&h1) % &c.n;

    let g = Point::Affine(c.gx.clone(), c.gy.clone());
    let k = rfc6979_k(&d_bytes, &h1);
    let Point::Affine(rx, _) = point_mul(&k, &g) else {
        anyhow::bail!("ecdsa signing failed");
    };
    let r = rx % &c.n;
    if r == BigUint::ZERO {
        anyhow::bail!("ecdsa zero r");
    }
    let k_inv = mod_inv(&k, &c.n).ok_or_else(|| anyhow::anyhow!("k not invertible"))?;
    let mut s = mod_mul(&k_inv, &mod_add(&z, &mod_mul(&r, &d, &c.n), &c.n), &c.n);
    if s == BigUint::ZERO {
        anyhow::bail!("ecdsa zero s");
    }
    if s > c.half_n {
        s = &c.n - s;
    }

    let mut raw_sig = [0u8; 64];
    raw_sig[..32].copy_from_slice(&to_fixed_32(&r));
    raw_sig[32..].copy_from_slice(&to_fixed_32(&s));
    Ok((payload, B64.encode(raw_sig)))
}

/// Verify an IEEE P1363 64-byte Base64 signature over `canonical_json(payload)`.
#[cfg(test)]
pub fn verify_signature(identity: &StoredIdentity, payload: &Value, sig_b64: &str) -> bool {
    let c = curve();
    let Ok(sig) = B64.decode(sig_b64) else { return false };
    if sig.len() != 64 {
        return false;
    }
    let r = BigUint::from_bytes_be(&sig[..32]);
    let s = BigUint::from_bytes_be(&sig[32..]);
    if r < BigUint::from(1u32) || r >= c.n || s < BigUint::from(1u32) || s >= c.n {
        return false;
    }
    let (Ok(xb), Ok(yb)) = (B64URL.decode(&identity.x), B64URL.decode(&identity.y)) else {
        return false;
    };
    let q = Point::Affine(BigUint::from_bytes_be(&xb), BigUint::from_bytes_be(&yb));
    let hash_out = Sha256::digest(canonical_json(payload).as_bytes());
    let z = BigUint::from_bytes_be(&hash_out) % &c.n;
    let Some(w) = mod_inv(&s, &c.n) else { return false };
    let u1 = mod_mul(&z, &w, &c.n);
    let u2 = mod_mul(&r, &w, &c.n);
    let g = Point::Affine(c.gx.clone(), c.gy.clone());
    let Point::Affine(x1, _) = point_add(&point_mul(&u1, &g), &point_mul(&u2, &q)) else {
        return false;
    };
    (x1 % &c.n) == r
}

/// Validate and import BetterLyrics extension-compatible identity JSON.
pub fn import_export_json(raw: &str) -> anyhow::Result<StoredIdentity> {
    let v: Value = serde_json::from_str(raw)?;
    if v["version"].as_i64() != Some(1) {
        anyhow::bail!("unsupported Unison export version");
    }
    let key_id = v["keyId"].as_str().ok_or_else(|| anyhow::anyhow!("missing keyId"))?;
    let x = v["publicKey"]["x"].as_str().ok_or_else(|| anyhow::anyhow!("missing publicKey.x"))?;
    let y = v["publicKey"]["y"].as_str().ok_or_else(|| anyhow::anyhow!("missing publicKey.y"))?;
    let d = v["privateKey"]["d"].as_str().ok_or_else(|| anyhow::anyhow!("missing privateKey.d"))?;
    let c = curve();
    let xb = B64URL.decode(x)?;
    let yb = B64URL.decode(y)?;
    let db = B64URL.decode(d)?;
    if xb.len() != 32 || yb.len() != 32 || db.len() != 32 {
        anyhow::bail!("invalid P-256 coordinate length");
    }
    let qx = BigUint::from_bytes_be(&xb);
    let qy = BigUint::from_bytes_be(&yb);
    let d_int = BigUint::from_bytes_be(&db);
    if d_int < BigUint::from(1u32) || d_int >= c.n {
        anyhow::bail!("private key out of range");
    }
    // Check point is on curve y^2 = x^3 + a*x + b (mod p) and equals d*G.
    let lhs = mod_mul(&qy, &qy, &c.p);
    let x3 = mod_mul(&mod_mul(&qx, &qx, &c.p), &qx, &c.p);
    let rhs = mod_add(&mod_add(&x3, &mod_mul(&c.a, &qx, &c.p), &c.p), &c.b, &c.p);
    if lhs != rhs {
        anyhow::bail!("public key not on P-256 curve");
    }
    let g = Point::Affine(c.gx.clone(), c.gy.clone());
    if point_mul(&d_int, &g) != Point::Affine(qx, qy) {
        anyhow::bail!("public/private key mismatch");
    }
    if hash_public_key(x, y) != key_id {
        anyhow::bail!("keyId hash mismatch");
    }
    Ok(StoredIdentity {
        key_id: key_id.to_owned(),
        x: x.to_owned(),
        y: y.to_owned(),
        d: d.to_owned(),
        created_at: now_millis(),
        registered: false,
    })
}


/// Every check the mobile store runs on a loaded identity (`isValidIdentity`):
/// key id shape, coordinate lengths, private key range, the public point on
/// the curve and equal to `d * G`, and the key id hash. A stored identity
/// that fails any of them is broken, never silently replaced.
pub fn validate_identity(id: &StoredIdentity) -> anyhow::Result<()> {
    if id.key_id.len() != 64 || !id.key_id.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b)) {
        anyhow::bail!("keyId is not 64 lowercase hex");
    }
    let c = curve();
    let xb = B64URL.decode(&id.x)?;
    let yb = B64URL.decode(&id.y)?;
    let db = B64URL.decode(&id.d)?;
    if xb.len() != 32 || yb.len() != 32 || db.len() != 32 {
        anyhow::bail!("invalid P-256 coordinate length");
    }
    let qx = BigUint::from_bytes_be(&xb);
    let qy = BigUint::from_bytes_be(&yb);
    let d_int = BigUint::from_bytes_be(&db);
    if d_int < BigUint::from(1u32) || d_int >= c.n {
        anyhow::bail!("private key out of range");
    }
    let lhs = mod_mul(&qy, &qy, &c.p);
    let x3 = mod_mul(&mod_mul(&qx, &qx, &c.p), &qx, &c.p);
    let rhs = mod_add(&mod_add(&x3, &mod_mul(&c.a, &qx, &c.p), &c.p), &c.b, &c.p);
    if lhs != rhs {
        anyhow::bail!("public key not on P-256 curve");
    }
    let g = Point::Affine(c.gx.clone(), c.gy.clone());
    if point_mul(&d_int, &g) != Point::Affine(qx, qy) {
        anyhow::bail!("public/private key mismatch");
    }
    if hash_public_key(&id.x, &id.y) != id.key_id {
        anyhow::bail!("keyId hash mismatch");
    }
    Ok(())
}

/// The identity file in `data_dir`: `Ok(None)` when there is none yet (the
/// first signed action creates it), `Err` with a user-facing reason when one
/// is there but unreadable or broken. The file is left exactly as found.
pub fn load_identity_file(data_dir: &std::path::Path) -> Result<Option<StoredIdentity>, String> {
    let raw = match std::fs::read_to_string(data_dir.join(IDENTITY_FILE)) {
        Ok(raw) => raw,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(format!("保存済みの Unison ID を読み込めませんでした: {e}")),
    };
    let id: StoredIdentity = serde_json::from_str(&raw).map_err(|_| "保存済みの Unison ID が破損しています（形式が不正です）".to_owned())?;
    validate_identity(&id).map_err(|_| "保存済みの Unison ID が破損しています（整合性チェックに失敗しました）".to_owned())?;
    Ok(Some(id))
}

/// The stored identity's key id alone, for attaching to a lyrics fetch
/// (`X-Key-ID`) so the answer carries this listener's vote. Never creates an
/// identity, and a broken file reads as none (the vote UI reports it).
pub fn stored_key_id_in(data_dir: &std::path::Path) -> Option<String> {
    load_identity_file(data_dir).ok().flatten().map(|id| id.key_id)
}

fn save_identity_to(data_dir: &std::path::Path, id: &StoredIdentity) -> Result<(), String> {
    let bytes = serde_json::to_vec_pretty(id).map_err(|e| format!("Unison ID を保存できませんでした: {e}"))?;
    crate::cache::write_atomic(&data_dir.join(IDENTITY_FILE), &bytes).map_err(|e| format!("Unison ID を保存できませんでした: {e}"))
}

/// The stored identity, creating and saving one on first use (the mobile
/// `getOrCreateIdentity`). A broken file or a failed save is an error the
/// caller surfaces; a fresh identity is never substituted for a broken one,
/// and one that could not be saved is not kept in memory either, so a
/// restart cannot silently become a different voter.
pub fn load_or_create_identity(data_dir: &std::path::Path) -> Result<StoredIdentity, String> {
    if let Some(id) = load_identity_file(data_dir)? {
        return Ok(id);
    }
    let id = generate_identity();
    save_identity_to(data_dir, &id)?;
    Ok(id)
}

/// The server's error code, in either shape it has used: the mobile format
/// (`{"code": "…", "error": "…"}`) and the nested one
/// (`{"error": {"code": "…", "message": "…"}}`).
fn error_code(v: &Value) -> Option<&str> {
    v["code"].as_str().filter(|c| !c.is_empty()).or_else(|| v["error"]["code"].as_str().filter(|c| !c.is_empty()))
}

/// The server's error message, in either shape (see `error_code`): a string
/// `error`, a nested `error.message`, `data.message`, or a top `message`.
fn error_message(v: &Value) -> Option<&str> {
    [v["error"].as_str(), v["error"]["message"].as_str(), v["data"]["message"].as_str(), v["message"].as_str()]
        .into_iter()
        .flatten()
        .map(str::trim)
        .find(|m| !m.is_empty())
}

/// Whether a refused signed request asks for the public key to be sent with
/// it (the key is not registered server-side yet): resent once, with it.
fn public_key_required(status: reqwest::StatusCode, v: &Value) -> bool {
    status == reqwest::StatusCode::BAD_REQUEST && error_code(v) == Some("PUBLIC_KEY_REQUIRED")
}

/// A refused signed request's message for the listener, as the mobile
/// `_localizeError`: rate limit and clock skew get their own words, the
/// server's message otherwise, with the status kept for reports of it.
fn signed_error(status: reqwest::StatusCode, v: &Value) -> String {
    let msg = if status == reqwest::StatusCode::TOO_MANY_REQUESTS || error_code(v) == Some("RATE_LIMITED") {
        "操作が集中しています。しばらく待ってから再試行してください"
    } else if status == reqwest::StatusCode::UNAUTHORIZED && error_code(v) == Some("TIMESTAMP_EXPIRED") {
        "端末の時刻ずれにより認証できませんでした"
    } else {
        error_message(v).unwrap_or("Unison リクエストに失敗しました")
    };
    format!("{msg} ({})", status.as_u16())
}

// ------------------------------------------------------------------ Shared UI/async client

#[derive(Default)]
struct SharedState {
    identity: Option<StoredIdentity>,
    /// Why voting is unavailable: a broken identity file, or one that could
    /// not be saved when first created. Shown in the footer; the vote icons
    /// are disabled while it stands, and no new identity replaces it.
    identity_error: Option<String>,
    votes: HashMap<i64, VoteUiState>,
    requests: HashMap<String, RequestUiState>,
    synced_ids: HashSet<i64>,
    in_flight_sync: HashSet<i64>,
    toasts: Vec<String>,
}

/// Thread-safe handle shared between the egui UI and Tokio background tasks.
#[derive(Clone)]
pub struct UnisonClient {
    data_dir: PathBuf,
    http: reqwest::Client,
    rt: tokio::runtime::Handle,
    state: Arc<Mutex<SharedState>>,
    /// Serializes identity creation (and import): generation, saving and
    /// reflecting into `state` are one step, so concurrent first actions
    /// cannot each create a voter and leave the file, the state and the
    /// returned identities disagreeing.
    identity_lock: Arc<Mutex<()>>,
}

impl UnisonClient {
    pub fn new(data_dir: PathBuf, rt: tokio::runtime::Handle) -> Self {
        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(10))
            .user_agent(format!("Kotone/{}", env!("CARGO_PKG_VERSION")))
            .build()
            .unwrap_or_else(|_| reqwest::Client::new());
        let mut st = SharedState::default();
        match load_identity_file(&data_dir) {
            Ok(id) => st.identity = id,
            Err(e) => {
                log::warn!("unison identity: {e}");
                st.identity_error = Some(e);
            }
        }
        Self { data_dir, http, rt, state: Arc::new(Mutex::new(st)), identity_lock: Arc::new(Mutex::new(())) }
    }

    #[allow(dead_code)]
    pub fn stored_key_id(&self) -> Option<String> {
        self.state.lock().ok().and_then(|s| s.identity.as_ref().map(|i| i.key_id.clone()))
    }

    /// Why voting is unavailable (a broken or unsavable identity), if it is.
    pub fn identity_error(&self) -> Option<String> {
        self.state.lock().ok().and_then(|s| s.identity_error.clone())
    }

    /// The identity a signed action goes out under, created and saved on the
    /// first one. A broken file or a failed save is surfaced, never papered
    /// over with a fresh identity (see `load_or_create_identity`).
    pub fn ensure_identity(&self) -> Result<StoredIdentity, String> {
        // Held across generation, saving and the state update: a second
        // first action waits, then finds the identity the first one made.
        let _serial = self.identity_lock.lock().expect("unison identity lock");
        {
            let st = self.state.lock().expect("unison lock");
            if let Some(id) = &st.identity {
                return Ok(id.clone());
            }
            if let Some(e) = &st.identity_error {
                return Err(e.clone());
            }
        }
        match load_or_create_identity(&self.data_dir) {
            Ok(id) => {
                let mut st = self.state.lock().expect("unison lock");
                st.identity = Some(id.clone());
                st.identity_error = None;
                Ok(id)
            }
            Err(e) => {
                log::warn!("unison identity: {e}");
                let mut st = self.state.lock().expect("unison lock");
                st.identity_error = Some(e.clone());
                Err(e)
            }
        }
    }

    #[allow(dead_code)]
    pub fn export_identity_json(&self) -> Result<String, String> {
        self.ensure_identity().map(|id| id.to_export_json())
    }

    #[allow(dead_code)]
    pub fn import_identity_json(&self, raw: &str) -> anyhow::Result<String> {
        let _serial = self.identity_lock.lock().expect("unison identity lock");
        let id = import_export_json(raw)?;
        save_identity_to(&self.data_dir, &id).map_err(anyhow::Error::msg)?;
        let key_id = id.key_id.clone();
        let mut st = self.state.lock().expect("unison lock");
        st.identity = Some(id);
        st.identity_error = None;
        st.synced_ids.clear();
        st.in_flight_sync.clear();
        Ok(key_id)
    }

    fn save_identity_file(&self, id: &StoredIdentity) -> Result<(), String> {
        save_identity_to(&self.data_dir, id)
    }

    pub fn vote_state(&self, lyrics_id: i64, fallback_vote: Option<i8>, fallback_score: Option<i32>, fallback_count: Option<i32>) -> VoteUiState {
        let st = self.state.lock().expect("unison lock");
        st.votes.get(&lyrics_id).cloned().unwrap_or(VoteUiState {
            user_vote: fallback_vote,
            score: fallback_score,
            vote_count: fallback_count,
            submitting: false,
            reported: false,
        })
    }

    pub fn request_state(&self, video_id: &str) -> RequestUiState {
        let st = self.state.lock().expect("unison lock");
        st.requests.get(video_id.trim()).cloned().unwrap_or_default()
    }

    pub fn drain_toasts(&self) -> Vec<String> {
        let mut st = self.state.lock().expect("unison lock");
        std::mem::take(&mut st.toasts)
    }

    /// Background-sync latest score & userVote for a cached Unison lyrics ID once per session.
    pub fn sync_vote_snapshot_if_needed(&self, lyrics_id: i64, ctx: egui::Context) {
        let key_id = {
            let mut st = self.state.lock().expect("unison lock");
            if st.synced_ids.contains(&lyrics_id) || st.in_flight_sync.contains(&lyrics_id) {
                return;
            }
            st.in_flight_sync.insert(lyrics_id);
            st.identity.as_ref().map(|i| i.key_id.clone())
        };
        let http = self.http.clone();
        let state = Arc::clone(&self.state);
        self.rt.spawn(async move {
            let mut req = http.get(format!("{BASE_URL}/lyrics/{lyrics_id}"));
            if let Some(kid) = key_id {
                req = req.header("X-Key-ID", kid);
            }
            let fetched = match req.send().await {
                Ok(resp) if resp.status().is_success() => resp.json::<Value>().await.ok(),
                _ => None,
            };
            let mut st = state.lock().expect("unison lock");
            st.in_flight_sync.remove(&lyrics_id);
            if let Some(body) = fetched
                && body["success"].as_bool() == Some(true)
            {
                let data = &body["data"];
                let uv = data["userVote"].as_i64().and_then(|v| match v {
                    1 => Some(1i8),
                    -1 => Some(-1i8),
                    _ => None,
                });
                let score = data["score"].as_i64().map(|v| v as i32);
                let count = data["voteCount"].as_i64().map(|v| v as i32);
                let entry = st.votes.entry(lyrics_id).or_default();
                if !entry.submitting {
                    entry.user_vote = uv;
                    entry.score = score.or(entry.score);
                    entry.vote_count = count.or(entry.vote_count);
                }
                st.synced_ids.insert(lyrics_id);
                ctx.request_repaint();
            }
        });
    }

    /// Toggle upvote (`1`) or downvote (`-1`). Pressing the active vote removes it.
    pub fn toggle_vote(&self, lyrics_id: i64, vote: i8, fallback_vote: Option<i8>, fallback_score: Option<i32>, fallback_count: Option<i32>, ctx: egui::Context) {
        if vote != 1 && vote != -1 {
            return;
        }
        if let Some(e) = self.identity_error() {
            self.state.lock().expect("unison lock").toasts.push(format!("投票できません: {e}"));
            ctx.request_repaint();
            return;
        }
        let (is_removing, prev_vote) = {
            let mut st = self.state.lock().expect("unison lock");
            let entry = st.votes.entry(lyrics_id).or_insert_with(|| VoteUiState {
                user_vote: fallback_vote,
                score: fallback_score,
                vote_count: fallback_count,
                submitting: false,
                reported: false,
            });
            if entry.submitting {
                return;
            }
            let removing = entry.user_vote == Some(vote);
            let prev = entry.user_vote.unwrap_or(0);
            entry.submitting = true;
            (removing, prev)
        };

        let me = self.clone();
        self.rt.spawn(async move {
            let path = format!("/lyrics/{lyrics_id}/vote");
            let (method, data) = if is_removing {
                (reqwest::Method::DELETE, Map::new())
            } else {
                let mut m = Map::new();
                m.insert("vote".into(), json!(vote));
                (reqwest::Method::POST, m)
            };
            let res = me.signed_request(&path, method, data).await;
            let mut st = me.state.lock().expect("unison lock");
            let entry = st.votes.entry(lyrics_id).or_default();
            entry.submitting = false;
            match res {
                Ok(body) => {
                    let counted = body["data"]["counted"].as_bool().unwrap_or(true);
                    let next_vote = if is_removing { 0i8 } else { vote };
                    let score_delta = if counted { i32::from(next_vote - prev_vote) } else { 0 };
                    let count_delta = if is_removing {
                        if prev_vote != 0 { -1 } else { 0 }
                    } else if prev_vote == 0 && counted {
                        1
                    } else {
                        0
                    };
                    entry.user_vote = if is_removing { None } else { Some(vote) };
                    if let Some(sc) = entry.score {
                        entry.score = Some(sc + score_delta);
                    }
                    if let Some(vc) = entry.vote_count {
                        entry.vote_count = Some((vc + count_delta).max(0));
                    }
                    st.synced_ids.insert(lyrics_id);
                    let msg = if is_removing {
                        "投票を取り消しました"
                    } else if !counted {
                        "投票を受け付けました（反映まで少し時間がかかる場合があります）"
                    } else if vote == 1 {
                        "高評価を送信しました"
                    } else {
                        "低評価を送信しました"
                    };
                    st.toasts.push(msg.to_owned());
                }
                Err(msg) => {
                    st.toasts.push(msg);
                }
            }
            ctx.request_repaint();
        });
    }

    /// Report an issue with Unison lyrics.
    pub fn report_lyrics(&self, lyrics_id: i64, reason: ReportReason, details: Option<String>, ctx: egui::Context) {
        if let Some(e) = self.identity_error() {
            self.state.lock().expect("unison lock").toasts.push(format!("報告できません: {e}"));
            ctx.request_repaint();
            return;
        }
        let me = self.clone();
        self.rt.spawn(async move {
            let mut data = Map::new();
            data.insert("reason".into(), json!(reason.api_value()));
            if let Some(d) = details.as_deref().map(str::trim).filter(|d| !d.is_empty()) {
                data.insert("details".into(), json!(d));
            }
            let res = me.signed_request(&format!("/lyrics/{lyrics_id}/report"), reqwest::Method::POST, data).await;
            let mut st = me.state.lock().expect("unison lock");
            match res {
                Ok(_) => {
                    st.votes.entry(lyrics_id).or_default().reported = true;
                    st.toasts.push("問題を報告しました。ご協力ありがとうございます".to_owned());
                }
                Err(msg) => {
                    if msg.contains("既に") || msg.contains("409") {
                        st.votes.entry(lyrics_id).or_default().reported = true;
                    }
                    st.toasts.push(msg);
                }
            }
            ctx.request_repaint();
        });
    }

    /// Request synced lyrics on Unison for a song not currently provided by Unison.
    pub fn request_lyrics(&self, video_id: String, song: String, artist: String, thumb_url: Option<String>, ctx: egui::Context) {
        let vid = video_id.trim().to_owned();
        if vid.is_empty() || song.trim().is_empty() || artist.trim().is_empty() {
            return;
        }
        if let Some(e) = self.identity_error() {
            self.state.lock().expect("unison lock").toasts.push(format!("リクエストできません: {e}"));
            ctx.request_repaint();
            return;
        }
        {
            let mut st = self.state.lock().expect("unison lock");
            let entry = st.requests.entry(vid.clone()).or_default();
            if entry.submitting || entry.is_requested() {
                return;
            }
            entry.submitting = true;
        }
        let me = self.clone();
        self.rt.spawn(async move {
            let mut data = Map::new();
            data.insert("videoId".into(), json!(vid));
            data.insert("song".into(), json!(song.trim()));
            data.insert("artist".into(), json!(artist.trim()));
            if let Some(u) = thumb_url.as_deref().map(str::trim).filter(|u| !u.is_empty()) {
                data.insert("thumbnailUrl".into(), json!(u));
            }
            let res = me.signed_request("/requests", reqwest::Method::POST, data).await;
            let mut st = me.state.lock().expect("unison lock");
            let entry = st.requests.entry(vid).or_default();
            entry.submitting = false;
            match res {
                Ok(body) => {
                    let data = &body["data"];
                    let count = data["requestCount"].as_i64().map(|n| n as i32);
                    entry.request_count = count.or(entry.request_count);
                    let status = match data["status"].as_str() {
                        Some("already_available") => RequestStatus::AlreadyAvailable,
                        Some("already_requested") => RequestStatus::AlreadyRequested,
                        _ => RequestStatus::Created,
                    };
                    entry.status = Some(status);
                    let msg = match status {
                        RequestStatus::AlreadyAvailable => "Unison に歌詞がすでに登録されています。再取得をお試しください".to_owned(),
                        RequestStatus::AlreadyRequested => match count {
                            Some(n) => format!("この曲はすでにリクエスト済みです（計 {n} 件）"),
                            None => "この曲はすでにリクエスト済みです".to_owned(),
                        },
                        RequestStatus::Created => match count {
                            Some(n) => format!("Unison に歌詞をリクエストしました（計 {n} 件）"),
                            None => "Unison に歌詞をリクエストしました".to_owned(),
                        },
                    };
                    st.toasts.push(msg);
                }
                Err(msg) => {
                    st.toasts.push(msg);
                }
            }
            ctx.request_repaint();
        });
    }

    async fn signed_request(&self, path: &str, method: reqwest::Method, data: Map<String, Value>) -> Result<Value, String> {
        let mut id = self.ensure_identity()?;
        let mut include_pub = !id.registered;

        for attempt in 0..2 {
            let (payload, sig) = sign_payload(&id, data.clone()).map_err(|e| format!("署名エラー: {e}"))?;
            let mut body = Map::new();
            body.insert("payload".into(), payload);
            body.insert("signature".into(), json!(sig));
            if include_pub {
                body.insert("publicKey".into(), id.public_jwk());
            }
            let resp = self
                .http
                .request(method.clone(), format!("{BASE_URL}{path}"))
                .json(&Value::Object(body))
                .send()
                .await
                .map_err(|e| format!("通信エラー: {e}"))?;
            let status = resp.status();
            let val: Value = resp.json().await.unwrap_or(Value::Null);
            if !include_pub && public_key_required(status, &val) && attempt == 0 {
                // Not registered server-side after all: forget that it was,
                // and resend once with the public key.
                id.registered = false;
                if let Err(e) = self.save_identity_file(&id) {
                    log::warn!("unison identity: {e}");
                }
                include_pub = true;
                continue;
            }
            if status.is_success() && val["success"].as_bool() != Some(false) {
                if include_pub {
                    id.registered = true;
                    match self.save_identity_file(&id) {
                        Ok(()) => {
                            if let Ok(mut st) = self.state.lock()
                                && st.identity.as_ref().is_some_and(|cur| cur.key_id == id.key_id)
                            {
                                st.identity = Some(id);
                            }
                        }
                        Err(e) => {
                            // The vote itself went through; only the
                            // registered mark could not be kept, so the next
                            // action sends the public key again. Say so
                            // rather than swallowing it.
                            log::warn!("unison identity: {e}");
                            if let Ok(mut st) = self.state.lock() {
                                st.toasts.push("Unison ID の登録状態を保存できませんでした".to_owned());
                            }
                        }
                    }
                }
                return Ok(val);
            }
            return Err(signed_error(status, &val));
        }
        Err("Unison リクエストに失敗しました".to_owned())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn canonical_json_sorts_nested_keys() {
        let v = json!({ "b": 1, "a": { "d": true, "c": [3, 2, 1] } });
        assert_eq!(canonical_json(&v), r#"{"a":{"c":[3,2,1],"d":true},"b":1}"#);
    }

    #[test]
    fn generated_identity_signs_verifies_and_roundtrips_export_json() {
        let id = generate_identity();
        assert_eq!(id.key_id.len(), 64);
        assert!(id.key_id.chars().all(|c| c.is_ascii_hexdigit()));

        let mut data = Map::new();
        data.insert("vote".into(), json!(1));
        let (payload, sig) = sign_payload(&id, data).expect("sign");
        assert!(verify_signature(&id, &payload, &sig));

        let exported = id.to_export_json();
        let imported = import_export_json(&exported).expect("import");
        assert_eq!(imported.key_id, id.key_id);
        assert_eq!(imported.x, id.x);
        assert_eq!(imported.y, id.y);
        assert_eq!(imported.d, id.d);
    }

    fn temp_dir(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("kotone-unison-test-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn identity_is_created_once_and_reused_after_restart() {
        let dir = temp_dir("create-once");
        // Nothing stored yet: no key id is invented for a mere look.
        assert_eq!(stored_key_id_in(&dir), None);
        assert!(!dir.join(IDENTITY_FILE).exists());
        // The first signed action creates and saves it...
        let first = load_or_create_identity(&dir).unwrap();
        assert!(dir.join(IDENTITY_FILE).is_file());
        assert_eq!(stored_key_id_in(&dir).as_deref(), Some(first.key_id.as_str()));
        // ...and a restart loads the same identity, not a new voter.
        let again = load_or_create_identity(&dir).unwrap();
        assert_eq!(again.key_id, first.key_id);
        assert_eq!(again.d, first.d);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn concurrent_first_actions_create_one_identity() {
        let dir = temp_dir("concurrent-create");
        let rt = tokio::runtime::Runtime::new().unwrap();
        let client = UnisonClient::new(dir.clone(), rt.handle().clone());
        // Every thread is a first signed action racing to create the identity.
        let barrier = std::sync::Barrier::new(8);
        let ids: Vec<StoredIdentity> = std::thread::scope(|scope| {
            let handles: Vec<_> = (0..8)
                .map(|_| {
                    scope.spawn(|| {
                        barrier.wait();
                        client.ensure_identity().unwrap()
                    })
                })
                .collect();
            handles.into_iter().map(|h| h.join().unwrap()).collect()
        });
        // What each caller got, what the state holds and what the file holds
        // are one and the same identity, not eight voters.
        let first = &ids[0];
        assert!(ids.iter().all(|id| id.key_id == first.key_id && id.d == first.d));
        assert_eq!(client.stored_key_id().as_deref(), Some(first.key_id.as_str()));
        assert_eq!(client.identity_error(), None);
        let on_disk = load_identity_file(&dir).unwrap().expect("identity file");
        assert_eq!(on_disk.key_id, first.key_id);
        assert_eq!(on_disk.d, first.d);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_broken_identity_file_is_reported_and_never_replaced() {
        let dir = temp_dir("broken");
        let path = dir.join(IDENTITY_FILE);
        for raw in ["not json", "{\"key_id\":\"x\"}"] {
            std::fs::write(&path, raw).unwrap();
            assert!(load_identity_file(&dir).is_err(), "{raw}");
            assert!(load_or_create_identity(&dir).is_err(), "{raw}");
            // Left exactly as found: no silent regeneration over it.
            assert_eq!(std::fs::read_to_string(&path).unwrap(), raw);
            assert_eq!(stored_key_id_in(&dir), None);
        }
        // A well-formed file whose key material was tampered with fails the
        // full validation (here the private key no longer matches).
        let id = generate_identity();
        let mut tampered = id.clone();
        tampered.d = generate_identity().d;
        std::fs::write(&path, serde_json::to_string(&tampered).unwrap()).unwrap();
        assert!(validate_identity(&tampered).is_err());
        assert!(load_or_create_identity(&dir).is_err());
        // And a key id that is not the public key's hash fails too.
        let mut wrong_id = id.clone();
        wrong_id.key_id = "0".repeat(64);
        assert!(validate_identity(&wrong_id).is_err());
        assert!(validate_identity(&id).is_ok());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn an_unsavable_identity_is_an_error_not_a_memory_only_one() {
        // The data dir is a file: creating the identity inside it must fail
        // loudly instead of keeping a voter that a restart would replace.
        let dir = temp_dir("unsavable");
        let file = dir.join("not-a-dir");
        std::fs::write(&file, b"x").unwrap();
        let err = load_or_create_identity(&file).unwrap_err();
        assert!(err.contains("保存できませんでした"), "{err}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn identity_debug_never_shows_key_material() {
        let id = generate_identity();
        let shown = format!("{id:?}");
        assert!(!shown.contains(&id.d) && !shown.contains(&id.x) && !shown.contains(&id.key_id), "{shown}");
    }

    #[test]
    fn server_errors_parse_in_both_shapes() {
        // The mobile format: top-level code, string error.
        let mobile = json!({ "success": false, "code": "PUBLIC_KEY_REQUIRED", "error": "public key required" });
        assert_eq!(error_code(&mobile), Some("PUBLIC_KEY_REQUIRED"));
        assert_eq!(error_message(&mobile), Some("public key required"));
        assert!(public_key_required(reqwest::StatusCode::BAD_REQUEST, &mobile));
        // The nested format.
        let nested = json!({ "success": false, "error": { "code": "PUBLIC_KEY_REQUIRED", "message": "send the key" } });
        assert_eq!(error_code(&nested), Some("PUBLIC_KEY_REQUIRED"));
        assert_eq!(error_message(&nested), Some("send the key"));
        assert!(public_key_required(reqwest::StatusCode::BAD_REQUEST, &nested));
        // data.message and top-level message, as the mobile parser reads.
        assert_eq!(error_message(&json!({ "data": { "message": "from data" } })), Some("from data"));
        assert_eq!(error_message(&json!({ "message": "from top" })), Some("from top"));
        // Other refusals are not the resend signal, whatever the status.
        assert!(!public_key_required(reqwest::StatusCode::BAD_REQUEST, &json!({ "code": "RATE_LIMITED" })));
        assert!(!public_key_required(reqwest::StatusCode::UNAUTHORIZED, &mobile));
        // Localized words for rate limit and clock skew; the server's else.
        assert!(signed_error(reqwest::StatusCode::TOO_MANY_REQUESTS, &json!({})).contains("操作が集中"));
        assert!(signed_error(reqwest::StatusCode::UNAUTHORIZED, &json!({ "code": "TIMESTAMP_EXPIRED" })).contains("時刻ずれ"));
        assert_eq!(signed_error(reqwest::StatusCode::CONFLICT, &json!({ "error": "already reported" })), "already reported (409)");
    }
}
