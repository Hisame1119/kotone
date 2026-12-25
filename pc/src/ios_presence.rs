//! iOS Discord Presence relay client (PC side).
//!
//! Receives end-to-end encrypted playback state from a paired Kotone iOS device over
//! the Cloudflare Workers relay (`relay/`). Uses the Kotone SRP-6a-3072-SHA512 profile
//! (RFC 5054 Appendix A 3072-bit group parameters, SHA-512, HKDF-SHA256, HMAC-SHA256)
//! for pairing and ChaCha20-Poly1305 with deterministic `seq`-bound nonces for E2EE.

use std::path::{Path, PathBuf};
use std::sync::LazyLock;
use std::time::{Duration, Instant};

use base64::Engine as _;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use chacha20poly1305::ChaCha20Poly1305;
use chacha20poly1305::aead::{Aead, KeyInit, Payload};
use crossbeam_channel::{Receiver, Sender, unbounded};
use futures_util::{SinkExt, StreamExt};
use hkdf::Hkdf;
use hmac::{Hmac, Mac};
use num_bigint::BigUint;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256, Sha512};
use tokio::sync::oneshot;
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::tungstenite::http::header::{AUTHORIZATION, HeaderValue};

use crate::discord::PhonePresence;

/// Default production relay URL. `YTM_PRESENCE_RELAY` overrides it for local dev or self-hosting.
pub const DEFAULT_RELAY: &str = "https://presence.kotone.hisameria.com";

/// Unambiguous 32-character pairing alphabet (matches `relay/` and mobile).
pub const PAIRING_ALPHABET: &str = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";

/// Maximum age / memory TTL enforced by both relay and PC.
pub const PRESENCE_TTL_MS: i64 = 90_000;
/// Grace period after expected track end before auto-clearing.
pub const END_GRACE_MS: i64 = 15_000;
/// Maximum accepted plaintext JSON payload size (bytes).
pub const MAX_PLAINTEXT_BYTES: usize = 2048;

const VAULT_HOST: &str = "ios_discord_host";
const VAULT_PAIR: &str = "ios_discord_pair";

const SRP_USER_PREFIX: &[u8] = b"kotone-discord-pair-v1:";
const SRP_M1_PREFIX: &[u8] = b"kotone-discord-m1-v1|";
const SRP_M2_PREFIX: &[u8] = b"kotone-discord-m2-v1|";
const HKDF_WRAP_PREFIX: &[u8] = b"kotone-discord-pair-wrap-v1|";
const HKDF_E2EE_PREFIX: &[u8] = b"kotone-discord-e2ee-v1|";
const PRESENCE_AAD_PREFIX: &[u8] = b"kotone-discord-presence-v1|";

const SRP_LEN: usize = 384;

/// RFC 5054 Appendix A 3072-bit safe prime (generator g = 5).
const N_3072_HEX: &str = concat!(
    "FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD129024E088A67CC74020BBEA63B139B22514A08798E3404DD",
    "EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED",
    "EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3DC2007CB8A163BF0598DA48361C55D39A69163FA8FD24CF5F",
    "83655D23DCA3AD961C62F356208552BB9ED529077096966D670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B",
    "E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9DE2BCBF6955817183995497CEA956AE515D2261898FA0510",
    "15728E5A8AAAC42DAD33170D04507A33A85521ABDF1CBA64ECFB850458DBEF0A8AEA71575D060C7DB3970F85A6E1E4C7",
    "ABF5AE8CDB0933D71E8C94E04A25619DCEE3D2261AD2EE6BF12FFA06D98A0864D87602733EC86A64521F2B18177B200C",
    "BBE117577A615D6C770988C0BAD946E208E24FA074E5AB3143DB5BFCE0FD108E4B82D120A93AD2CAFFFFFFFFFFFFFFFF",
);

type HmacSha256 = Hmac<Sha256>;

struct SrpGroup {
    n: BigUint,
    g: BigUint,
    k: BigUint,
}

static GROUP: LazyLock<SrpGroup> = LazyLock::new(|| {
    let n = BigUint::parse_bytes(N_3072_HEX.as_bytes(), 16).expect("valid RFC 5054 3072-bit prime");
    let g = BigUint::from(5u32);
    let mut h = Sha512::new();
    h.update(pad_384(&n));
    h.update(pad_384(&g));
    let k = BigUint::from_bytes_be(&h.finalize()) % &n;
    SrpGroup { n, g, k }
});

/// Fixed-width 384-byte big-endian unsigned integer encoding (`0 <= x <= N`).
pub fn pad_384(n: &BigUint) -> [u8; SRP_LEN] {
    let bytes = n.to_bytes_be();
    assert!(bytes.len() <= SRP_LEN, "integer exceeds 384 bytes");
    let mut out = [0u8; SRP_LEN];
    out[SRP_LEN - bytes.len()..].copy_from_slice(&bytes);
    out
}

fn sha512(parts: &[&[u8]]) -> [u8; 64] {
    let mut d = Sha512::new();
    for p in parts {
        d.update(p);
    }
    d.finalize().into()
}

fn sha256_hex(input: &[u8]) -> String {
    let digest = Sha256::digest(input);
    let mut out = String::with_capacity(64);
    for b in digest {
        use std::fmt::Write as _;
        let _ = write!(&mut out, "{b:02x}");
    }
    out
}

fn hmac_sha256(key: &[u8], parts: &[&[u8]]) -> [u8; 32] {
    let mut mac = <HmacSha256 as Mac>::new_from_slice(key).expect("HMAC accepts any key size");
    for p in parts {
        mac.update(p);
    }
    mac.finalize().into_bytes().into()
}

fn ct_eq(a: &[u8], b: &[u8]) -> bool {
    let max_len = a.len().max(b.len());
    let mut diff = a.len() ^ b.len();
    for i in 0..max_len {
        let av = a.get(i).copied().unwrap_or(0);
        let bv = b.get(i).copied().unwrap_or(0);
        diff |= usize::from(av ^ bv);
    }
    std::hint::black_box(diff) == 0
}

fn random_bytes<const N: usize>() -> anyhow::Result<[u8; N]> {
    let mut buf = [0u8; N];
    getrandom::fill(&mut buf).map_err(|e| anyhow::anyhow!("CSPRNG failed: {e}"))?;
    Ok(buf)
}

fn random_code(len: usize) -> anyhow::Result<String> {
    let alphabet = PAIRING_ALPHABET.as_bytes();
    let mut raw = vec![0u8; len];
    getrandom::fill(&mut raw).map_err(|e| anyhow::anyhow!("CSPRNG failed: {e}"))?;
    Ok(raw.into_iter().map(|b| alphabet[usize::from(b) % alphabet.len()] as char).collect())
}

/// Computes `x = from_be(SHA512(salt || SHA512("kotone-discord-pair-v1:" || session_code || ":" || pin)))`.
pub fn srp_x(salt: &[u8; 16], session_code: &str, pin: &str) -> BigUint {
    let inner = sha512(&[SRP_USER_PREFIX, session_code.as_bytes(), b":", pin.as_bytes()]);
    let outer = sha512(&[salt, &inner]);
    BigUint::from_bytes_be(&outer)
}

