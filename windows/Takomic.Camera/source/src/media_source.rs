//! The media source: one live video stream, started and stopped by Frame Server.

use std::sync::Mutex;

use windows::Win32::Foundation::{E_INVALIDARG, E_POINTER, S_OK};
use windows::Win32::Media::KernelStreaming::{IKsControl, IKsControl_Impl, KSCAMERAPROFILE_Legacy, KSIDENTIFIER};
use windows::Win32::Media::MediaFoundation::*;
use windows_core::PROPVARIANT;
use windows_core::{implement, w, ComObject, IUnknown, IUnknownImpl, Interface, GUID, HRESULT, PCWSTR};

use crate::attrs::{self, Mt};
use crate::media_stream::{MediaStream, NOT_SUPPORTED};
use crate::{delegate_attributes, log};

struct SourceState {
    queue: Option<IMFMediaEventQueue>,
    descriptor: Option<IMFPresentationDescriptor>,
}
unsafe impl Send for SourceState {}

#[implement(IMFMediaSourceEx, IMFGetService, IKsControl, IMFSampleAllocatorControl, IMFAttributes)]
pub struct MediaSource {
    attrs: Mt<IMFAttributes>,
    stream: ComObject<MediaStream>,
    inner: Mutex<SourceState>,
}

impl MediaSource {
    pub fn create(activator_attrs: &IMFAttributes) -> windows_core::Result<IMFMediaSource> {
        let attrs = attrs::new_store()?;
        unsafe {
            activator_attrs.CopyAllItems(&attrs)?;
            let profiles = MFCreateSensorProfileCollection()?;
            let legacy = MFCreateSensorProfile(&KSCAMERAPROFILE_Legacy, 0, PCWSTR::null())?;
            legacy.AddProfileFilter(0, w!("((RES==;FRT<=30,1;SUT==))"))?;
            profiles.AddProfile(&legacy)?;
            attrs.SetUnknown(&MF_DEVICEMFT_SENSORPROFILE_COLLECTION, &profiles)?;
        }
        let stream = MediaStream::create(0)?;
        let descriptor =
            unsafe { MFCreatePresentationDescriptor(Some(&[Some(stream.descriptor())]))? };
        let queue = unsafe { MFCreateEventQueue()? };
        let source = ComObject::new(MediaSource {
            attrs: Mt(attrs),
            stream: stream.clone(),
            inner: Mutex::new(SourceState {
                queue: Some(queue),
                descriptor: Some(descriptor),
            }),
        });
        let iface: IMFMediaSource = source.to_interface::<IMFMediaSourceEx>().cast()?;
        stream.set_source(iface.clone());
        log::write("MediaSource::create ok");
        Ok(iface)
    }

    fn queue(&self) -> windows_core::Result<IMFMediaEventQueue> {
        self.inner
            .lock()
            .unwrap()
            .queue
            .clone()
            .ok_or(MF_E_SHUTDOWN.into())
    }
}

delegate_attributes!(MediaSource_Impl);

impl IMFMediaEventGenerator_Impl for MediaSource_Impl {
    fn GetEvent(&self, flags: MEDIA_EVENT_GENERATOR_GET_EVENT_FLAGS) -> windows_core::Result<IMFMediaEvent> {
        let q = self.queue()?;
        unsafe { q.GetEvent(flags.0 as u32) }
    }

    fn BeginGetEvent(
        &self,
        callback: Option<&IMFAsyncCallback>,
        state: Option<&IUnknown>,
    ) -> windows_core::Result<()> {
        let q = self.queue()?;
        unsafe { q.BeginGetEvent(callback, state) }
    }

    fn EndGetEvent(&self, result: Option<&IMFAsyncResult>) -> windows_core::Result<IMFMediaEvent> {
        let q = self.queue()?;
        unsafe { q.EndGetEvent(result) }
    }

