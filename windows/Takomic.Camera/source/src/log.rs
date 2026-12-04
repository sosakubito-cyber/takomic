//! Tiny file logger.
//!
//! Several processes load the source (Frame Server, Frame Server Monitor, the
//! control app, sometimes the camera client), so each line carries the process
//! id and exe name. Lines go to `%ProgramData%\TakomicCamera\camera.log` only
//! when that folder exists (the install script creates it), and always to
//! `OutputDebugString`.

use std::io::Write;
use std::path::PathBuf;
use std::sync::OnceLock;
use std::time::{SystemTime, UNIX_EPOCH};

use windows::Win32::System::Diagnostics::Debug::OutputDebugStringW;
use windows_core::PCWSTR;

fn log_path() -> Option<&'static PathBuf> {
    static PATH: OnceLock<Option<PathBuf>> = OnceLock::new();
    PATH.get_or_init(|| {
        let base = std::env::var_os("ProgramData")?;
        let dir = PathBuf::from(base).join("TakomicCamera");
        dir.is_dir().then(|| dir.join("camera.log"))
    })
    .as_ref()
}

fn process_tag() -> &'static str {
    static TAG: OnceLock<String> = OnceLock::new();
    TAG.get_or_init(|| {
        let exe = std::env::current_exe()
            .ok()
            .and_then(|p| p.file_name().map(|n| n.to_string_lossy().into_owned()))
            .unwrap_or_else(|| "?".into());
        format!("{}:{}", std::process::id(), exe)
    })
}

pub fn write(msg: &str) {
    let ms = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis())
        .unwrap_or(0);
    let line = format!("{ms} [{}] {msg}\r\n", process_tag());
    let w: Vec<u16> = format!("TakomicCamera: {line}")
        .encode_utf16()
        .chain(Some(0))
        .collect();
    unsafe { OutputDebugStringW(PCWSTR(w.as_ptr())) };
    if let Some(path) = log_path() {
        if let Ok(mut f) = std::fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(path)
        {
            let _ = f.write_all(line.as_bytes());
        }
    }
}
