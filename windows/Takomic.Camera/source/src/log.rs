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
    let open = |p: &PathBuf| std::fs::OpenOptions::new().create(true).append(true).open(p);
    // Sandboxed clients (the Camera app runs in an AppContainer) cannot write
    // to ProgramData; fall back to their own temp folder.
    let file = log_path()
        .and_then(|p| open(p).ok())
        .or_else(|| open(&std::env::temp_dir().join("TakomicCamera.log")).ok());
    if let Some(mut f) = file {
        let _ = f.write_all(line.as_bytes());
    }
}

/// Describes a KS property/method/event request for the log.
pub fn ks(kind: &str, who: &str, id: *const windows::Win32::Media::KernelStreaming::KSIDENTIFIER) {
    if id.is_null() {
        write(&format!("{who}::{kind} (null)"));
        return;
    }
    let k = unsafe { (*id).Anonymous.Anonymous };
    write(&format!("{who}::{kind} set {:?} id {} flags {:#x}", k.Set, k.Id, k.Flags));
}