    fn QueueEvent(&self, met: u32, ext: *const GUID, hr: HRESULT, value: *const PROPVARIANT) -> windows_core::Result<()> {
        let q = self.queue()?;
        unsafe { q.QueueEventParamVar(met, ext, hr, value) }
    }
}

impl IMFMediaSource_Impl for MediaSource_Impl {
    fn GetCharacteristics(&self) -> windows_core::Result<u32> {
        Ok(MFMEDIASOURCE_IS_LIVE.0 as u32)
    }

    fn CreatePresentationDescriptor(&self) -> windows_core::Result<IMFPresentationDescriptor> {
        let d = self.inner.lock().unwrap().descriptor.clone();
        let d = d.ok_or(windows_core::Error::from(MF_E_SHUTDOWN))?;
        unsafe { d.Clone() }
    }

    fn Start(
        &self,
        pd: Option<&IMFPresentationDescriptor>,
        time_format: *const GUID,
        start: *const PROPVARIANT,
    ) -> windows_core::Result<()> {
        let pd = pd.ok_or(windows_core::Error::from(E_POINTER))?;
        if start.is_null() {
            return Err(E_POINTER.into());
        }
        if !time_format.is_null() && unsafe { *time_format } != GUID::zeroed() {
            return Err(E_INVALIDARG.into());
        }
        let (queue, own) = {
            let s = self.inner.lock().unwrap();
            match (&s.queue, &s.descriptor) {
                (Some(q), Some(d)) => (q.clone(), d.clone()),
                _ => return Err(MF_E_SHUTDOWN.into()),
            }
        };
        let count = unsafe { pd.GetStreamDescriptorCount()? };
        for i in 0..count {
            let mut selected = windows::Win32::Foundation::BOOL(0);
            let mut desc: Option<IMFStreamDescriptor> = None;
            unsafe { pd.GetStreamDescriptorByIndex(i, &mut selected, &mut desc)? };
            let desc = desc.ok_or(windows_core::Error::from(E_POINTER))?;
            let id = unsafe { desc.GetStreamIdentifier()? };
            if id != 0 {
                return Err(E_INVALIDARG.into());
            }
            let running = self.stream.is_running();
            log::write(&format!("MediaSource::Start stream {id} selected {} running {running}", selected.as_bool()));
            if selected.as_bool() {
                unsafe { own.SelectStream(0)? };
                let unk: IUnknown = self.stream.to_interface();
                let met = if running { MEUpdatedStream } else { MENewStream };
                unsafe { queue.QueueEventParamUnk(met.0 as u32, &GUID::zeroed(), S_OK, &unk)? };
                let media_type = unsafe { desc.GetMediaTypeHandler()?.GetCurrentMediaType()? };
                self.stream.start(Some(media_type))?;
            } else {
                unsafe { own.DeselectStream(0)? };
                if running {
                    self.stream.stop()?;
                }
            }
        }
        let now = PROPVARIANT::from(unsafe { MFGetSystemTime() });
        unsafe { queue.QueueEventParamVar(MESourceStarted.0 as u32, &GUID::zeroed(), S_OK, &now)? };
        Ok(())
    }

    fn Stop(&self) -> windows_core::Result<()> {
        log::write("MediaSource::Stop");
        let queue = self.queue()?;
        if self.stream.is_running() {
            self.stream.stop()?;
        }
        let d = self.inner.lock().unwrap().descriptor.clone();
        if let Some(d) = d {
            let _ = unsafe { d.DeselectStream(0) };
        }
        let now = PROPVARIANT::from(unsafe { MFGetSystemTime() });
        unsafe { queue.QueueEventParamVar(MESourceStopped.0 as u32, &GUID::zeroed(), S_OK, &now) }
    }

    fn Pause(&self) -> windows_core::Result<()> {
        Err(MF_E_INVALID_STATE_TRANSITION.into())
    }

