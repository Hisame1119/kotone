//! Discord community invite configuration (single spot for the PC surface).
//!
//! Keep this identical to the Flutter and site configuration values. An
//! empty, whitespace-only, or malformed value hides the entry; no
//! placeholder URL is ever shown or opened.

/// The configured invite URL.
pub const DISCORD_INVITE_URL: &str = "https://discord.gg/Jub7ESkBsH";

/// Validates a Discord invite URL against the shared spec used on every
/// surface and returns the trimmed URL to open, or `None` when the entry
/// must stay hidden.
///
/// Accepted: `https://discord.gg/<code>` and
/// `https://discord.com/invite/<code>` (`www.` allowed for discord.com),
/// with a non-empty code. Rejected: other schemes or hosts, userinfo,
/// explicit ports, query strings, and fragments.
pub fn valid_discord_invite_url(raw: &str) -> Option<&str> {
    let trimmed = raw.trim();
    let rest = trimmed.strip_prefix("https://")?;
    if rest.contains(['?', '#', '@']) {
        return None;
    }
    let (host, path) = rest.split_once('/')?;
    if host.contains(':') {
        return None;
    }
    let segments: Vec<&str> = path.split('/').collect();
    let host = host.to_ascii_lowercase();
    let valid = match host.as_str() {
        "discord.gg" => segments.len() == 1 && !segments[0].is_empty(),
        "discord.com" | "www.discord.com" => {
            segments.len() == 2 && segments[0] == "invite" && !segments[1].is_empty()
        }
        _ => false,
    };
    let code = segments[segments.len() - 1];
    let valid = valid
        && !code.is_empty()
        && code.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_');
    valid.then_some(trimmed)
}

/// The configured invite URL, when it passes the shared validator.
pub fn discord_invite_url() -> Option<&'static str> {
    valid_discord_invite_url(DISCORD_INVITE_URL)
}

/// Opens the invite URL in the system browser. A spawn failure is returned
/// so the caller can report it instead of failing silently.
pub fn open_discord_invite(url: &str) -> std::io::Result<()> {
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        // `start` is a cmd builtin; the empty title keeps a quoted URL from
        // being taken as the window title. CREATE_NO_WINDOW avoids a flash.
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        std::process::Command::new("cmd")
            .args(["/C", "start", "", url])
            .creation_flags(CREATE_NO_WINDOW)
            .spawn()?;
        Ok(())
    }
    #[cfg(target_os = "macos")]
    {
        std::process::Command::new("open").arg(url).spawn()?;
        Ok(())
    }
    #[cfg(all(unix, not(target_os = "macos")))]
    {
        crate::open::url(url)
    }
    #[cfg(not(any(windows, unix)))]
    {
        let _ = url;
        Err(std::io::Error::new(
            std::io::ErrorKind::Unsupported,
            "no system browser opener on this platform",
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn configured_invite_url_is_valid() {
        assert_eq!(discord_invite_url(), Some(DISCORD_INVITE_URL));
    }

    #[test]
    fn accepts_the_shared_valid_forms() {
        for raw in [
            "https://discord.gg/abc123",
            "https://discord.com/invite/abc123",
            "https://www.discord.com/invite/abc123",
        ] {
            assert_eq!(valid_discord_invite_url(raw), Some(raw), "{raw}");
        }
        assert_eq!(
            valid_discord_invite_url("  https://discord.gg/abc123  "),
            Some("https://discord.gg/abc123")
        );
    }

    #[test]
    fn rejects_empty_whitespace_and_malformed_values() {
        for raw in [
            "",
            "   ",
            "not a url",
            "http://discord.gg/abc123",
            "https://example.com/abc123",
            "https://discord.gg/",
            "https://discord.gg",
            "https://discord.com/abc123",
            "https://discord.com/invite/",
            "https://discord.gg/a/b",
            "https://discord.gg/abc&calc",
            "https://user@discord.gg/abc123",
            "https://discord.gg:8443/abc123",
            "https://discord.gg/abc123?x=1",
            "https://discord.gg/abc123#frag",
        ] {
            assert_eq!(valid_discord_invite_url(raw), None, "{raw}");
        }
    }
}
