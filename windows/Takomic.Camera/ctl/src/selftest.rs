//! `takomic-camera selftest <dll> <out-dir>`: loads the media source DLL in
//! this process (no registration, no Frame Server), starts it the way Frame
//! Server would, pulls a few frames in each format and saves one of each as a
//! BMP. Catches most source bugs before the admin-only install step.

use std::path::Path;

use windows::core::s;
use windows::Win32::Media::MediaFoundation::*;
use windows::Win32::System::Com::IClassFactory;
use windows::Win32::System::LibraryLoader::{GetProcAddress, LoadLibraryW};
use windows_core::{IUnknown, Interface, GUID, HRESULT, HSTRING, PROPVARIANT};

const CLSID: GUID = GUID::from_u128(0x1d2c7bdc_028d_41a5_94d9_81a85d185209);
const W: usize = 1280;
const H: usize = 720;

type GetClassObject = unsafe extern "system" fn(*const GUID, *const GUID, *mut *mut core::ffi::c_void) -> HRESULT;

pub fn run(dll: &str, out: &str) -> windows_core::Result<()> {
    unsafe {
        let module = LoadLibraryW(&HSTRING::from(dll))?;
        let proc = GetProcAddress(module, s!("DllGetClassObject")).ok_or(windows_core::Error::from_win32())?;
        let get: GetClassObject = core::mem::transmute(proc);
        let mut factory: Option<IClassFactory> = None;
        get(&CLSID, &IClassFactory::IID, &mut factory as *mut _ as *mut _).ok()?;
        let factory = factory.unwrap();
        let activate: IMFActivate = factory.CreateInstance(None)?;
        println!("activator: {} attributes", activate.GetCount()?);
        let source: IMFMediaSource = activate.ActivateObject()?;
        let ex: IMFMediaSourceEx = source.cast()?;
        let sattrs = ex.GetSourceAttributes()?;
        println!("source attributes: {}", sattrs.GetCount()?);
        let stattrs = ex.GetStreamAttributes(0)?;
        println!("stream attributes: {}", stattrs.GetCount()?);

        for index in 0..2u32 {
            let pd = source.CreatePresentationDescriptor()?;
            let mut selected = windows::Win32::Foundation::BOOL(0);
            let mut sd: Option<IMFStreamDescriptor> = None;
            pd.GetStreamDescriptorByIndex(0, &mut selected, &mut sd)?;
            let handler = sd.unwrap().GetMediaTypeHandler()?;
            let mt = handler.GetMediaTypeByIndex(index)?;
            handler.SetCurrentMediaType(&mt)?;
            let sub = mt.GetGUID(&MF_MT_SUBTYPE)?;
            let name = if sub == MFVideoFormat_NV12 { "nv12" } else { "rgb32" };
            pd.SelectStream(0)?;
            source.Start(&pd, &GUID::zeroed(), &PROPVARIANT::default())?;

            let mut stream: Option<IMFMediaStream> = None;
            for _ in 0..4 {
                let ev = source.GetEvent(MEDIA_EVENT_GENERATOR_GET_EVENT_FLAGS(0))?;
                let t = ev.GetType()?;
                println!("[{name}] source event {t}");
                if t == MENewStream.0 as u32 || t == MEUpdatedStream.0 as u32 {
                    let v = ev.GetValue()?;
                    stream = Some(IUnknown::try_from(&v)?.cast()?);
                }
                if t == MESourceStarted.0 as u32 {
                    break;
                }
            }
            let stream = stream.expect("no MENewStream");
            let mut saved = false;
            let mut got = 0;
            for _ in 0..3 {
                stream.RequestSample(None)?;
            }
            while got < 3 {
                let ev = stream.GetEvent(MEDIA_EVENT_GENERATOR_GET_EVENT_FLAGS(0))?;
                let t = ev.GetType()?;
                if t != MEMediaSample.0 as u32 {
                    println!("[{name}] stream event {t}");
                    continue;
                }
                got += 1;
                let sample: IMFSample = IUnknown::try_from(&ev.GetValue()?)?.cast()?;
                let buf = sample.ConvertToContiguousBuffer()?;
                let mut p = core::ptr::null_mut();
                let mut len = 0u32;
                buf.Lock(&mut p, None, Some(&mut len))?;
                let data = std::slice::from_raw_parts(p, len as usize).to_vec();
                buf.Unlock()?;
                println!("[{name}] sample {got}: {len} bytes, time {}", sample.GetSampleTime()?);
                if !saved && got == 3 {
                    let rgb = if name == "nv12" { nv12_to_rgb(&data) } else { bgrx_to_rgb(&data) };
                    let path = Path::new(out).join(format!("selftest_{name}.bmp"));
                    write_bmp(&path, &rgb).expect("write bmp");
                    println!("[{name}] saved {}", path.display());
                    saved = true;
                }
            }
            source.Stop()?;
        }
        source.Shutdown()?;
        println!("selftest ok");
    }
    Ok(())
}

fn bgrx_to_rgb(d: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(W * H * 3);
    for px in d.chunks_exact(4).take(W * H) {
        out.extend_from_slice(&[px[2], px[1], px[0]]);
    }
    out
}

fn nv12_to_rgb(d: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(W * H * 3);
    for y in 0..H {
        for x in 0..W {
            let yy = d[y * W + x] as f32 - 16.0;
            let uv = W * H + (y / 2) * W + (x / 2) * 2;
            let u = d[uv] as f32 - 128.0;
            let v = d[uv + 1] as f32 - 128.0;
            let c = |f: f32| f.clamp(0.0, 255.0) as u8;
            out.push(c(1.164 * yy + 1.793 * v));
            out.push(c(1.164 * yy - 0.213 * u - 0.533 * v));
            out.push(c(1.164 * yy + 2.112 * u));
        }
    }
    out
}

fn write_bmp(path: &Path, rgb: &[u8]) -> std::io::Result<()> {
    let row = W * 3;
    let size = 54 + row * H;
    let mut f = Vec::with_capacity(size);
    f.extend_from_slice(b"BM");
    f.extend_from_slice(&(size as u32).to_le_bytes());
    f.extend_from_slice(&[0; 4]);
    f.extend_from_slice(&54u32.to_le_bytes());
    f.extend_from_slice(&40u32.to_le_bytes());
    f.extend_from_slice(&(W as i32).to_le_bytes());
    f.extend_from_slice(&(-(H as i32)).to_le_bytes()); // top-down
    f.extend_from_slice(&1u16.to_le_bytes());
    f.extend_from_slice(&24u16.to_le_bytes());
    f.extend_from_slice(&[0; 24]);
    for px in rgb.chunks_exact(3) {
        f.extend_from_slice(&[px[2], px[1], px[0]]);
    }
    std::fs::write(path, f)
}