/// Server-side SRP-6a ephemeral state held on PC during a single pairing session.
pub struct SrpServerState {
    pub session_code: String,
    pub salt: [u8; 16],
    v: BigUint,
    b: BigUint,
    pub b_pub_pad: [u8; SRP_LEN],
}

/// Keys derived upon successful SRP-6a `M1` verification.
pub struct SrpDerived {
    pub k_srp: [u8; 64],
    pub wrap_key: [u8; 32],
    pub e2ee_key: [u8; 32],
}

/// Starts a Kotone SRP-6a-3072-SHA512 server session from deterministic or random `salt` and `b_bytes`.
pub fn srp_server_begin(session_code: &str, pin: &str, salt: [u8; 16], b_bytes: [u8; 32]) -> Option<SrpServerState> {
    let grp = &*GROUP;
    let b = BigUint::from_bytes_be(&b_bytes);
    if b == BigUint::ZERO {
        return None;
    }
    let x = srp_x(&salt, session_code, pin);
    let v = grp.g.modpow(&x, &grp.n);
    let gb = grp.g.modpow(&b, &grp.n);
    let kv = (&grp.k * &v) % &grp.n;
    let b_pub = (kv + gb) % &grp.n;
    if b_pub == BigUint::ZERO {
        return None;
    }
    let b_pub_pad = pad_384(&b_pub);
    Some(SrpServerState { session_code: session_code.to_owned(), salt, v, b, b_pub_pad })
}

/// Verifies client `{ A, M1 }` and derives directional `wrap_key` and `e2ee_key`.
pub fn srp_server_verify(state: &SrpServerState, a_bytes: &[u8], m1_bytes: &[u8]) -> Option<SrpDerived> {
    if a_bytes.len() != SRP_LEN || m1_bytes.len() != 32 {
        return None;
    }
    let grp = &*GROUP;
    let a = BigUint::from_bytes_be(a_bytes);
    if a == BigUint::ZERO || a >= grp.n {
        return None;
    }
    let a_pad = pad_384(&a);
    let u = BigUint::from_bytes_be(&sha512(&[&a_pad, &state.b_pub_pad]));
    if u == BigUint::ZERO {
        return None;
    }
    let vu = state.v.modpow(&u, &grp.n);
    let base = (&a * vu) % &grp.n;
    let s = base.modpow(&state.b, &grp.n);
    if s == BigUint::ZERO {
        return None;
    }
    let k_srp = sha512(&[&pad_384(&s)]);
    let expected_m1 = hmac_sha256(
        &k_srp,
        &[SRP_M1_PREFIX, state.session_code.as_bytes(), &state.salt, &a_pad, &state.b_pub_pad],
    );
    if !ct_eq(&expected_m1, m1_bytes) {
        return None;
    }

    let hk = Hkdf::<Sha256>::new(Some(&state.salt), &k_srp);
    let mut wrap_info = Vec::with_capacity(HKDF_WRAP_PREFIX.len() + state.session_code.len());
    wrap_info.extend_from_slice(HKDF_WRAP_PREFIX);
    wrap_info.extend_from_slice(state.session_code.as_bytes());
    let mut wrap_key = [0u8; 32];
    hk.expand(&wrap_info, &mut wrap_key).ok()?;

    let mut e2ee_info = Vec::with_capacity(HKDF_E2EE_PREFIX.len() + state.session_code.len());
    e2ee_info.extend_from_slice(HKDF_E2EE_PREFIX);
    e2ee_info.extend_from_slice(state.session_code.as_bytes());
    let mut e2ee_key = [0u8; 32];
    hk.expand(&e2ee_info, &mut e2ee_key).ok()?;

    Some(SrpDerived { k_srp, wrap_key, e2ee_key })
}

#[derive(Serialize, Deserialize)]
struct WrappedCredentials<'a> {
    pc_host_id: &'a str,
    pair_id: &'a str,
    phone_token: &'a str,
}

/// Encrypts `{ pc_host_id, pair_id, phone_token }` for iOS and computes key-confirmation MAC `M2`.
#[allow(clippy::too_many_arguments)]
pub fn wrap_pair_credentials(
    derived: &SrpDerived,
    session_code: &str,
    a_pad: &[u8; SRP_LEN],
    m1: &[u8; 32],
    wrap_nonce: &[u8; 12],
    pc_host_id: &str,
    pair_id: &str,
    phone_token: &str,
) -> anyhow::Result<(Vec<u8>, [u8; 32])> {
    let plaintext = serde_json::to_vec(&WrappedCredentials { pc_host_id, pair_id, phone_token })?;
    let mut aad = Vec::with_capacity(HKDF_WRAP_PREFIX.len() + session_code.len());
    aad.extend_from_slice(HKDF_WRAP_PREFIX);
    aad.extend_from_slice(session_code.as_bytes());
    let cipher = ChaCha20Poly1305::new((&derived.wrap_key).into());
    let wrap_ct = cipher
        .encrypt(wrap_nonce.into(), Payload { msg: &plaintext, aad: &aad })
        .map_err(|_| anyhow::anyhow!("AEAD wrap failed"))?;
    let m2 = hmac_sha256(
        &derived.k_srp,
        &[SRP_M2_PREFIX, session_code.as_bytes(), a_pad, m1, wrap_nonce, &wrap_ct],
    );
    Ok((wrap_ct, m2))
}

/// Deterministic 12-byte nonce `[0, 0, 0, 0] || big_endian_u64(seq)`.
pub fn presence_nonce(seq: u64) -> [u8; 12] {
    let mut nonce = [0u8; 12];
    nonce[4..].copy_from_slice(&seq.to_be_bytes());
    nonce
}

/// Plaintext payload encrypted by iOS inside `PUT /v1/hosts/:pc_host_id/pairs/:pair_id/presence`.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct DecryptedPresence {
    pub v: u32,
    pub active: bool,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub artist: String,
    #[serde(default)]
    pub album: Option<String>,
    #[serde(default)]
    pub artwork_url: Option<String>,
    #[serde(default)]
    pub position_ms: i64,
    #[serde(default)]
    pub duration_ms: i64,
}

/// Verifies deterministic `nonce`, AAD, ChaCha20-Poly1305 tag, plaintext bound, and schema.
pub fn decrypt_presence(
    e2ee_key: &[u8; 32],
    pc_host_id: &str,
    pair_id: &str,
    seq: u64,
    nonce: &[u8; 12],
    ct: &[u8],
) -> Option<DecryptedPresence> {
    if *nonce != presence_nonce(seq) {
        return None;
    }
    let prefix = std::str::from_utf8(PRESENCE_AAD_PREFIX).ok()?;
    let aad = format!("{prefix}{pc_host_id}|{pair_id}|{seq}");
    let cipher = ChaCha20Poly1305::new(e2ee_key.into());
    let plaintext = cipher.decrypt(nonce.into(), Payload { msg: ct, aad: aad.as_bytes() }).ok()?;
    if plaintext.len() > MAX_PLAINTEXT_BYTES {
        return None;
    }
    let parsed: DecryptedPresence = serde_json::from_slice(&plaintext).ok()?;
    if parsed.v != 1 {
        return None;
    }
    Some(parsed)
}

