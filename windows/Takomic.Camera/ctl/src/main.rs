//! takomic-camera: starts and stops the "Takomic Camera" virtual camera.
//!
//! The camera lives as long as this process (session lifetime), so closing the
//! window removes it from Windows.
//!
//!   takomic-camera              start, keep running until Enter or `stop`
//!   takomic-camera --seconds N  start, run for N seconds, then remove
//!   takomic-camera stop         ask a running instance to remove the camera
//!
//! The media source DLL must be installed and registered first
//! (install-camera.cmd, run as administrator).

mod selftest;
mod winrt_test;

use std::io::{BufRead, Write};
use std::time::Duration;

use windows::Win32::Foundation::{CloseHandle, GetLastError, ERROR_ALREADY_EXISTS, HANDLE, WAIT_OBJECT_0};
use windows::Win32::Media::MediaFoundation::{
    MFCreateVirtualCamera, MFShutdown, MFStartup, MFVirtualCameraAccess_CurrentUser,
    MFVirtualCameraLifetime_Session, MFVirtualCameraType_SoftwareCameraSource, MFSTARTUP_FULL,
    MF_VERSION,
};
use windows::Win32::System::Com::{CoInitializeEx, CoUninitialize, COINIT_MULTITHREADED};
use windows::Win32::System::Threading::{
    CreateEventW, CreateMutexW, OpenEventW, SetEvent, WaitForSingleObject, EVENT_MODIFY_STATE,
};
use windows_core::{w, HSTRING};

const FRIENDLY_NAME: &str = "Takomic Camera";
const SOURCE_CLSID: &str = "{1D2C7BDC-028D-41A5-94D9-81A85D185209}";

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let code = match args.first().map(String::as_str) {
        Some("stop") => stop(),
        Some("list") => {
            unsafe {
                let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
                let _ = MFStartup(MF_VERSION, MFSTARTUP_FULL);
            }
            match selftest::list(args.get(1).map(String::as_str)) {
                Ok(()) => 0,
                Err(e) => {
                    eprintln!("list failed: {e} ({:?})", e.code());
                    1
                }
            }
        }
        Some("winrt-enum") => {
            unsafe {
                let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
            }
            match winrt_test::enumerate() {
                Ok(()) => 0,
                Err(e) => {
                    eprintln!("winrt-enum failed: {e} ({:?})", e.code());
                    1
                }
            }
        }
        Some("winrt") => {
            unsafe {
                let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
            }
            let exclusive = args.iter().any(|a| a == "exclusive");
            let gpu = args.iter().any(|a| a == "gpu");
            match winrt_test::run(exclusive, gpu) {
                Ok(()) => 0,
                Err(e) => {
                    eprintln!("winrt test failed: {e} ({:?})", e.code());
                    1
                }
            }
        }
        Some("selftest") => {
            let dll = args.get(1).map(String::as_str).unwrap_or("takomic_camera_source.dll");
            let out = args.get(2).map(String::as_str).unwrap_or(".");
            unsafe {
                let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
                let _ = MFStartup(MF_VERSION, MFSTARTUP_FULL);
            }
            match selftest::run(dll, out) {
                Ok(()) => 0,
                Err(e) => {
                    eprintln!("selftest failed: {e} ({:?})", e.code());
                    1
                }
            }
        }
        Some("--seconds") => {
            let secs = args.get(1).and_then(|s| s.parse().ok()).unwrap_or(30);
            run(Some(Duration::from_secs(secs)))
        }
        Some("-h") | Some("--help") => {
            println!("usage: takomic-camera [--seconds N | stop | list [out-dir] | selftest <dll> <out-dir>]");
            0
        }
        _ => run(None),
    };
    std::process::exit(code);
}

fn stop() -> i32 {
    unsafe {
        match OpenEventW(EVENT_MODIFY_STATE, false, w!("Local\\TakomicCameraStop")) {
            Ok(h) => {
                let _ = SetEvent(h);
                let _ = CloseHandle(h);
                println!("stop requested");
                0
            }
            Err(_) => {
                println!("Takomic Camera is not running");
                1
            }
        }
    }
}

fn run(limit: Option<Duration>) -> i32 {
    unsafe {
        if let Err(e) = CoInitializeEx(None, COINIT_MULTITHREADED).ok() {
            eprintln!("CoInitializeEx failed: {e}");
            return 2;
        }
        if let Err(e) = MFStartup(MF_VERSION, MFSTARTUP_FULL) {
            eprintln!("MFStartup failed: {e}");
            return 2;
        }
        let code = run_camera(limit);
        let _ = MFShutdown();
        CoUninitialize();
        code
    }
}

unsafe fn run_camera(limit: Option<Duration>) -> i32 {
    // One instance only: a second MFCreateVirtualCamera with the same source
    // fails and would leave a window waiting for Enter.
    let _single = match CreateMutexW(None, true, w!("Local\\TakomicCameraSingleInstance")) {
        Ok(h) if GetLastError() != ERROR_ALREADY_EXISTS => h,
        _ => {
            eprintln!("Takomic Camera is already running.");
            return 5;
        }
    };
    let stop_event = match CreateEventW(None, true, false, w!("Local\\TakomicCameraStop")) {
        Ok(h) => h,
        Err(e) => {
            eprintln!("CreateEvent failed: {e}");
            return 2;
        }
    };

    let camera = match MFCreateVirtualCamera(
        MFVirtualCameraType_SoftwareCameraSource,
        MFVirtualCameraLifetime_Session,
        MFVirtualCameraAccess_CurrentUser,
        &HSTRING::from(FRIENDLY_NAME),
        &HSTRING::from(SOURCE_CLSID),
        None,
    ) {
        Ok(c) => c,
        Err(e) => {
            eprintln!("MFCreateVirtualCamera failed: {e} ({:?})", e.code());
            eprintln!("Is the media source installed? Run install-camera.cmd as administrator.");
            pause_if_interactive(limit);
            return 3;
        }
    };
    if let Err(e) = camera.Start(None) {
        eprintln!("IMFVirtualCamera::Start failed: {e} ({:?})", e.code());
        eprintln!("If this is E_ACCESSDENIED, the DLL is in a folder the Frame Server cannot read.");
        let _ = camera.Remove();
        pause_if_interactive(limit);
        return 4;
    }
    println!("\"{FRIENDLY_NAME}\" is on. Open the Windows Camera app, a browser, Zoom or Teams and pick it.");

    match limit {
        Some(d) => {
            println!("Running for {} s (or until `takomic-camera stop`).", d.as_secs());
            let _ = WaitForSingleObject(stop_event, d.as_millis() as u32);
        }
        None => {
            println!("Press Enter (or close this window, or run `takomic-camera stop`) to turn it off.");
            let ev = stop_event.0 as isize;
            std::thread::spawn(move || {
                let mut line = String::new();
                let _ = std::io::stdin().lock().read_line(&mut line);
                let _ = SetEvent(HANDLE(ev as *mut _));
            });
            while WaitForSingleObject(stop_event, 1000) != WAIT_OBJECT_0 {}
        }
    }

    // Remove (not Shutdown) so the device disappears cleanly; see VCamSample notes.
    match camera.Remove() {
        Ok(()) => println!("\"{FRIENDLY_NAME}\" removed."),
        Err(e) => eprintln!("Remove failed: {e}"),
    }
    let _ = CloseHandle(stop_event);
    0
}

fn pause_if_interactive(limit: Option<Duration>) {
    if limit.is_none() {
        print!("Press Enter to close.");
        let _ = std::io::stdout().flush();
        let _ = std::io::stdin().lock().read_line(&mut String::new());
    }
}
