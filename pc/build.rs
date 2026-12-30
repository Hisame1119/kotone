// Embed the app icon into the Windows executable (Explorer, taskbar, shortcuts).
fn main() {
    println!("cargo:rerun-if-changed=assets/icon/kotone.ico");
    println!("cargo:rerun-if-env-changed=YTM_VERSION");
    theme_presets();
    locales();
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        if std::env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("msvc") {
            // Export `RTSSHooksCompatibility` from the executable so RTSS can read it.
            println!("cargo:rustc-link-arg=/EXPORT:RTSSHooksCompatibility,DATA");
        }
        let mut resource = winresource::WindowsResource::new();
        resource
            .set_icon("assets/icon/kotone.ico")
            .set_manifest(MANIFEST);
        // The version the app shows (src/update.rs `build_version`): the release
        // workflow's YTM_VERSION, or Cargo.toml's when it is not set. winresource
        // defaults to Cargo.toml's, so only YTM_VERSION needs applying here.
        if let Ok(version) = std::env::var("YTM_VERSION") {
            let version = version.trim();
            if !version.is_empty() {
                let numeric = windows_version(version);
                resource
                    .set("FileVersion", version)
                    .set("ProductVersion", version)
                    .set_version_info(winresource::VersionInfo::FILEVERSION, numeric)
                    .set_version_info(winresource::VersionInfo::PRODUCTVERSION, numeric);
            }
        }
        resource.compile().expect("failed to embed Windows icon");
    }
}

// A version as Windows file information holds it: four 16-bit numbers, from the
// numeric part of a version like `0.2.1` or `0.2.2-nightly.20261230`.
fn windows_version(version: &str) -> u64 {
    let base = version.split(['-', '+']).next().unwrap_or_default();
    let mut parts = [0_u64; 4];
    let mut count = 0;
    for part in base.split('.') {
        assert!(
            count < 4,
            "YTM_VERSION {version:?} is not a valid Windows file version"
        );
        parts[count] = part.parse::<u16>().unwrap_or_else(|_| {
            panic!("YTM_VERSION {version:?} is not a valid Windows file version")
        }) as u64;
        count += 1;
    }
    assert!(
        count > 0 && !base.is_empty(),
        "YTM_VERSION {version:?} is not a valid Windows file version"
    );
    parts[0] << 48 | parts[1] << 32 | parts[2] << 16 | parts[3]
}

// The segment heap returns freed memory to the OS far more readily than the default
// NT heap, which keeps the resident footprint down after bursts (images, JSON).
const MANIFEST: &str = r#"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings>
      <heapType xmlns="http://schemas.microsoft.com/SMI/2020/WindowsSettings">SegmentHeap</heapType>
    </windowsSettings>
  </application>
</assembly>
"#;

// Embed every theme (assets/themes/presets/<id>.json) as a table of id and text.
fn theme_presets() {
    let dir = std::path::Path::new(&std::env::var("CARGO_MANIFEST_DIR").unwrap()).join("assets/themes/presets");
    println!("cargo:rerun-if-changed={}", dir.display());
    let mut entries: Vec<_> = std::fs::read_dir(&dir)
        .map(|rd| rd.filter_map(|e| e.ok()).map(|e| e.path()).filter(|p| p.extension().is_some_and(|x| x == "json")).collect())
        .unwrap_or_default();
    entries.sort();
    let mut out = String::from("&[\n");
    for p in entries {
        println!("cargo:rerun-if-changed={}", p.display());
        let id = p.file_stem().unwrap().to_string_lossy();
        out += &format!("    ({id:?}, include_str!({:?})),\n", p.display().to_string());
    }
    out += "]\n";
    std::fs::write(std::path::Path::new(&std::env::var("OUT_DIR").unwrap()).join("theme_presets.rs"), out).unwrap();
}

// Embed every language's files (locales/<lang>/*.ftl) as a table of language and texts.
// src/i18n.rs reads only the ones a run shows.
fn locales() {
    let dir = std::path::Path::new(&std::env::var("CARGO_MANIFEST_DIR").unwrap()).join("locales");
    println!("cargo:rerun-if-changed={}", dir.display());
    let mut langs: Vec<_> = std::fs::read_dir(&dir).unwrap().filter_map(|e| e.ok()).map(|e| e.path()).filter(|p| p.is_dir()).collect();
    langs.sort();
    let mut out = String::from("&[\n");
    for lang in langs {
        println!("cargo:rerun-if-changed={}", lang.display());
        let mut files: Vec<_> = std::fs::read_dir(&lang).unwrap().filter_map(|e| e.ok()).map(|e| e.path()).filter(|p| p.extension().is_some_and(|x| x == "ftl")).collect();
        files.sort();
        out += &format!("    ({:?}, &[\n", lang.file_name().unwrap().to_string_lossy());
        for p in files {
            println!("cargo:rerun-if-changed={}", p.display());
            out += &format!("        include_str!({:?}),\n", p.display().to_string());
        }
        out += "    ]),\n";
    }
    out += "]\n";
    std::fs::write(std::path::Path::new(&std::env::var("OUT_DIR").unwrap()).join("locales.rs"), out).unwrap();
}