/// Converts a decrypted iOS payload plus relay-supplied `age_ms` / `remaining_ttl_ms`
/// into PC-clock-anchored [`PhonePresence`] with strictly bounded expiry.
pub fn build_phone_presence(
    decrypted: &DecryptedPresence,
    age_ms: i64,
    remaining_ttl_ms: i64,
    pc_now_ms: i64,
) -> Option<PhonePresence> {
    if !decrypted.active {
        return None;
    }
    if !(0..PRESENCE_TTL_MS).contains(&age_ms) || remaining_ttl_ms <= 0 {
        return None;
    }
    let title = decrypted.title.trim();
    if title.is_empty() {
        return None;
    }
    let effective_remaining_ms = remaining_ttl_ms.min(PRESENCE_TTL_MS - age_ms);
    if effective_remaining_ms <= 0 {
        return None;
    }
    let pos_ms = decrypted.position_ms.max(0);
    let dur_ms = decrypted.duration_ms.max(0);
    let start_ms = pc_now_ms - pos_ms - age_ms;
    let end_ms = (dur_ms > 0).then_some(start_ms + dur_ms);
    let ttl_expiry = pc_now_ms + effective_remaining_ms;
    let expires_at_ms = match end_ms {
        Some(end) => ttl_expiry.min(end + END_GRACE_MS),
        None => ttl_expiry,
    };
    if pc_now_ms >= expires_at_ms {
        return None;
    }
    Some(PhonePresence {
        title: title.to_owned(),
        artist: decrypted.artist.trim().to_owned(),
        album: decrypted.album.as_deref().map(str::trim).filter(|s| !s.is_empty()).map(str::to_owned),
        artwork_url: decrypted.artwork_url.as_deref().and_then(crate::discord::sanitize_https_artwork_url),
        start_ms,
        end_ms,
        expires_at_ms,
    })
}

/// Validates and resolves the relay base URL (`https://` anywhere, or `http://` on loopback only).
pub fn relay_base_url() -> String {
    let raw = std::env::var("YTM_PRESENCE_RELAY").ok().unwrap_or_default();
    let trimmed = raw.trim().trim_end_matches('/');
    if is_allowed_relay_url(trimmed) {
        trimmed.to_owned()
    } else {
        DEFAULT_RELAY.to_owned()
    }
}

pub fn is_allowed_relay_url(raw: &str) -> bool {
    let Ok(u) = url::Url::parse(raw) else { return false };
    let Some(host) = u.host_str() else { return false };
    if host.is_empty() {
        return false;
    }
    match u.scheme() {
        "https" => true,
        "http" => matches!(host, "127.0.0.1" | "localhost" | "::1" | "[::1]"),
        _ => false,
    }
}

fn to_ws_url(http_base: &str, path_and_query: &str) -> Option<String> {
    let ws_base = if let Some(rest) = http_base.strip_prefix("https://") {
        format!("wss://{rest}")
    } else {
        let rest = http_base.strip_prefix("http://")?;
        format!("ws://{rest}")
    };
    Some(format!("{ws_base}{path_and_query}"))
}

#[derive(Clone, Serialize, Deserialize)]
struct HostCreds {
    pc_host_id: String,
    pc_host_secret: String,
}

#[derive(Clone, Serialize, Deserialize)]
struct PairCreds {
    pair_id: String,
    e2ee_key: String,
}

impl PairCreds {
    fn key_bytes(&self) -> Option<[u8; 32]> {
        let decoded = URL_SAFE_NO_PAD.decode(&self.e2ee_key).ok()?;
        decoded.try_into().ok()
    }
}

fn load_host_creds(data_dir: &Path) -> Option<HostCreds> {
    let raw = crate::vault::get(VAULT_HOST, data_dir)?;
    serde_json::from_slice(&raw).ok()
}

fn save_host_creds(data_dir: &Path, creds: &HostCreds) -> anyhow::Result<()> {
    let bytes = serde_json::to_vec(creds)?;
    crate::vault::set(VAULT_HOST, data_dir, &bytes)
}

fn ensure_host_creds(data_dir: &Path) -> anyhow::Result<HostCreds> {
    if let Some(existing) = load_host_creds(data_dir) {
        return Ok(existing);
    }
    let secret = random_bytes::<32>()?;
    let creds = HostCreds {
        pc_host_id: uuid::Uuid::new_v4().to_string(),
        pc_host_secret: URL_SAFE_NO_PAD.encode(secret),
    };
    save_host_creds(data_dir, &creds)?;
    Ok(creds)
}

fn load_pair_creds(data_dir: &Path) -> Option<PairCreds> {
    let raw = crate::vault::get(VAULT_PAIR, data_dir)?;
    let creds: PairCreds = serde_json::from_slice(&raw).ok()?;
    creds.key_bytes()?;
    Some(creds)
}

fn save_pair_creds(data_dir: &Path, creds: &PairCreds) -> anyhow::Result<()> {
    let bytes = serde_json::to_vec(creds)?;
    crate::vault::set(VAULT_PAIR, data_dir, &bytes)
}

fn delete_pair_creds(data_dir: &Path) {
    crate::vault::delete(VAULT_PAIR, data_dir);
}

/// UI-facing status of the iOS Discord Presence relay link.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Status {
    Unpaired,
    PairingStarting,
    Pairing {
        code: String,
        qr_url: String,
        expires_at: Instant,
    },
    Connecting,
    Connected,
    Sharing {
        title: String,
        artist: String,
    },
    Error(String),
}

enum Event {
    PairingReady {
        generation: u64,
        code: String,
        qr_url: String,
        expires_at: Instant,
    },
    Paired {
        generation: u64,
        creds: PairCreds,
    },
    PairingEnded {
        generation: u64,
        err: Option<String>,
    },
    RelayConnected(u64),
    RelayDisconnected(u64),
    Presence {
        generation: u64,
        presence: PhonePresence,
    },
    Cleared(u64),
    Revoked(u64),
}

/// Runtime manager owned by [`crate::ui::App`].
pub struct Session {
    data_dir: PathBuf,
    host: Option<HostCreds>,
    pair: Option<PairCreds>,
    status: Status,
    active: Option<PhonePresence>,
    events_tx: Sender<Event>,
    events_rx: Receiver<Event>,
    pair_gen: u64,
    relay_gen: u64,
    pair_cancel: Option<oneshot::Sender<()>>,
    relay_cancel: Option<oneshot::Sender<()>>,
}

