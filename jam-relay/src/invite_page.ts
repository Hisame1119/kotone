import { DEFAULT_DOWNLOAD_URL, JamRuntimeHooks, normalizeRoomCode } from "./types.js";

export type InviteLang = "ja" | "en";
export type InvitePlatform = "desktop" | "mobile" | "macos";

export function detectInviteLanguage(acceptLanguage: string | null): InviteLang {
  if (!acceptLanguage) return "en";
  let bestJa = -1;
  let bestEn = -1;
  for (const part of acceptLanguage.split(",")) {
    const trimmed = part.trim();
    if (!trimmed) continue;
    const [rawTag, ...params] = trimmed.split(";");
    const tag = (rawTag ?? "").trim().toLowerCase();
    let q = 1;
    for (const param of params) {
      const match = /^q\s*=\s*([0-9.]+)$/i.exec(param.trim());
      if (match) {
        const parsed = Number(match[1]);
        if (Number.isFinite(parsed) && parsed >= 0 && parsed <= 1) {
          q = parsed;
        }
      }
    }
    if (q <= 0) continue;
    if (tag === "ja" || tag.startsWith("ja-")) {
      if (q > bestJa) bestJa = q;
    } else if (tag === "en" || tag.startsWith("en-")) {
      if (q > bestEn) bestEn = q;
    }
  }
  return bestJa > bestEn ? "ja" : "en";
}

export function detectInvitePlatform(userAgent: string | null): InvitePlatform {
  const ua = userAgent ?? "";
  if (/iphone|ipad|ipod|android|mobile/i.test(ua)) {
    return "mobile";
  }
  if (/macintosh|mac os x/i.test(ua)) {
    return "macos";
  }
  return "desktop";
}

function escapeHtml(text: string): string {
  return text
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function generateNonce(hooks?: JamRuntimeHooks): string {
  const bytes = hooks?.randomBytes
    ? hooks.randomBytes(16)
    : crypto.getRandomValues(new Uint8Array(16));
  let binary = "";
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]!);
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function securityHeaders(nonce: string): Record<string, string> {
  return {
    "content-type": "text/html; charset=utf-8",
    "cache-control": "no-store",
    "x-content-type-options": "nosniff",
    "x-frame-options": "DENY",
    "referrer-policy": "no-referrer",
    vary: "Accept-Language, User-Agent",
    "content-security-policy":
      `default-src 'none'; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; img-src 'none'; connect-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`,
  };
}

interface CopyStrings {
  htmlLang: string;
  pageTitle: string;
  eyebrow: string;
  heading: string;
  invalidHeading: string;
  invalidBody: string;
  codeLabel: string;
  openButton: string;
  copyButton: string;
  copiedButton: string;
  desktopHint: string;
  mobileNoticeTitle: string;
  mobileNoticeBody: string;
  macosNoticeTitle: string;
  macosNoticeBody: string;
  aboutHeading: string;
  aboutBody: string;
  downloadButton: string;
}

const STRINGS: Record<InviteLang, CopyStrings> = {
  ja: {
    htmlLang: "ja",
    pageTitle: "Kotone — 一緒に聴くへの招待",
    eyebrow: "Kotone PC Edition",
    heading: "一緒に聴くセッションへの招待",
    invalidHeading: "招待リンクが正しくありません",
    invalidBody:
      "ルームコードが見つからないか、形式が正しくありません。ホストから共有された 6 文字のコードまたはリンクを確認してください。",
    codeLabel: "ルームコード",
    openButton: "Kotone で開く",
    copyButton: "コードをコピー",
    copiedButton: "コピーしました",
    desktopHint:
      "Kotone が自動で開かない場合は上のボタンを押すか、コードをコピーして「一緒に聴く」画面へ貼り付けてください。",
    mobileNoticeTitle: "PC 版（Windows / Linux）専用機能です",
    mobileNoticeBody:
      "「一緒に聴く」は現在 Kotone PC 版（Windows / Linux）でご利用いただけます。PC で Kotone を開き、下のルームコードを入力して参加してください。",
    macosNoticeTitle: "コードを手入力して参加してください",
    macosNoticeBody:
      "macOS ではリンクからの自動起動に対応していません。Kotone の「一緒に聴く」画面を開き、下のルームコードを貼り付けて参加してください。",
    aboutHeading: "Kotone をまだお持ちでない場合",
    aboutBody:
      "Kotone は同期歌詞に対応した YouTube Music クライアントです。PC 版をインストールしてログインすると、友達と同じ曲をリアルタイムに同期して聴けます（音声は各自が YouTube から直接再生します）。",
    downloadButton: "Kotone をダウンロード",
  },
  en: {
    htmlLang: "en",
    pageTitle: "Kotone — Listen together invitation",
    eyebrow: "Kotone PC Edition",
    heading: "You're invited to Listen together",
    invalidHeading: "Invalid invitation link",
    invalidBody:
      "The room code is missing or invalid. Please check the 6-character code or link shared by the host.",
    codeLabel: "Room code",
    openButton: "Open in Kotone",
    copyButton: "Copy code",
    copiedButton: "Copied",
    desktopHint:
      "If Kotone does not open automatically, click the button above or copy the code into the Listen together page.",
    mobileNoticeTitle: "Available on Kotone for PC (Windows / Linux)",
    mobileNoticeBody:
      "Listen together is currently available on Kotone PC Edition (Windows / Linux). Open Kotone on your PC and enter the room code below to join.",
    macosNoticeTitle: "Enter the code manually in Kotone",
    macosNoticeBody:
      "Automatic link launch is not supported on macOS. Copy the room code below and paste it on the Listen together page in Kotone.",
    aboutHeading: "Don't have Kotone yet?",
    aboutBody:
      "Kotone is a native YouTube Music client with synchronized lyrics. Install Kotone for PC to listen in sync with friends in real time (each listener streams audio directly from YouTube).",
    downloadButton: "Download Kotone",
  },
};

