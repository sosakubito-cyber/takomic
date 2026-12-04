//! The single video stream of the source. Frame Server calls `RequestSample`
//! and we answer with an `MEMediaSample` event carrying one frame.

use std::sync::Mutex;
use std::time::{Duration, Instant};

use windows::Win32::Foundation::{E_POINTER, ERROR_SET_NOT_FOUND, S_OK};
use windows::Win32::Media::KernelStreaming::{
    IKsControl_Impl, KSIDENTIFIER, PINNAME_VIDEO_CAPTURE,
};
use windows::Win32::Media::MediaFoundation::*;
use windows_core::{implement, ComObject, IUnknown, Interface, GUID, HRESULT};

use crate::attrs::{self, Mt};
use crate::pattern::{Format, Painter, FPS, HEIGHT, WIDTH};
use crate::{delegate_attributes, log};

pub const NOT_SUPPORTED: HRESULT = HRESULT((0x8007_0000u32 | ERROR_SET_NOT_FOUND.0) as i32);

struct StreamState {
    queue: Option<IMFMediaEventQueue>,
    source: Option<IMFMediaSource>,
    allocator: Option<IMFVideoSampleAllocator>,
    allocator_ready: bool,
    state: MF_STREAM_STATE,
    format: Format,
    frames: u64,
    /// When the next frame is due. A live source must pace itself: Frame
    /// Server asks again as soon as it gets a sample, so answering at once
    /// floods every client with hundreds of frames per second.
    next_due: Option<Instant>,
    painter: Painter,
}
unsafe impl Send for StreamState {}

#[implement(IMFMediaStream2, windows::Win32::Media::KernelStreaming::IKsControl, IMFAttributes)]
pub struct MediaStream {
    attrs: Mt<IMFAttributes>,
    descriptor: Mt<IMFStreamDescriptor>,
    inner: Mutex<StreamState>,
}

fn pack(a: u32, b: u32) -> u64 {
    ((a as u64) << 32) | b as u64
}

fn video_type(subtype: &GUID, stride: u32, bytes: u32) -> windows_core::Result<IMFMediaType> {
    unsafe {
        let t = MFCreateMediaType()?;
        t.SetGUID(&MF_MT_MAJOR_TYPE, &MFMediaType_Video)?;
        t.SetGUID(&MF_MT_SUBTYPE, subtype)?;
        t.SetUINT64(&MF_MT_FRAME_SIZE, pack(WIDTH, HEIGHT))?;
        t.SetUINT64(&MF_MT_FRAME_RATE, pack(FPS, 1))?;
        t.SetUINT64(&MF_MT_PIXEL_ASPECT_RATIO, pack(1, 1))?;
        t.SetUINT32(&MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive.0 as u32)?;
        t.SetUINT32(&MF_MT_ALL_SAMPLES_INDEPENDENT, 1)?;
        t.SetUINT32(&MF_MT_FIXED_SIZE_SAMPLES, 1)?;
        t.SetUINT32(&MF_MT_DEFAULT_STRIDE, stride)?;
        t.SetUINT32(&MF_MT_SAMPLE_SIZE, bytes)?;
        t.SetUINT32(&MF_MT_AVG_BITRATE, bytes * 8 * FPS)?;
        Ok(t)
    }
}

fn format_of(t: &IMFMediaType) -> Format {
    match unsafe { t.GetGUID(&MF_MT_SUBTYPE) } {
        Ok(g) if g == MFVideoFormat_RGB32 => Format::Rgb32,
        _ => Format::Nv12,
    }
}

impl MediaStream {
    pub fn create(index: u32) -> windows_core::Result<ComObject<MediaStream>> {
        let attrs = attrs::new_store()?;
        unsafe {
            attrs.SetGUID(&MF_DEVICESTREAM_STREAM_CATEGORY, &PINNAME_VIDEO_CAPTURE)?;
            attrs.SetUINT32(&MF_DEVICESTREAM_STREAM_ID, index)?;
            attrs.SetUINT32(&MF_DEVICESTREAM_FRAMESERVER_SHARED, 1)?;
            attrs.SetUINT32(
                &MF_DEVICESTREAM_ATTRIBUTE_FRAMESOURCE_TYPES,
                MFFrameSourceTypes_Color.0 as u32,
            )?;
        }
        // NV12 first: most capture clients prefer it.
        let types = [
            Some(video_type(&MFVideoFormat_NV12, WIDTH, Format::Nv12.frame_bytes())?),
            Some(video_type(&MFVideoFormat_RGB32, WIDTH * 4, Format::Rgb32.frame_bytes())?),
        ];
        let descriptor = unsafe { MFCreateStreamDescriptor(index, &types)? };
        unsafe {
            descriptor
                .GetMediaTypeHandler()?
                .SetCurrentMediaType(types[0].as_ref().unwrap())?;
        }
        let queue = unsafe { MFCreateEventQueue()? };
        Ok(ComObject::new(MediaStream {
            attrs: Mt(attrs),
            descriptor: Mt(descriptor),
            inner: Mutex::new(StreamState {
                queue: Some(queue),
                source: None,
                allocator: None,
                allocator_ready: false,
                state: MF_STREAM_STATE_STOPPED,
                format: Format::Nv12,
                frames: 0,
                next_due: None,
                painter: Painter::new(),
            }),
        }))
    }