impl Session {
    /// Loads existing pairing credentials from `vault` and connects only if already paired.
    pub fn new(backend: &crate::backend::Backend) -> Self {
        let data_dir = backend.data_dir().to_path_buf();
        let host = load_host_creds(&data_dir);
        let pair = if host.is_some() { load_pair_creds(&data_dir) } else { None };
        let (events_tx, events_rx) = unbounded();
        let mut session = Self {
            data_dir,
            host,
            pair,
            status: Status::Unpaired,
            active: None,
            events_tx,
            events_rx,
            pair_gen: 0,
            relay_gen: 0,
            pair_cancel: None,
            relay_cancel: None,
        };
        if session.pair.is_some() {
            session.start_relay_worker(backend);
        }
        session
    }

    pub fn status(&self) -> &Status {
        &self.status
    }

    pub fn is_paired(&self) -> bool {
        self.pair.is_some()
    }

    pub fn is_pairing(&self) -> bool {
        matches!(self.status, Status::PairingStarting | Status::Pairing { .. })
    }

    /// Current unexpired iOS playback state, if any.
    pub fn active_presence(&self) -> Option<&PhonePresence> {
        let now = crate::unix_ms() as i64;
        self.active.as_ref().filter(|p| now < p.expires_at_ms)
    }

    /// Remaining time until the active phone card expires, for `App::hidden_wait`.
    pub fn next_expiry_wait(&self) -> Option<Duration> {
        let p = self.active.as_ref()?;
        let now = crate::unix_ms() as i64;
        let rem_ms = (p.expires_at_ms - now).max(0) as u64;
        Some(Duration::from_millis(rem_ms.max(50)))
    }

    /// Starts a new 8-character pairing session with the relay.
    pub fn start_pairing(&mut self, backend: &crate::backend::Backend) {
        self.cancel_pairing();
        let host = match ensure_host_creds(&self.data_dir) {
            Ok(h) => {
                self.host = Some(h.clone());
                h
            }
            Err(e) => {
                log::warn!("ios_presence: failed to initialize host credentials: {e:#}");
                self.status = Status::Error(crate::tr!("discord-ios-error-storage").to_owned());
                return;
            }
        };
        self.pair_gen = self.pair_gen.wrapping_add(1);
        let generation = self.pair_gen;
        let (cancel_tx, cancel_rx) = oneshot::channel();
        self.pair_cancel = Some(cancel_tx);
        self.status = Status::PairingStarting;
        let tx = self.events_tx.clone();
        let wake = backend.clone();
        let base = relay_base_url();
        backend.spawn(async move {
            run_pairing(generation, base, host, tx, wake, cancel_rx).await;
        });
    }

    /// Cancels an in-progress pairing session.
    pub fn cancel_pairing(&mut self) {
        self.pair_gen = self.pair_gen.wrapping_add(1);
        if let Some(tx) = self.pair_cancel.take() {
            let _ = tx.send(());
        }
        if self.is_pairing() {
            self.status = if self.pair.is_some() { self.sharing_status() } else { Status::Unpaired };
        }
    }

    /// Unpairs immediately locally and notifies the relay best-effort.
    pub fn unpair(&mut self, backend: &crate::backend::Backend) {
        self.cancel_pairing();
        self.stop_relay_worker();
        self.active = None;
        let prev_pair = self.pair.take();
        delete_pair_creds(&self.data_dir);
        self.status = Status::Unpaired;

        if let (Some(host), Some(pair)) = (self.host.clone(), prev_pair) {
            let http = backend.http();
            let base = relay_base_url();
            backend.spawn(async move {
                let url = format!("{base}/v1/hosts/{}/pairs/{}", host.pc_host_id, pair.pair_id);
                let _ = http
                    .delete(&url)
                    .header("authorization", format!("Bearer {}", host.pc_host_secret))
                    .timeout(Duration::from_secs(8))
                    .send()
                    .await;
            });
        }
    }

    /// Processes background worker events and clears expired local presence.
    pub fn tick(&mut self, backend: &crate::backend::Backend) {
        while let Ok(ev) = self.events_rx.try_recv() {
            match ev {
                Event::PairingReady { generation, code, qr_url, expires_at } => {
                    if generation != self.pair_gen {
                        continue;
                    }
                    self.status = Status::Pairing { code, qr_url, expires_at };
                }
                Event::Paired { generation, creds } => {
                    if generation != self.pair_gen {
                        continue;
                    }
                    self.pair_cancel = None;
                    if let Err(e) = save_pair_creds(&self.data_dir, &creds) {
                        log::warn!("ios_presence: failed to save pair credentials: {e:#}");
                        self.status = Status::Error(crate::tr!("discord-ios-error-storage").to_owned());
                        continue;
                    }
                    self.pair = Some(creds);
                    self.active = None;
                    self.start_relay_worker(backend);
                }
                Event::PairingEnded { generation, err } => {
                    if generation != self.pair_gen {
                        continue;
                    }
                    self.pair_cancel = None;
                    if let Some(msg) = err {
                        self.status = Status::Error(msg);
                    } else if self.pair.is_some() {
                        self.status = self.sharing_status();
                    } else {
                        self.status = Status::Unpaired;
                    }
                }
                Event::RelayConnected(generation) => {
                    if generation != self.relay_gen {
                        continue;
                    }
                    if !self.is_pairing() && self.active.is_none() {
                        self.status = Status::Connected;
                    }
                }
                Event::RelayDisconnected(generation) => {
                    if generation != self.relay_gen {
                        continue;
                    }
                    if !self.is_pairing() && self.pair.is_some() {
                        self.status = Status::Connecting;
                    }
                }
                Event::Presence { generation, presence } => {
                    if generation != self.relay_gen {
                        continue;
                    }
                    self.active = Some(presence);
                    if !self.is_pairing() {
                        self.status = self.sharing_status();
                    }
                }
                Event::Cleared(generation) => {
                    if generation != self.relay_gen {
                        continue;
                    }
                    self.active = None;
                    if !self.is_pairing() && self.pair.is_some() {
                        self.status = Status::Connected;
                    }
                }
                Event::Revoked(generation) => {
                    if generation != self.relay_gen {
                        continue;
                    }
                    self.stop_relay_worker();
                    self.active = None;
                    self.pair = None;
                    delete_pair_creds(&self.data_dir);
                    if !self.is_pairing() {
                        self.status = Status::Unpaired;
                    }
                }
            }
        }

        if let Some(p) = &self.active
            && (crate::unix_ms() as i64) >= p.expires_at_ms
        {
            self.active = None;
            if !self.is_pairing() && self.pair.is_some() {
                self.status = Status::Connected;
            }
        }
        if let Status::Pairing { expires_at, .. } = &self.status
            && Instant::now() >= *expires_at
        {
            self.cancel_pairing();
            self.status = Status::Error(crate::tr!("discord-ios-error-expired").to_owned());
        }
    }

    fn sharing_status(&self) -> Status {
        match &self.active {
            Some(p) => Status::Sharing { title: p.title.clone(), artist: p.artist.clone() },
            None => Status::Connected,
        }
    }