    fn Shutdown(&self) -> windows_core::Result<()> {
        log::write("MediaSource::Shutdown");
        // Release our lock before calling Media Foundation (see MediaStream::shutdown).
        let (q, descriptor) = {
            let mut s = self.inner.lock().unwrap();
            (s.queue.take(), s.descriptor.take())
        };
        let q = q.ok_or(windows_core::Error::from(MF_E_SHUTDOWN))?;
        let _ = unsafe { q.Shutdown() };
        drop(descriptor);
        self.stream.shutdown();
        log::write("MediaSource::Shutdown done");
        Ok(())
    }
}

impl IMFMediaSourceEx_Impl for MediaSource_Impl {
    fn GetSourceAttributes(&self) -> windows_core::Result<IMFAttributes> {
        Ok(self.to_interface())
    }

    fn GetStreamAttributes(&self, id: u32) -> windows_core::Result<IMFAttributes> {
        if id != 0 {
            return Err(E_INVALIDARG.into());
        }
        Ok(self.stream.to_interface())
    }

    fn SetD3DManager(&self, _manager: Option<&IUnknown>) -> windows_core::Result<()> {
        // The spike draws on the CPU; Frame Server falls back to system-memory samples.
        log::write("MediaSource::SetD3DManager (ignored, CPU frames)");
        Ok(())
    }
}

impl IMFGetService_Impl for MediaSource_Impl {
    fn GetService(&self, service: *const GUID, riid: *const GUID, ppv: *mut *mut core::ffi::c_void) -> windows_core::Result<()> {
        if !service.is_null() && !riid.is_null() {
            log::write(&format!("MediaSource::GetService {:?} {:?}", unsafe { *service }, unsafe { *riid }));
        }
        if !ppv.is_null() {
            unsafe { *ppv = core::ptr::null_mut() };
        }
        Err(MF_E_UNSUPPORTED_SERVICE.into())
    }
}

impl IMFSampleAllocatorControl_Impl for MediaSource_Impl {
    fn SetDefaultAllocator(&self, id: u32, allocator: Option<&IUnknown>) -> windows_core::Result<()> {
        if id != 0 {
            return Err(E_INVALIDARG.into());
        }
        self.stream.set_allocator(allocator.ok_or(windows_core::Error::from(E_POINTER))?)
    }

    fn GetAllocatorUsage(&self, id: u32, input: *mut u32, usage: *mut MFSampleAllocatorUsage) -> windows_core::Result<()> {
        if input.is_null() || usage.is_null() {
            return Err(E_POINTER.into());
        }
        if id != 0 {
            return Err(E_INVALIDARG.into());
        }
        unsafe {
            *input = id;
            *usage = MFSampleAllocatorUsage_UsesProvidedAllocator;
        }
        Ok(())
    }
}

impl IKsControl_Impl for MediaSource_Impl {
    fn KsProperty(&self, p: *const KSIDENTIFIER, _: u32, _: *mut core::ffi::c_void, _: u32, ret: *mut u32) -> windows_core::Result<()> {
        log::ks("KsProperty", "MediaSource", p);
        if p.is_null() || ret.is_null() {
            return Err(E_POINTER.into());
        }
        Err(NOT_SUPPORTED.into())
    }
    fn KsMethod(&self, m: *const KSIDENTIFIER, _: u32, _: *mut core::ffi::c_void, _: u32, ret: *mut u32) -> windows_core::Result<()> {
        log::ks("KsMethod", "MediaSource", m);
        if m.is_null() || ret.is_null() {
            return Err(E_POINTER.into());
        }
        Err(NOT_SUPPORTED.into())
    }
    fn KsEvent(&self, e: *const KSIDENTIFIER, _: u32, _: *mut core::ffi::c_void, _: u32, ret: *mut u32) -> windows_core::Result<()> {
        log::ks("KsEvent", "MediaSource", e);
        if ret.is_null() {
            return Err(E_POINTER.into());
        }
        Err(NOT_SUPPORTED.into())
    }
}