    pub fn descriptor(&self) -> IMFStreamDescriptor {
        self.descriptor.0.clone()
    }

    pub fn set_source(&self, source: IMFMediaSource) {
        self.inner.lock().unwrap().source = Some(source);
    }

    pub fn is_running(&self) -> bool {
        self.inner.lock().unwrap().state != MF_STREAM_STATE_STOPPED
    }

    pub fn set_allocator(&self, allocator: &IUnknown) -> windows_core::Result<()> {
        let a: IMFVideoSampleAllocator = allocator.cast()?;
        let mut s = self.inner.lock().unwrap();
        s.allocator = Some(a);
        s.allocator_ready = false;
        log::write("MediaStream::set_allocator");
        Ok(())
    }

    pub fn start(&self, media_type: Option<IMFMediaType>) -> windows_core::Result<()> {
        let media_type = match media_type {
            Some(t) => t,
            None => unsafe { self.descriptor.GetMediaTypeHandler()?.GetCurrentMediaType()? },
        };
        let mut s = self.inner.lock().unwrap();
        let queue = s.queue.clone().ok_or(windows_core::Error::from(MF_E_SHUTDOWN))?;
        s.format = format_of(&media_type);
        if let Some(a) = s.allocator.clone() {
            if s.allocator_ready {
                let _ = unsafe { a.UninitializeSampleAllocator() };
            }
            unsafe { a.InitializeSampleAllocator(10, &media_type)? };
            s.allocator_ready = true;
        }
        s.state = MF_STREAM_STATE_RUNNING;
        s.next_due = None;
        log::write(&format!(
            "MediaStream::start format {:?} allocator {}",
            s.format,
            s.allocator.is_some()
        ));
        drop(s);
        unsafe { queue.QueueEventParamVar(MEStreamStarted.0 as u32, &GUID::zeroed(), S_OK, core::ptr::null())? };
        Ok(())
    }

    pub fn stop(&self) -> windows_core::Result<()> {
        let mut s = self.inner.lock().unwrap();
        let queue = s.queue.clone().ok_or(windows_core::Error::from(MF_E_SHUTDOWN))?;
        let allocator = if s.allocator_ready { s.allocator.clone() } else { None };
        s.allocator_ready = false;
        s.state = MF_STREAM_STATE_STOPPED;
        log::write(&format!("MediaStream::stop after {} frames", s.frames));
        drop(s);
        if let Some(a) = allocator {
            let _ = unsafe { a.UninitializeSampleAllocator() };
        }
        unsafe { queue.QueueEventParamVar(MEStreamStopped.0 as u32, &GUID::zeroed(), S_OK, core::ptr::null())? };
        Ok(())
    }

