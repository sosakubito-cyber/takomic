//! `IMFAttributes` by delegation.
//!
//! The activator, the media source and the stream all expose an attribute
//! store (Windows reads camera metadata from it). Each keeps a real store made
//! by `MFCreateAttributes` in a field named `attrs` and forwards every call.

use windows::Win32::Media::MediaFoundation::{IMFAttributes, MFCreateAttributes};

pub fn new_store() -> windows_core::Result<IMFAttributes> {
    let mut attrs: Option<IMFAttributes> = None;
    unsafe { MFCreateAttributes(&mut attrs, 8)? };
    attrs.ok_or_else(|| windows::Win32::Foundation::E_UNEXPECTED.into())
}

/// Implements `IMFAttributes_Impl` for `$ty` by forwarding to `self.attrs.0`.
#[macro_export]
macro_rules! delegate_attributes {
    ($ty:ty) => {
        impl ::windows::Win32::Media::MediaFoundation::IMFAttributes_Impl for $ty {
            fn GetItem(&self, k: *const ::windows_core::GUID, v: *mut ::windows_core::PROPVARIANT) -> ::windows_core::Result<()> {
                unsafe { (::windows_core::Interface::vtable(&self.attrs.0).GetItem)(::windows_core::Interface::as_raw(&self.attrs.0), k, v.cast()).ok() }
            }
            fn GetItemType(&self, k: *const ::windows_core::GUID) -> ::windows_core::Result<::windows::Win32::Media::MediaFoundation::MF_ATTRIBUTE_TYPE> {
                unsafe { self.attrs.0.GetItemType(k) }
            }
            fn CompareItem(&self, k: *const ::windows_core::GUID, v: *const ::windows_core::PROPVARIANT) -> ::windows_core::Result<::windows::Win32::Foundation::BOOL> {
                unsafe { self.attrs.0.CompareItem(k, v) }
            }
            fn Compare(&self, theirs: Option<&::windows::Win32::Media::MediaFoundation::IMFAttributes>, mt: ::windows::Win32::Media::MediaFoundation::MF_ATTRIBUTES_MATCH_TYPE) -> ::windows_core::Result<::windows::Win32::Foundation::BOOL> {
                unsafe { self.attrs.0.Compare(theirs, mt) }
            }
            fn GetUINT32(&self, k: *const ::windows_core::GUID) -> ::windows_core::Result<u32> {
                unsafe { self.attrs.0.GetUINT32(k) }
            }
            fn GetUINT64(&self, k: *const ::windows_core::GUID) -> ::windows_core::Result<u64> {
                unsafe { self.attrs.0.GetUINT64(k) }
            }
            fn GetDouble(&self, k: *const ::windows_core::GUID) -> ::windows_core::Result<f64> {
                unsafe { self.attrs.0.GetDouble(k) }
            }
            fn GetGUID(&self, k: *const ::windows_core::GUID) -> ::windows_core::Result<::windows_core::GUID> {
                unsafe { self.attrs.0.GetGUID(k) }
            }
            fn GetStringLength(&self, k: *const ::windows_core::GUID) -> ::windows_core::Result<u32> {
                unsafe { self.attrs.0.GetStringLength(k) }
            }
            fn GetString(&self, k: *const ::windows_core::GUID, buf: ::windows_core::PWSTR, cch: u32, len: *mut u32) -> ::windows_core::Result<()> {
                unsafe { (::windows_core::Interface::vtable(&self.attrs.0).GetString)(::windows_core::Interface::as_raw(&self.attrs.0), k, buf, cch, len).ok() }
            }
            fn GetAllocatedString(&self, k: *const ::windows_core::GUID, v: *mut ::windows_core::PWSTR, len: *mut u32) -> ::windows_core::Result<()> {
                unsafe { self.attrs.0.GetAllocatedString(k, v, len) }
            }
            fn GetBlobSize(&self, k: *const ::windows_core::GUID) -> ::windows_core::Result<u32> {
                unsafe { self.attrs.0.GetBlobSize(k) }
            }
            fn GetBlob(&self, k: *const ::windows_core::GUID, buf: *mut u8, cb: u32, size: *mut u32) -> ::windows_core::Result<()> {
                unsafe { (::windows_core::Interface::vtable(&self.attrs.0).GetBlob)(::windows_core::Interface::as_raw(&self.attrs.0), k, buf, cb, size).ok() }
            }
            fn GetAllocatedBlob(&self, k: *const ::windows_core::GUID, buf: *mut *mut u8, size: *mut u32) -> ::windows_core::Result<()> {
                unsafe { self.attrs.0.GetAllocatedBlob(k, buf, size) }
            }
            fn GetUnknown(&self, k: *const ::windows_core::GUID, riid: *const ::windows_core::GUID, ppv: *mut *mut ::core::ffi::c_void) -> ::windows_core::Result<()> {
                unsafe { (::windows_core::Interface::vtable(&self.attrs.0).GetUnknown)(::windows_core::Interface::as_raw(&self.attrs.0), k, riid, ppv).ok() }
            }
            fn SetItem(&self, k: *const ::windows_core::GUID, v: *const ::windows_core::PROPVARIANT) -> ::windows_core::Result<()> {
                unsafe { self.attrs.0.SetItem(k, v) }
            }
            fn DeleteItem(&self, k: *const ::windows_core::GUID) -> ::windows_core::Result<()> {
                unsafe { self.attrs.0.DeleteItem(k) }
            }
            fn DeleteAllItems(&self) -> ::windows_core::Result<()> {
                unsafe { self.attrs.0.DeleteAllItems() }
            }
            fn SetUINT32(&self, k: *const ::windows_core::GUID, v: u32) -> ::windows_core::Result<()> {
                unsafe { self.attrs.0.SetUINT32(k, v) }
            }
            fn SetUINT64(&self, k: *const ::windows_core::GUID, v: u64) -> ::windows_core::Result<()> {
                unsafe { self.attrs.0.SetUINT64(k, v) }
            }
            fn SetDouble(&self, k: *const ::windows_core::GUID, v: f64) -> ::windows_core::Result<()> {
                unsafe { self.attrs.0.SetDouble(k, v) }
            }
            fn SetGUID(&self, k: *const ::windows_core::GUID, v: *const ::windows_core::GUID) -> ::windows_core::Result<()> {
                unsafe { self.attrs.0.SetGUID(k, v) }
            }
            fn SetString(&self, k: *const ::windows_core::GUID, v: &::windows_core::PCWSTR) -> ::windows_core::Result<()> {
                unsafe { self.attrs.0.SetString(k, *v) }
            }
            fn SetBlob(&self, k: *const ::windows_core::GUID, buf: *const u8, cb: u32) -> ::windows_core::Result<()> {
                unsafe { (::windows_core::Interface::vtable(&self.attrs.0).SetBlob)(::windows_core::Interface::as_raw(&self.attrs.0), k, buf, cb).ok() }
            }
            fn SetUnknown(&self, k: *const ::windows_core::GUID, v: Option<&::windows_core::IUnknown>) -> ::windows_core::Result<()> {
                unsafe { self.attrs.0.SetUnknown(k, v) }
            }
            fn LockStore(&self) -> ::windows_core::Result<()> {
                unsafe { self.attrs.0.LockStore() }
            }
            fn UnlockStore(&self) -> ::windows_core::Result<()> {
                unsafe { self.attrs.0.UnlockStore() }
            }
            fn GetCount(&self) -> ::windows_core::Result<u32> {
                unsafe { self.attrs.0.GetCount() }
            }
            fn GetItemByIndex(&self, i: u32, k: *mut ::windows_core::GUID, v: *mut ::windows_core::PROPVARIANT) -> ::windows_core::Result<()> {
                unsafe { (::windows_core::Interface::vtable(&self.attrs.0).GetItemByIndex)(::windows_core::Interface::as_raw(&self.attrs.0), i, k, v.cast()).ok() }
            }
            fn CopyAllItems(&self, dest: Option<&::windows::Win32::Media::MediaFoundation::IMFAttributes>) -> ::windows_core::Result<()> {
                unsafe { self.attrs.0.CopyAllItems(dest) }
            }
        }
    };
}

/// Media Foundation objects used here are free-threaded, but the generated
/// Rust wrappers are not marked `Send`/`Sync`. COM objects built with
/// `#[implement]` must be both, so fields holding MF interfaces use this.
pub struct Mt<T>(pub T);
unsafe impl<T> Send for Mt<T> {}
unsafe impl<T> Sync for Mt<T> {}

impl<T> core::ops::Deref for Mt<T> {
    type Target = T;
    fn deref(&self) -> &T {
        &self.0
    }
}
