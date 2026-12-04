//! Takomic Camera media source (feasibility spike).
//!
//! A Media Foundation custom media source that Windows 11 loads behind a
//! virtual camera created with `MFCreateVirtualCamera`. Windows' Frame Server
//! service creates this COM object by CLSID, asks it for video frames, and
//! shares them with every app that opens "Takomic Camera".
//!
//! The spike draws a moving test pattern. Later the frames would come from the
//! iPhone (see docs/camera_plan.md).

#![allow(non_snake_case)]

mod activator;
mod attrs;
mod log;
mod media_source;
mod media_stream;
mod pattern;

use core::ffi::c_void;
use std::sync::atomic::{AtomicIsize, Ordering};

use windows::Win32::Foundation::{
    CLASS_E_CLASSNOTAVAILABLE, CLASS_E_NOAGGREGATION, E_POINTER, HMODULE, S_FALSE, S_OK,
};
use windows::Win32::System::Com::{IClassFactory, IClassFactory_Impl};
use windows::Win32::System::LibraryLoader::GetModuleFileNameW;
use windows::Win32::System::Registry::{
    RegCloseKey, RegCreateKeyExW, RegDeleteTreeW, RegSetValueExW, HKEY, HKEY_LOCAL_MACHINE,
    KEY_WRITE, REG_OPTION_NON_VOLATILE, REG_SZ,
};
use windows::Win32::Foundation::BOOL;
use windows_core::{implement, Interface, GUID, HRESULT, PCWSTR};

/// CLSID of the media source. The virtual camera refers to it by this string.
pub const CLSID_TAKOMIC_CAMERA: GUID = GUID::from_u128(0x1d2c7bdc_028d_41a5_94d9_81a85d185209);
const CLSID_STRING: &str = "{1D2C7BDC-028D-41A5-94D9-81A85D185209}";

static MODULE: AtomicIsize = AtomicIsize::new(0);

#[no_mangle]
pub extern "system" fn DllMain(module: HMODULE, reason: u32, _reserved: *mut c_void) -> BOOL {
    const DLL_PROCESS_ATTACH: u32 = 1;
    if reason == DLL_PROCESS_ATTACH {
        MODULE.store(module.0 as isize, Ordering::SeqCst);
    }
    BOOL(1)
}

#[implement(IClassFactory)]
struct ClassFactory;

impl IClassFactory_Impl for ClassFactory_Impl {
    fn CreateInstance(
        &self,
        outer: Option<&windows_core::IUnknown>,
        riid: *const GUID,
        ppv: *mut *mut c_void,
    ) -> windows_core::Result<()> {
        if ppv.is_null() || riid.is_null() {
            return Err(E_POINTER.into());
        }
        unsafe { *ppv = core::ptr::null_mut() };
        if outer.is_some() {
            return Err(CLASS_E_NOAGGREGATION.into());
        }
        let activator = activator::Activator::create().inspect_err(|e| {
            log::write(&format!("Activator::create failed {e:?}"));
        })?;
        let hr = unsafe { activator.query(riid, ppv) };
        log::write(&format!(
            "ClassFactory::CreateInstance iid {:?} -> {hr:?}",
            unsafe { *riid }
        ));
        hr.ok()
    }

    fn LockServer(&self, _lock: BOOL) -> windows_core::Result<()> {
        Ok(())
    }
}

/// # Safety
/// Standard COM entry point; pointers come from COM.
#[no_mangle]
pub unsafe extern "system" fn DllGetClassObject(
    clsid: *const GUID,
    riid: *const GUID,
    ppv: *mut *mut c_void,
) -> HRESULT {
    if clsid.is_null() || riid.is_null() || ppv.is_null() {
        return E_POINTER;
    }
    *ppv = core::ptr::null_mut();
    log::write(&format!("DllGetClassObject {:?}", *clsid));
    if *clsid != CLSID_TAKOMIC_CAMERA {
        return CLASS_E_CLASSNOTAVAILABLE;
    }
    let factory: IClassFactory = ClassFactory.into();
    factory.query(riid, ppv)
}

/// The source is loaded by long-lived system services; never unload it.
#[no_mangle]
pub extern "system" fn DllCanUnloadNow() -> HRESULT {
    S_FALSE
}

fn module_path() -> String {
    let mut buf = [0u16; 1024];
    let module = HMODULE(MODULE.load(Ordering::SeqCst) as *mut c_void);
    let len = unsafe { GetModuleFileNameW(module, &mut buf) } as usize;
    String::from_utf16_lossy(&buf[..len])
}

pub(crate) fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(Some(0)).collect()
}

fn set_string(key: HKEY, name: Option<&str>, value: &str) -> windows_core::Result<()> {
    let data: Vec<u8> = wide(value).iter().flat_map(|c| c.to_le_bytes()).collect();
    let name_w = name.map(wide);
    let name_p = name_w
        .as_ref()
        .map(|w| PCWSTR(w.as_ptr()))
        .unwrap_or(PCWSTR::null());
    unsafe { RegSetValueExW(key, name_p, 0, REG_SZ, Some(&data)).ok() }
}

/// `regsvr32` entry point. The Frame Server only sees HKLM registrations,
/// so this must run elevated.
#[no_mangle]
pub extern "system" fn DllRegisterServer() -> HRESULT {
    let path = format!("Software\\Classes\\CLSID\\{CLSID_STRING}\\InprocServer32");
    let path_w = wide(&path);
    let mut key = HKEY::default();
    let rc = unsafe {
        RegCreateKeyExW(
            HKEY_LOCAL_MACHINE,
            PCWSTR(path_w.as_ptr()),
            0,
            PCWSTR::null(),
            REG_OPTION_NON_VOLATILE,
            KEY_WRITE,
            None,
            &mut key,
            None,
        )
    };
    if rc.is_err() {
        return rc.to_hresult();
    }
    let result = set_string(key, None, &module_path())
        .and_then(|_| set_string(key, Some("ThreadingModel"), "Both"));
    unsafe {
        let _ = RegCloseKey(key);
    }
    match result {
        Ok(()) => S_OK,
        Err(e) => e.code(),
    }
}

#[no_mangle]
pub extern "system" fn DllUnregisterServer() -> HRESULT {
    let path = format!("Software\\Classes\\CLSID\\{CLSID_STRING}");
    let path_w = wide(&path);
    let rc = unsafe { RegDeleteTreeW(HKEY_LOCAL_MACHINE, PCWSTR(path_w.as_ptr())) };
    if rc.is_err() {
        return rc.to_hresult();
    }
    S_OK
}