    fn start_relay_worker(&mut self, backend: &crate::backend::Backend) {
        self.stop_relay_worker();
        let (Some(host), Some(pair)) = (self.host.clone(), self.pair.clone()) else {
            return;
        };
        let generation = self.relay_gen;
        let (cancel_tx, cancel_rx) = oneshot::channel();
        self.relay_cancel = Some(cancel_tx);
        self.status = Status::Connecting;
        let tx = self.events_tx.clone();
        let wake = backend.clone();
        let base = relay_base_url();
        backend.spawn(async move {
            run_relay_loop(generation, base, host, pair, tx, wake, cancel_rx).await;
        });
    }

    fn stop_relay_worker(&mut self) {
        self.relay_gen = self.relay_gen.wrapping_add(1);
        if let Some(tx) = self.relay_cancel.take() {
            let _ = tx.send(());
        }
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        self.cancel_pairing();
        self.stop_relay_worker();
    }
}

async fn connect_ws(ws_url: &str, bearer: Option<&str>) -> anyhow::Result<tokio_tungstenite::WebSocketStream<tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>>> {
    let parsed = url::Url::parse(ws_url)?;
    let host = parsed.host_str().unwrap_or_default().to_owned();
    let port = parsed.port_or_known_default().unwrap_or(443);
    let tcp = crate::proxy::connect(&host, port).await?;
    let mut req = ws_url.into_client_request()?;
    if let Some(token) = bearer {
        req.headers_mut().insert(AUTHORIZATION, HeaderValue::from_str(&format!("Bearer {token}"))?);
    }
    let (ws, _) = tokio_tungstenite::client_async_tls(req, tcp).await?;
    Ok(ws)
}