    pub fn shutdown(&self) {
        // Take everything out under the lock, then release it before calling
        // Media Foundation: the queue's Shutdown can wait for a callback that
        // itself needs our lock (EndGetEvent), which would deadlock and leave
        // the Frame Server service stuck in STOP_PENDING.
        let (queue, source, allocator) = {
            let mut s = self.inner.lock().unwrap();
            s.allocator_ready = false;
            s.state = MF_STREAM_STATE_STOPPED;
            (s.queue.take(), s.source.take(), s.allocator.take())
        };
        if let Some(q) = queue {
            let _ = unsafe { q.Shutdown() };
        }
        drop(source);
        drop(allocator);
        log::write("MediaStream::shutdown done");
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

fn new_sample(s: &mut StreamState) -> windows_core::Result<IMFSample> {
    if let (Some(a), true) = (s.allocator.as_ref(), s.allocator_ready) {
        return unsafe { a.AllocateSample() };
    }
    unsafe {
        let sample = MFCreateSample()?;
        let buffer = MFCreateMemoryBuffer(s.format.frame_bytes())?;
        sample.AddBuffer(&buffer)?;
        Ok(sample)
    }
}

fn fill(s: &mut StreamState, sample: &IMFSample) -> windows_core::Result<()> {
    unsafe {
        let buffer = sample.GetBufferByIndex(0)?;
        let n = s.frames;
        let format = s.format;
        if let Ok(b2) = buffer.cast::<IMF2DBuffer>() {
            let mut p = core::ptr::null_mut();
            let mut pitch = 0i32;
            b2.Lock2D(&mut p, &mut pitch)?;
            s.painter.render(n, format, p, pitch);
            b2.Unlock2D()?;
        } else {
            let mut p = core::ptr::null_mut();
            let mut max = 0u32;
            buffer.Lock(&mut p, Some(&mut max), None)?;
            if max >= format.frame_bytes() {
                let pitch = match format {
                    Format::Nv12 => WIDTH as i32,
                    Format::Rgb32 => WIDTH as i32 * 4,
                };
                s.painter.render(n, format, p, pitch);
            }
            buffer.Unlock()?;
        }
        let _ = buffer.SetCurrentLength(s.format.frame_bytes());
    }
    Ok(())
}

delegate_attributes!(MediaStream_Impl);

impl IMFMediaEventGenerator_Impl for MediaStream_Impl {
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

    fn QueueEvent(
        &self,
        met: u32,
        ext: *const GUID,
        hr: HRESULT,
        value: *const windows_core::PROPVARIANT,
    ) -> windows_core::Result<()> {
        let q = self.queue()?;
        unsafe { q.QueueEventParamVar(met, ext, hr, value) }
    }
}

impl IMFMediaStream_Impl for MediaStream_Impl {
    fn GetMediaSource(&self) -> windows_core::Result<IMFMediaSource> {
        let s = self.inner.lock().unwrap();
        s.source.clone().ok_or(MF_E_SHUTDOWN.into())
    }

    fn GetStreamDescriptor(&self) -> windows_core::Result<IMFStreamDescriptor> {
        Ok(self.descriptor.0.clone())
    }

    fn RequestSample(&self, token: Option<&IUnknown>) -> windows_core::Result<()> {
        let period = Duration::from_nanos(1_000_000_000 / FPS as u64);
        let wait = self
            .inner
            .lock()
            .unwrap()
            .next_due
            .map(|due| due.saturating_duration_since(Instant::now()));
        if let Some(w) = wait {
            if !w.is_zero() && w <= period {
                std::thread::sleep(w);
            }
        }
        let mut s = self.inner.lock().unwrap();
        let now = Instant::now();
        s.next_due = Some(match s.next_due {
            // Keep a steady cadence; if we fell behind, restart from now.
            Some(due) if now.saturating_duration_since(due) < period => due + period,
            _ => now + period,
        });
        let queue = s.queue.clone().ok_or(windows_core::Error::from(MF_E_SHUTDOWN))?;
        let sample = new_sample(&mut s).inspect_err(|e| {
            log::write(&format!("RequestSample: no sample {e:?}"));
        })?;
        fill(&mut s, &sample).inspect_err(|e| {
            log::write(&format!("RequestSample: fill failed {e:?}"));
        })?;
        unsafe {
            sample.SetSampleTime(MFGetSystemTime())?;
            sample.SetSampleDuration(10_000_000 / FPS as i64)?;
            if let Some(t) = token {
                sample.SetUnknown(&MFSampleExtension_Token, t)?;
            }
        }
        s.frames += 1;
        if s.frames == 1 || s.frames % 300 == 0 {
            log::write(&format!("RequestSample: frame {} ({:?})", s.frames, s.format));
        }
        drop(s);
        unsafe { queue.QueueEventParamUnk(MEMediaSample.0 as u32, &GUID::zeroed(), S_OK, &sample) }
    }
}

impl IMFMediaStream2_Impl for MediaStream_Impl {
    fn SetStreamState(&self, value: MF_STREAM_STATE) -> windows_core::Result<()> {
        let current = self.inner.lock().unwrap().state;
        log::write(&format!("MediaStream::SetStreamState {} -> {}", current.0, value.0));
        if current == value {
            return Ok(());
        }
        match value {
            MF_STREAM_STATE_PAUSED => {
                if current != MF_STREAM_STATE_RUNNING {
                    return Err(MF_E_INVALID_STATE_TRANSITION.into());
                }
                self.inner.lock().unwrap().state = value;
                Ok(())
            }
            MF_STREAM_STATE_RUNNING => self.start(None),
            MF_STREAM_STATE_STOPPED => self.stop(),
            _ => Err(MF_E_INVALID_STATE_TRANSITION.into()),
        }
    }

    fn GetStreamState(&self) -> windows_core::Result<MF_STREAM_STATE> {
        Ok(self.inner.lock().unwrap().state)
    }
}

impl IKsControl_Impl for MediaStream_Impl {
    fn KsProperty(&self, p: *const KSIDENTIFIER, _: u32, _: *mut core::ffi::c_void, _: u32, ret: *mut u32) -> windows_core::Result<()> {
        log::ks("KsProperty", "MediaStream", p);
        if p.is_null() || ret.is_null() {
            return Err(E_POINTER.into());
        }
        Err(NOT_SUPPORTED.into())
    }
    fn KsMethod(&self, m: *const KSIDENTIFIER, _: u32, _: *mut core::ffi::c_void, _: u32, ret: *mut u32) -> windows_core::Result<()> {
        log::ks("KsMethod", "MediaStream", m);
        if m.is_null() || ret.is_null() {
            return Err(E_POINTER.into());
        }
        Err(NOT_SUPPORTED.into())
    }
    fn KsEvent(&self, e: *const KSIDENTIFIER, _: u32, _: *mut core::ffi::c_void, _: u32, ret: *mut u32) -> windows_core::Result<()> {
        log::ks("KsEvent", "MediaStream", e);
        if ret.is_null() {
            return Err(E_POINTER.into());
        }
        Err(NOT_SUPPORTED.into())
    }
}
