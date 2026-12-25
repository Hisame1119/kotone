# Windows installer

`kotone.iss` builds the Windows installer with **Inno Setup 6.7.1**, the version CI requires.

```powershell
cargo build --release --manifest-path pc/Cargo.toml
iscc pc/installer/kotone.iss            # kotone-setup-<version>.exe

cargo build --release --target aarch64-pc-windows-msvc --manifest-path pc/Cargo.toml
iscc /DArm64 pc/installer/kotone.iss    # kotone-setup-<version>-arm64.exe
```

`/DAppVersion=<version>` sets the version and `/DBinDir=<folder>` packages an executable from
another folder. Both installers are written to `pc/installer/Output/`.

## Languages

The wizard opens in Windows' display language. When that language isn't offered, the user picks
one from a list that starts on English, the fallback.

| App locale | Installer language | Message file |
| :--- | :--- | :--- |
| `en-US` | `en` | Inno Setup: `Default.isl` |
| `ar` | `ar` | Inno Setup: `Arabic.isl` |
| `de-DE` | `de` | Inno Setup: `German.isl` |
| `es-ES` | `es` | Inno Setup: `Spanish.isl` |
| `fr-FR` | `fr` | Inno Setup: `French.isl` |
| `he-IL` | `he` | Inno Setup: `Hebrew.isl` |
| `it-IT` | `it` | Inno Setup: `Italian.isl` |
| `ja-JP` | `ja` | Inno Setup: `Japanese.isl` |
| `ko-KR` | `ko` | Inno Setup: `Korean.isl` |
| `nl-NL` | `nl` | Inno Setup: `Dutch.isl` |
| `pl-PL` | `pl` | Inno Setup: `Polish.isl` |
| `pt-BR` | `ptbr` | Inno Setup: `BrazilianPortuguese.isl` |
| `pt-PT` | `pt` | Inno Setup: `Portuguese.isl` |
| `ru-RU` | `ru` | Inno Setup: `Russian.isl` |
| `th-TH` | `th` | Inno Setup: `Thai.isl` |
| `tr-TR` | `tr` | Inno Setup: `Turkish.isl` |
| `uk-UA` | `uk` | Inno Setup: `Ukrainian.isl` |
| `vi-VN` | `vi` | `languages/Vietnamese.isl` |
| `zh-CN` | `zhcn` | `languages/ChineseSimplified.isl` |
| `zh-TW` | `zhtw` | `languages/ChineseTraditional.isl` |
| `hi-IN` | `en` | fallback: the upstream Hindi file lacks 66 of the 289 messages |
| `id-ID` | `en` | fallback: the upstream Indonesian file lacks 19 messages |
| `ro-RO` | `en` | fallback: the upstream Romanian file lacks 23 messages |

Kotone's own texts, the usage notes and the message for the wrong processor, are in `messages.iss`,
in all 20 languages. The GPL-3.0 text is always shown in its original English.

The three files in `languages/` come from [`jrsoftware/issrc`](https://github.com/jrsoftware/issrc)
(`LICENSE-innosetup.txt`). Their text is unchanged; only a UTF-8 BOM was added and line endings
were normalized.

- `ChineseSimplified.isl`, `ChineseTraditional.isl`: `Files/Languages/` at `e2d124f741fcc2c4dcd93371ca4b15f38f37ef12`
- `Vietnamese.isl`: `Files/Languages/Unofficial/` at tag `is-6_7_1`

To add a language, add it to `[Languages]` in `kotone.iss`, to every block of `messages.iss` and to
the table above, then run the checks.

## Images

`generate_assets.py` draws the icon (`pc/assets/icon/kotone.ico`, `kotone.png`) and the wizard
images (`assets/`) from the shared icon master in `tool/icon_variants/`:

```bash
uv run --no-project --with pillow --with resvg-py python pc/installer/generate_assets.py
```

To regenerate all 72 app icon variants, Discord badges, and default branding icon at once:

```bash
uv run --no-project --with pillow --with resvg-py python pc/scripts/generate_app_icons.py
```

`pc/assets/icon/icon.ico` is kept for the legacy Classic (Note Line) Rose option in
`pc/src/appicon.rs` and is not the app's default icon.

## Checks

```bash
python pc/installer/verify_installer.py --inno-dir "C:/Program Files (x86)/Inno Setup 6"
```

Checks the script, the languages, the images and the Linux packaging in `pc/linux/`. On Linux it
also runs `install.sh` in a throwaway home. CI runs it on Linux and Windows.