async fn run_pairing(
    generation: u64,
    base: String,
    host: HostCreds,
    events: Sender<Event>,
    wake: crate::backend::Backend,
    mut cancel: oneshot::Receiver<()>,
) {
    let emit = |ev: Event| {
        let _ = events.send(ev);
        wake.wake();
    };

    for attempt in 0..3 {
        let Ok(session_code) = random_code(4) else {
            emit(Event::PairingEnded { generation, err: Some(crate::tr!("discord-ios-error-connect").to_owned()) });
            return;
        };
        let Ok(pin) = random_code(4) else {
            emit(Event::PairingEnded { generation, err: Some(crate::tr!("discord-ios-error-connect").to_owned()) });
            return;
        };
        let Ok(salt) = random_bytes::<16>() else {
            emit(Event::PairingEnded { generation, err: Some(crate::tr!("discord-ios-error-connect").to_owned()) });
            return;
        };
        let Ok(b_bytes) = random_bytes::<32>() else {
            emit(Event::PairingEnded { generation, err: Some(crate::tr!("discord-ios-error-connect").to_owned()) });
            return;
        };
        let Some(srp) = srp_server_begin(&session_code, &pin, salt, b_bytes) else {
            continue;
        };
        let Some(ws_url) = to_ws_url(&base, &format!("/v1/pair/host?code={session_code}")) else {
            emit(Event::PairingEnded { generation, err: Some(crate::tr!("discord-ios-error-connect").to_owned()) });
            return;
        };

        let ws = match tokio::select! {
            _ = &mut cancel => return,
            r = tokio::time::timeout(Duration::from_secs(10), connect_ws(&ws_url, None)) => r,
        } {
            Ok(Ok(ws)) => ws,
            _ => {
                emit(Event::PairingEnded { generation, err: Some(crate::tr!("discord-ios-error-connect").to_owned()) });
                return;
            }
        };

        let (mut ws_tx, mut ws_rx) = ws.split();
        let reg = serde_json::json!({
            "t": "register",
            "pc_host_id": host.pc_host_id,
            "pc_host_secret": host.pc_host_secret,
            "session_code": session_code,
            "salt": URL_SAFE_NO_PAD.encode(srp.salt),
            "B": URL_SAFE_NO_PAD.encode(srp.b_pub_pad),
        });
        if ws_tx.send(Message::text(reg.to_string())).await.is_err() {
            emit(Event::PairingEnded { generation, err: Some(crate::tr!("discord-ios-error-connect").to_owned()) });
            return;
        }

        let mut pending_pair: Option<PairCreds> = None;
        let mut keepalive = tokio::time::interval(Duration::from_secs(25));
        keepalive.tick().await;
        let mut retry_code = false;

        loop {
            tokio::select! {
                _ = &mut cancel => {
                    let _ = ws_tx.close().await;
                    return;
                }
                _ = keepalive.tick() => {
                    if ws_tx.send(Message::text("ping")).await.is_err() {
                        emit(Event::PairingEnded { generation, err: Some(crate::tr!("discord-ios-error-connect").to_owned()) });
                        return;
                    }
                }
                msg = ws_rx.next() => {
                    let text = match msg {
                        Some(Ok(Message::Text(t))) => t,
                        Some(Ok(Message::Close(_))) | None => {
                            if !retry_code {
                                emit(Event::PairingEnded { generation, err: Some(crate::tr!("discord-ios-error-connect").to_owned()) });
                            }
                            break;
                        }
                        Some(Ok(_)) => continue,
                        Some(Err(_)) => {
                            emit(Event::PairingEnded { generation, err: Some(crate::tr!("discord-ios-error-connect").to_owned()) });
                            return;
                        }
                    };
                    if text.as_str() == "pong" {
                        continue;
                    }
                    let Ok(v) = serde_json::from_str::<serde_json::Value>(&text) else {
                        continue;
                    };
                    match v["t"].as_str().unwrap_or_default() {
                        "registered" => {
                            let ttl_ms = v["expires_in_ms"].as_u64().unwrap_or(300_000);
                            let code_display = format!("{session_code}-{pin}");
                            let qr_url = format!("kotone://app/discord-pair?c={code_display}");
                            emit(Event::PairingReady {
                                generation,
                                code: code_display,
                                qr_url,
                                expires_at: Instant::now() + Duration::from_millis(ttl_ms),
                            });
                        }
                        "exchange" => {
                            let a_ok = v["A"].as_str().and_then(|s| URL_SAFE_NO_PAD.decode(s).ok());
                            let m1_ok = v["M1"].as_str().and_then(|s| URL_SAFE_NO_PAD.decode(s).ok());
                            let verified = match (a_ok, m1_ok) {
                                (Some(a_vec), Some(m1_vec)) => {
                                    let a_arr: Option<[u8; SRP_LEN]> = a_vec.clone().try_into().ok();
                                    let m1_arr: Option<[u8; 32]> = m1_vec.clone().try_into().ok();
                                    match (a_arr, m1_arr, srp_server_verify(&srp, &a_vec, &m1_vec)) {
                                        (Some(a_pad), Some(m1), Some(derived)) => Some((a_pad, m1, derived)),
                                        _ => None,
                                    }
                                }
                                _ => None,
                            };
                            if let Some((a_pad, m1, derived)) = verified {
                                let pair_id = uuid::Uuid::new_v4().to_string();
                                let Ok(phone_tok_bytes) = random_bytes::<32>() else {
                                    let _ = ws_tx.send(Message::text(r#"{"t":"reject"}"#)).await;
                                    continue;
                                };
                                let phone_token = URL_SAFE_NO_PAD.encode(phone_tok_bytes);
                                let phone_token_hash = sha256_hex(phone_token.as_bytes());
                                let Ok(wrap_nonce) = random_bytes::<12>() else {
                                    let _ = ws_tx.send(Message::text(r#"{"t":"reject"}"#)).await;
                                    continue;
                                };
                                match wrap_pair_credentials(
                                    &derived,
                                    &session_code,
                                    &a_pad,
                                    &m1,
                                    &wrap_nonce,
                                    &host.pc_host_id,
                                    &pair_id,
                                    &phone_token,
                                ) {
                                    Ok((wrap_ct, m2)) => {
                                        pending_pair = Some(PairCreds {
                                            pair_id: pair_id.clone(),
                                            e2ee_key: URL_SAFE_NO_PAD.encode(derived.e2ee_key),
                                        });
                                        let accept = serde_json::json!({
                                            "t": "accept",
                                            "pair_id": pair_id,
                                            "phone_token_hash": phone_token_hash,
                                            "M2": URL_SAFE_NO_PAD.encode(m2),
                                            "wrap_nonce": URL_SAFE_NO_PAD.encode(wrap_nonce),
                                            "wrap_ct": URL_SAFE_NO_PAD.encode(wrap_ct),
                                        });
                                        let _ = ws_tx.send(Message::text(accept.to_string())).await;
                                    }
                                    Err(_) => {
                                        let _ = ws_tx.send(Message::text(r#"{"t":"reject"}"#)).await;
                                    }
                                }
                            } else {
                                let _ = ws_tx.send(Message::text(r#"{"t":"reject"}"#)).await;
                            }
                        }
                        "committed" => {
                            if let Some(creds) = pending_pair.take() {
                                emit(Event::Paired { generation, creds });
                            } else {
                                emit(Event::PairingEnded { generation, err: None });
                            }
                            let _ = ws_tx.close().await;
                            return;
                        }
                        "cancelled" => {
                            let reason = v["reason"].as_str().unwrap_or_default();
                            let msg = match reason {
                                "expired" => Some(crate::tr!("discord-ios-error-expired").to_owned()),
                                "too_many_attempts" => Some(crate::tr!("discord-ios-error-attempts").to_owned()),
                                "replaced" => None,
                                _ => Some(crate::tr!("discord-ios-error-connect").to_owned()),
                            };
                            emit(Event::PairingEnded { generation, err: msg });
                            return;
                        }
                        "error" => {
                            let code = v["code"].as_str().unwrap_or_default();
                            if code == "code_taken" && attempt + 1 < 3 {
                                retry_code = true;
                                break;
                            }
                            let msg = if code == "rate_limited" {
                                crate::tr!("discord-ios-error-rate-limited").to_owned()
                            } else {
                                crate::tr!("discord-ios-error-connect").to_owned()
                            };
                            emit(Event::PairingEnded { generation, err: Some(msg) });
                            return;
                        }
                        _ => {}
                    }
                }
            }
        }
        if !retry_code {
            return;
        }
    }
    emit(Event::PairingEnded { generation, err: Some(crate::tr!("discord-ios-error-connect").to_owned()) });
}

async fn run_relay_loop(
    generation: u64,
    base: String,
    host: HostCreds,
    pair: PairCreds,
    events: Sender<Event>,
    wake: crate::backend::Backend,
    mut cancel: oneshot::Receiver<()>,
) {
    let Some(e2ee_key) = pair.key_bytes() else {
        return;
    };
    let Some(ws_url) = to_ws_url(&base, &format!("/v1/hosts/{}/pc?pair_id={}", host.pc_host_id, pair.pair_id)) else {
        return;
    };
    let emit = |ev: Event| {
        let _ = events.send(ev);
        wake.wake();
    };

    let mut backoff_secs = 2u64;
    let mut last_seq = 0u64;

    loop {
        let started = Instant::now();
        let conn_res = tokio::select! {
            _ = &mut cancel => return,
            r = tokio::time::timeout(Duration::from_secs(10), connect_ws(&ws_url, Some(&host.pc_host_secret))) => r,
        };

        let ws = match conn_res {
            Ok(Ok(ws)) => ws,
            Ok(Err(e)) => {
                if let Some(tokio_tungstenite::tungstenite::Error::Http(resp)) =
                    e.downcast_ref::<tokio_tungstenite::tungstenite::Error>()
                    && resp.status().as_u16() == 410
                {
                    emit(Event::Revoked(generation));
                    return;
                }
                emit(Event::RelayDisconnected(generation));
                tokio::select! {
                    _ = &mut cancel => return,
                    _ = tokio::time::sleep(Duration::from_secs(backoff_secs)) => {}
                }
                backoff_secs = (backoff_secs * 2).min(30);
                continue;
            }
            Err(_) => {
                emit(Event::RelayDisconnected(generation));
                tokio::select! {
                    _ = &mut cancel => return,
                    _ = tokio::time::sleep(Duration::from_secs(backoff_secs)) => {}
                }
                backoff_secs = (backoff_secs * 2).min(30);
                continue;
            }
        };

        let (mut ws_tx, mut ws_rx) = ws.split();
        let mut keepalive = tokio::time::interval(Duration::from_secs(25));
        keepalive.tick().await;
        let mut last_rx = Instant::now();
        let mut expiry_deadline: Option<tokio::time::Instant> = None;
        let mut revoked = false;

        loop {
            let sleep_fut = async {
                match expiry_deadline {
                    Some(deadline) => tokio::time::sleep_until(deadline).await,
                    None => std::future::pending::<()>().await,
                }
            };
            tokio::select! {
                _ = &mut cancel => {
                    let _ = ws_tx.close().await;
                    return;
                }
                _ = sleep_fut => {
                    expiry_deadline = None;
                    emit(Event::Cleared(generation));
                }
                _ = keepalive.tick() => {
                    if last_rx.elapsed() > Duration::from_secs(60) {
                        break;
                    }
                    if ws_tx.send(Message::text("ping")).await.is_err() {
                        break;
                    }
                }
                msg = ws_rx.next() => {
                    last_rx = Instant::now();
                    let text = match msg {
                        Some(Ok(Message::Text(t))) => t,
                        Some(Ok(Message::Close(Some(frame)))) if u16::from(frame.code) == 4410 => {
                            revoked = true;
                            break;
                        }
                        Some(Ok(Message::Close(_))) | None | Some(Err(_)) => break,
                        Some(Ok(_)) => continue,
                    };
                    if text.as_str() == "pong" {
                        continue;
                    }
                    let Ok(v) = serde_json::from_str::<serde_json::Value>(&text) else {
                        continue;
                    };
                    match v["t"].as_str().unwrap_or_default() {
                        "ready" => {
                            emit(Event::RelayConnected(generation));
                        }
                        "presence" => {
                            if v["pair_id"].as_str() != Some(pair.pair_id.as_str()) {
                                continue;
                            }
                            let Some(seq) = v["seq"].as_u64() else { continue };
                            if seq <= last_seq {
                                continue;
                            }
                            let Some(age_ms) = v["age_ms"].as_i64() else { continue };
                            let Some(remaining_ttl_ms) = v["remaining_ttl_ms"].as_i64() else { continue };
                            let Some(nonce_vec) = v["nonce"].as_str().and_then(|s| URL_SAFE_NO_PAD.decode(s).ok()) else { continue };
                            let Ok(nonce_arr) = <[u8; 12]>::try_from(nonce_vec) else { continue };
                            let Some(ct) = v["ct"].as_str().and_then(|s| URL_SAFE_NO_PAD.decode(s).ok()) else { continue };
                            let Some(dec) = decrypt_presence(&e2ee_key, &host.pc_host_id, &pair.pair_id, seq, &nonce_arr, &ct) else {
                                continue;
                            };
                            last_seq = seq;
                            let pc_now_ms = crate::unix_ms() as i64;
                            if let Some(phone) = build_phone_presence(&dec, age_ms, remaining_ttl_ms, pc_now_ms) {
                                let wait_ms = (phone.expires_at_ms - pc_now_ms).max(0) as u64;
                                expiry_deadline = Some(tokio::time::Instant::now() + Duration::from_millis(wait_ms));
                                emit(Event::Presence { generation, presence: phone });
                            } else {
                                expiry_deadline = None;
                                emit(Event::Cleared(generation));
                            }
                        }
                        "clear" => {
                            expiry_deadline = None;
                            emit(Event::Cleared(generation));
                        }
                        "revoked" => {
                            revoked = true;
                            break;
                        }
                        _ => {}
                    }
                }
            }
        }

        if revoked {
            emit(Event::Revoked(generation));
            return;
        }
        if started.elapsed() > Duration::from_secs(60) {
            backoff_secs = 2;
        }
        emit(Event::RelayDisconnected(generation));
        tokio::select! {
            _ = &mut cancel => return,
            _ = tokio::time::sleep(Duration::from_secs(backoff_secs)) => {}
        }
        backoff_secs = (backoff_secs * 2).min(30);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct TestClientOut {
        a_pad: [u8; SRP_LEN],
        m1: [u8; 32],
        k_srp: [u8; 64],
        wrap_key: [u8; 32],
        e2ee_key: [u8; 32],
    }

    fn srp_client_for_test(
        session_code: &str,
        pin: &str,
        salt: [u8; 16],
        b_pub_pad: &[u8; SRP_LEN],
        a_bytes: [u8; 32],
    ) -> TestClientOut {
        let grp = &*GROUP;
        let a = BigUint::from_bytes_be(&a_bytes);
        let a_pub = grp.g.modpow(&a, &grp.n);
        let a_pad = pad_384(&a_pub);
        let b_pub = BigUint::from_bytes_be(b_pub_pad);
        let u = BigUint::from_bytes_be(&sha512(&[&a_pad, b_pub_pad]));
        let x = srp_x(&salt, session_code, pin);
        let v = grp.g.modpow(&x, &grp.n);
        let kv = (&grp.k * v) % &grp.n;
        let base = (&b_pub + &grp.n - kv) % &grp.n;
        let exp = &a + &u * &x;
        let s = base.modpow(&exp, &grp.n);
        let k_srp = sha512(&[&pad_384(&s)]);
        let m1 = hmac_sha256(&k_srp, &[SRP_M1_PREFIX, session_code.as_bytes(), &salt, &a_pad, b_pub_pad]);

        let hk = Hkdf::<Sha256>::new(Some(&salt), &k_srp);
        let mut wrap_key = [0u8; 32];
        hk.expand(&[HKDF_WRAP_PREFIX, session_code.as_bytes()].concat(), &mut wrap_key).unwrap();
        let mut e2ee_key = [0u8; 32];
        hk.expand(&[HKDF_E2EE_PREFIX, session_code.as_bytes()].concat(), &mut e2ee_key).unwrap();

        TestClientOut { a_pad, m1, k_srp, wrap_key, e2ee_key }
    }

    fn hex(bytes: &[u8]) -> String {
        let mut s = String::with_capacity(bytes.len() * 2);
        for b in bytes {
            use std::fmt::Write as _;
            let _ = write!(&mut s, "{b:02x}");
        }
        s
    }

    /// Deterministic fixed-vector test shared with Dart (`test/features/discord_presence/ios_discord_crypto_test.dart`).
    #[test]
    fn fixed_vector_srp_hkdf_and_presence_aead_round_trip() {
        let session_code = "AB23";
        let pin = "CD45";
        let salt = [0x11u8; 16];
        let b_bytes = [0x22u8; 32];
        let a_bytes = [0x33u8; 32];
        let wrap_nonce = [0x44u8; 12];
        let pc_host_id = "11111111-1111-4111-8111-111111111111";
        let pair_id = "22222222-2222-4222-8222-222222222222";
        let phone_token = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";

        let server = srp_server_begin(session_code, pin, salt, b_bytes).unwrap();
        let client = srp_client_for_test(session_code, pin, salt, &server.b_pub_pad, a_bytes);

        let derived = srp_server_verify(&server, &client.a_pad, &client.m1).unwrap();
        assert_eq!(derived.k_srp, client.k_srp);
        assert_eq!(derived.wrap_key, client.wrap_key);
        assert_eq!(derived.e2ee_key, client.e2ee_key);

        // Wrong PIN fails M1 verification.
        let bad = srp_client_for_test(session_code, "ZZ99", salt, &server.b_pub_pad, a_bytes);
        assert!(srp_server_verify(&server, &bad.a_pad, &bad.m1).is_none());

        // Zero / out-of-range A rejected.
        assert!(srp_server_verify(&server, &[0u8; SRP_LEN], &client.m1).is_none());
        assert!(srp_server_verify(&server, &pad_384(&GROUP.n), &client.m1).is_none());

        let (wrap_ct, m2) = wrap_pair_credentials(
            &derived,
            session_code,
            &client.a_pad,
            &client.m1,
            &wrap_nonce,
            pc_host_id,
            pair_id,
            phone_token,
        )
        .unwrap();

        // Client verifies M2 and decrypts wrapped credentials.
        let expected_m2 = hmac_sha256(
            &client.k_srp,
            &[SRP_M2_PREFIX, session_code.as_bytes(), &client.a_pad, &client.m1, &wrap_nonce, &wrap_ct],
        );
        assert_eq!(m2, expected_m2);
        let wrap_aad = [HKDF_WRAP_PREFIX, session_code.as_bytes()].concat();
        let plain = ChaCha20Poly1305::new((&client.wrap_key).into())
            .decrypt((&wrap_nonce).into(), Payload { msg: &wrap_ct, aad: &wrap_aad })
            .unwrap();
        let unwrapped: WrappedCredentials<'_> = serde_json::from_slice(&plain).unwrap();
        assert_eq!(unwrapped.pc_host_id, pc_host_id);
        assert_eq!(unwrapped.pair_id, pair_id);
        assert_eq!(unwrapped.phone_token, phone_token);

        // Presence AEAD round-trip with deterministic seq-bound nonce.
        let seq = 1_766_700_000_001u64;
        let nonce = presence_nonce(seq);
        assert_eq!(nonce[0..4], [0, 0, 0, 0]);
        assert_eq!(nonce[4..12], seq.to_be_bytes());
        let payload = DecryptedPresence {
            v: 1,
            active: true,
            title: "Night Dancer".into(),
            artist: "imase".into(),
            album: Some("BONSAI".into()),
            artwork_url: Some("https://lh3.googleusercontent.com/cover=w544-h544".into()),
            position_ms: 42_000,
            duration_ms: 210_000,
        };
        let p_bytes = serde_json::to_vec(&payload).unwrap();
        let p_aad = format!("kotone-discord-presence-v1|{pc_host_id}|{pair_id}|{seq}");
        let p_ct = ChaCha20Poly1305::new((&client.e2ee_key).into())
            .encrypt((&nonce).into(), Payload { msg: &p_bytes, aad: p_aad.as_bytes() })
            .unwrap();

        let dec = decrypt_presence(&derived.e2ee_key, pc_host_id, pair_id, seq, &nonce, &p_ct).unwrap();
        assert_eq!(dec, payload);

        // Wrong seq (replay/mismatch) or tampered nonce rejected.
        assert!(decrypt_presence(&derived.e2ee_key, pc_host_id, pair_id, seq + 1, &nonce, &p_ct).is_none());
        let mut bad_nonce = nonce;
        bad_nonce[0] = 1;
        assert!(decrypt_presence(&derived.e2ee_key, pc_host_id, pair_id, seq, &bad_nonce, &p_ct).is_none());

        // Locked cross-platform deterministic test vectors (mirrored byte-for-byte in Dart).
        assert_eq!(hex(&sha256_bytes(&pad_384(&GROUP.k))), "71c31d8f1b21f90668b67850a1aab87bbd8962c6f539e986d3fdad57ab020f5e");
        assert_eq!(hex(&sha256_bytes(&server.b_pub_pad)), "d4e756dc4a5a06f07ecdc7b7f8da3f82bfc602a43d89c44b3870f1985c29201b");
        assert_eq!(hex(&sha256_bytes(&client.a_pad)), "da540d4708d56eb2b124d9de2065dccb02234007dba0a790248023f233520b64");
        assert_eq!(hex(&client.m1), "08e1696fd7ec8571aa7122686f5dfba3c65380cbbddfa775a3a7a30eddd74cb6");
        assert_eq!(hex(&derived.wrap_key), "c29492744fbc1f23e4cf3a68606e56ee3970b123215406f3e0934d46d3c4dfb1");
        assert_eq!(hex(&derived.e2ee_key), "d26db6e0cab1b32776176422546306f0c304d1000ca83cb313fc50af1cea0596");
        assert_eq!(hex(&m2), "12a00270267145896af0d2614a52f3218c69c9d9fa4cd034ebfc74f51cf5f8db");
        assert_eq!(hex(&wrap_ct), "733062b84362bf3bf955b136831dfac1d13f7edd3c27ee565f799a6b23e5fda76592ad7c487a786a17dbc24e30561dbd8b5f532d788006a7c05b7991ccd0b5cd6f03b81d28dcaaaefd2a26c66de3540ac4e1e210fc44d620d6441b671d8ab785c9c9685cd09bf70ca1b4f0957f598cfa9fd6f0aa9ce7c4bd0007d9c6dd948d6d2b68bba8ec327a3c922a81bf6a8b45200f19888d08f960bf78c027db9ae6760e744be6eb40a65cdcb729321d0b435e8436d3");
        assert_eq!(hex(&p_ct), "7cb25e043f319da29a3a8f3d95c520eafa72d611ca6259f562c6b6203b447fb1df7d4fcb136845161795b0c39c5f7d8dd07441af5d03bc86622c599c638b7ac5dee49bad9231d8bb752f73a4844d1a73569b9f7314200277eba2abfcad06978bbcf4a26022c34c51089c37000254eed077cfe2f3a2b234b3e7ccf441b6faa209a226b507766d5506a4d12dd7a8e23dea25fc60453e8c333d4a331e2f99f4cf91cbac6c102d04592a1f7c394056fcedf86df3ecf0f39ff08610b6cbf8b2dc4e52009883ae895ff9e9c7");
    }

    fn sha256_bytes(b: &[u8]) -> [u8; 32] {
        Sha256::digest(b).into()
    }

    #[test]
    fn phone_presence_expiry_honors_age_ms_remaining_ttl_and_unknown_duration() {
        let base = DecryptedPresence {
            v: 1,
            active: true,
            title: "Song".into(),
            artist: "Artist".into(),
            album: Some("Album".into()),
            artwork_url: Some("https://lh3.googleusercontent.com/x".into()),
            position_ms: 10_000,
            duration_ms: 200_000,
        };
        let pc_now = 1_000_000;

        // Reconnect at age_ms=89_000 -> remaining TTL is ONLY 1_000ms (never another 90s!).
        let ph = build_phone_presence(&base, 89_000, 1_000, pc_now).unwrap();
        assert_eq!(ph.start_ms, pc_now - 10_000 - 89_000);
        assert_eq!(ph.end_ms, Some(ph.start_ms + 200_000));
        assert_eq!(ph.expires_at_ms, pc_now + 1_000);

        // age_ms >= 90_000 is rejected immediately.
        assert!(build_phone_presence(&base, 90_000, 0, pc_now).is_none());
        assert!(build_phone_presence(&base, 90_000, 1000, pc_now).is_none());

        // Song ending in 5s expires at end_ms + 15s (20s < 90s).
        let near_end = DecryptedPresence { position_ms: 195_000, ..base.clone() };
        let ph2 = build_phone_presence(&near_end, 0, 90_000, pc_now).unwrap();
        assert_eq!(ph2.expires_at_ms, pc_now + 20_000);

        // Unknown duration (duration_ms == 0): end_ms is None, bounded solely by remaining TTL.
        let unknown_dur = DecryptedPresence { duration_ms: 0, ..base.clone() };
        let ph3 = build_phone_presence(&unknown_dur, 30_000, 60_000, pc_now).unwrap();
        assert_eq!(ph3.end_ms, None);
        assert_eq!(ph3.expires_at_ms, pc_now + 60_000);

        // Inactive payload clears immediately.
        let paused = DecryptedPresence { active: false, ..base };
        assert!(build_phone_presence(&paused, 0, 90_000, pc_now).is_none());
    }

    #[test]
    fn relay_url_validation_allows_https_and_loopback_http_only() {
        assert!(is_allowed_relay_url("https://presence.kotone.hisameria.com"));
        assert!(is_allowed_relay_url("http://127.0.0.1:8787"));
        assert!(is_allowed_relay_url("http://localhost:8787"));
        assert!(!is_allowed_relay_url("http://presence.kotone.hisameria.com"));
        assert!(!is_allowed_relay_url("ftp://example.com"));
        assert!(!is_allowed_relay_url("not-a-url"));
    }
}
