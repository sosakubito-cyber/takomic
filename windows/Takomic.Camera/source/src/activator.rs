//! The object Windows creates by CLSID. Frame Server reads its attributes and
//! then calls `ActivateObject` to get the media source.

use core::ffi::c_void;
use std::sync::Mutex;

use windows::Win32::Foundation::E_POINTER;
use windows::Win32::Media::MediaFoundation::{
    IMFActivate, IMFActivate_Impl, IMFAttributes, IMFMediaSource,
    MFT_TRANSFORM_CLSID_Attribute, MF_VIRTUALCAMERA_PROVIDE_ASSOCIATED_CAMERA_SOURCES,
};
use windows_core::{implement, Interface, GUID};

use crate::attrs::Mt;
use crate::{attrs, delegate_attributes, log, media_source::MediaSource, CLSID_TAKOMIC_CAMERA};

#[implement(IMFActivate)]
pub struct Activator {
    attrs: Mt<IMFAttributes>,
    source: Mutex<Option<Mt<IMFMediaSource>>>,
}

impl Activator {
    pub fn create() -> windows_core::Result<IMFActivate> {
        let attrs = attrs::new_store()?;
        unsafe {
            attrs.SetUINT32(&MF_VIRTUALCAMERA_PROVIDE_ASSOCIATED_CAMERA_SOURCES, 1)?;
            attrs.SetGUID(&MFT_TRANSFORM_CLSID_Attribute, &CLSID_TAKOMIC_CAMERA)?;
        }
        Ok(Activator {
            attrs: Mt(attrs),
            source: Mutex::new(None),
        }
        .into())
    }
}

delegate_attributes!(Activator_Impl);

impl IMFActivate_Impl for Activator_Impl {
    fn ActivateObject(&self, riid: *const GUID, ppv: *mut *mut c_void) -> windows_core::Result<()> {
        if riid.is_null() || ppv.is_null() {
            return Err(E_POINTER.into());
        }
        unsafe { *ppv = core::ptr::null_mut() };
        let mut guard = self.source.lock().unwrap();
        if guard.is_none() {
            *guard = Some(Mt(MediaSource::create(&self.attrs).inspect_err(|e| {
                log::write(&format!("MediaSource::create failed {e:?}"));
            })?));
        }
        let source = guard.as_ref().unwrap();
        let hr = unsafe { source.query(riid, ppv) };
        log::write(&format!("Activator::ActivateObject iid {:?} -> {hr:?}", unsafe { *riid }));
        hr.ok()
    }

    fn ShutdownObject(&self) -> windows_core::Result<()> {
        log::write("Activator::ShutdownObject");
        Ok(())
    }

    fn DetachObject(&self) -> windows_core::Result<()> {
        log::write("Activator::DetachObject");
        *self.source.lock().unwrap() = None;
        Ok(())
    }
}