const STYLES = `
:root {
  color-scheme: dark;
  --bg: #0f0d12;
  --card: #1a1720;
  --border: rgba(255, 255, 255, 0.1);
  --text: #f5f2f8;
  --muted: #b4acc0;
  --accent: #ff6b4a;
  --accent-hover: #ff7f62;
  --surface: rgba(255, 255, 255, 0.06);
  --notice-bg: rgba(255, 107, 74, 0.12);
  --notice-border: rgba(255, 107, 74, 0.35);
}
* { box-sizing: border-box; }
body {
  margin: 0;
  min-height: 100vh;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 24px 16px;
  background: radial-gradient(circle at top, #281722 0%, var(--bg) 60%);
  color: var(--text);
  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Hiragino Sans", "Yu Gothic UI", sans-serif;
  line-height: 1.6;
}
main {
  width: 100%;
  max-width: 520px;
  background: var(--card);
  border: 1px solid var(--border);
  border-radius: 20px;
  padding: 28px 24px;
  box-shadow: 0 24px 60px rgba(0, 0, 0, 0.45);
}
.eyebrow {
  margin: 0 0 6px;
  font-size: 12px;
  font-weight: 700;
  letter-spacing: 0.08em;
  text-transform: uppercase;
  color: var(--accent);
}
h1 {
  margin: 0 0 16px;
  font-size: 24px;
  line-height: 1.3;
}
h2 {
  margin: 0 0 8px;
  font-size: 16px;
}
p {
  margin: 0 0 14px;
  color: var(--muted);
  font-size: 14px;
}
.code-box {
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: 14px;
  padding: 16px;
  text-align: center;
  margin: 18px 0;
}
.code-label {
  display: block;
  font-size: 12px;
  color: var(--muted);
  margin-bottom: 6px;
}
.code-value {
  display: block;
  font-size: 34px;
  font-weight: 800;
  letter-spacing: 0.14em;
  font-variant-numeric: tabular-nums;
  color: var(--text);
}
.actions {
  display: flex;
  flex-wrap: wrap;
  gap: 10px;
  margin: 16px 0;
}
.btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-height: 44px;
  padding: 10px 18px;
  border-radius: 999px;
  font-size: 14px;
  font-weight: 600;
  text-decoration: none;
  cursor: pointer;
  border: 1px solid transparent;
  flex: 1 1 160px;
}
.btn-primary {
  background: var(--accent);
  color: #160a08;
}
.btn-primary:hover {
  background: var(--accent-hover);
}
.btn-secondary {
  background: var(--surface);
  color: var(--text);
  border-color: var(--border);
}
.btn-secondary:hover {
  background: rgba(255, 255, 255, 0.12);
}
.notice {
  background: var(--notice-bg);
  border: 1px solid var(--notice-border);
  border-radius: 12px;
  padding: 12px 14px;
  margin: 16px 0;
}
.notice strong {
  display: block;
  font-size: 14px;
  margin-bottom: 4px;
  color: var(--text);
}
.notice p {
  margin: 0;
  font-size: 13px;
}
.divider {
  border: 0;
  border-top: 1px solid var(--border);
  margin: 22px 0 18px;
}
`;

export function renderInvitePage(
  req: Request,
  rawCode: string | null | undefined,
  hooks?: JamRuntimeHooks,
): Response {
  const lang = detectInviteLanguage(req.headers.get("accept-language"));
  const platform = detectInvitePlatform(req.headers.get("user-agent"));
  const copy = STRINGS[lang];
  const code = normalizeRoomCode(rawCode);
  const nonce = generateNonce(hooks);
  const headers = securityHeaders(nonce);
  const downloadHref = escapeHtml(DEFAULT_DOWNLOAD_URL);

  if (!code) {
    const html = `<!DOCTYPE html>
<html lang="${copy.htmlLang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escapeHtml(copy.pageTitle)}</title>
<style nonce="${nonce}">${STYLES}</style>
</head>
<body>
<main>
  <p class="eyebrow">${escapeHtml(copy.eyebrow)}</p>
  <h1>${escapeHtml(copy.invalidHeading)}</h1>
  <p>${escapeHtml(copy.invalidBody)}</p>
  <hr class="divider">
  <h2>${escapeHtml(copy.aboutHeading)}</h2>
  <p>${escapeHtml(copy.aboutBody)}</p>
  <div class="actions">
    <a class="btn btn-secondary" href="${downloadHref}" rel="noopener noreferrer">${escapeHtml(copy.downloadButton)}</a>
  </div>
</main>
</body>
</html>`;
    return new Response(html, { status: 400, headers });
  }

  const spacedCode = `${code.slice(0, 3)} ${code.slice(3)}`;
  const appUrl = `kotone://jam/${code}`;
  const isDesktop = platform === "desktop";

  let platformBlock = "";
  if (platform === "mobile") {
    platformBlock = `
  <div class="notice">
    <strong>${escapeHtml(copy.mobileNoticeTitle)}</strong>
    <p>${escapeHtml(copy.mobileNoticeBody)}</p>
  </div>`;
  } else if (platform === "macos") {
    platformBlock = `
  <div class="notice">
    <strong>${escapeHtml(copy.macosNoticeTitle)}</strong>
    <p>${escapeHtml(copy.macosNoticeBody)}</p>
  </div>`;
  }

  const openAction = isDesktop
    ? `<a class="btn btn-primary" href="${escapeHtml(appUrl)}">${escapeHtml(copy.openButton)}</a>`
    : "";
  const copyClass = isDesktop ? "btn btn-secondary" : "btn btn-primary";
  const desktopHint = isDesktop ? `<p>${escapeHtml(copy.desktopHint)}</p>` : "";

  const scriptBody = `
(() => {
  const code = ${JSON.stringify(code)};
  const autoLaunch = ${isDesktop ? "true" : "false"};
  const copyBtn = document.getElementById("copy-code");
  const copiedLabel = ${JSON.stringify(copy.copiedButton)};
  const defaultLabel = ${JSON.stringify(copy.copyButton)};
  if (copyBtn) {
    copyBtn.addEventListener("click", async () => {
      try {
        if (navigator.clipboard && navigator.clipboard.writeText) {
          await navigator.clipboard.writeText(code);
        } else {
          const ta = document.createElement("textarea");
          ta.value = code;
          ta.setAttribute("readonly", "");
          ta.style.position = "fixed";
          ta.style.opacity = "0";
          document.body.appendChild(ta);
          ta.select();
          document.execCommand("copy");
          document.body.removeChild(ta);
        }
        copyBtn.textContent = copiedLabel;
        window.setTimeout(() => { copyBtn.textContent = defaultLabel; }, 2000);
      } catch {
        // Ignore clipboard denial.
      }
    });
  }
  if (autoLaunch) {
    window.location.href = "kotone://jam/" + code;
  }
})();
`;

  const html = `<!DOCTYPE html>
<html lang="${copy.htmlLang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escapeHtml(copy.pageTitle)}</title>
<style nonce="${nonce}">${STYLES}</style>
</head>
<body>
<main>
  <p class="eyebrow">${escapeHtml(copy.eyebrow)}</p>
  <h1>${escapeHtml(copy.heading)}</h1>${platformBlock}
  <div class="code-box">
    <span class="code-label">${escapeHtml(copy.codeLabel)}</span>
    <span class="code-value" id="room-code">${escapeHtml(spacedCode)}</span>
  </div>
  <div class="actions">
    ${openAction}
    <button class="${copyClass}" id="copy-code" type="button">${escapeHtml(copy.copyButton)}</button>
  </div>
  ${desktopHint}
  <hr class="divider">
  <h2>${escapeHtml(copy.aboutHeading)}</h2>
  <p>${escapeHtml(copy.aboutBody)}</p>
  <div class="actions">
    <a class="btn btn-secondary" href="${downloadHref}" rel="noopener noreferrer">${escapeHtml(copy.downloadButton)}</a>
  </div>
</main>
<script nonce="${nonce}">${scriptBody}</script>
</body>
</html>`;

  return new Response(html, { status: 200, headers });
}
