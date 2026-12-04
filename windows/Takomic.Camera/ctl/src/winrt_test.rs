//! `takomic-camera winrt [exclusive] [gpu]`: opens the default camera with
//! WinRT MediaCapture, the API the Windows Camera app and Teams use, and
//! reports each step. Shows where such clients fail with a virtual camera.

use windows::Media::Capture::Frames::MediaFrameReaderStartStatus;
use windows::Media::Capture::{
    MediaCapture, MediaCaptureInitializationSettings, MediaCaptureMemoryPreference,
    MediaCaptureSharingMode, StreamingCaptureMode,
};

pub fn run(exclusive: bool, gpu: bool) -> windows_core::Result<()> {
    let settings = MediaCaptureInitializationSettings::new()?;
    settings.SetStreamingCaptureMode(StreamingCaptureMode::Video)?;
    settings.SetSharingMode(if exclusive {
        MediaCaptureSharingMode::ExclusiveControl
    } else {
        MediaCaptureSharingMode::SharedReadOnly
    })?;
    settings.SetMemoryPreference(if gpu {
        MediaCaptureMemoryPreference::Auto
    } else {
        MediaCaptureMemoryPreference::Cpu
    })?;
    let mc = MediaCapture::new()?;
    println!("InitializeWithSettingsAsync (exclusive={exclusive}, gpu={gpu}) ...");
    mc.InitializeWithSettingsAsync(&settings)?.get()?;
    println!("initialized");
    let sources = mc.FrameSources()?;
    let mut chosen = None;
    for kv in sources {
        let src = kv.Value()?;
        let info = src.Info()?;
        let fmt = src.CurrentFormat()?;
        let vf = fmt.VideoFormat()?;
        println!(
            "source {} kind {:?} stream {:?} format {} {}x{}",
            kv.Key()?,
            info.SourceKind()?,
            info.MediaStreamType()?,
            fmt.Subtype()?,
            vf.Width()?,
            vf.Height()?
        );
        chosen.get_or_insert(src);
    }
    let src = chosen.expect("no frame source");
    let reader = mc.CreateFrameReaderAsync(&src)?.get()?;
    let status = reader.StartAsync()?.get()?;
    println!("reader start: {:?}", status);
    if status != MediaFrameReaderStartStatus::Success {
        return Ok(());
    }
    let mut frames = 0;
    let mut last = None;
    for _ in 0..30 {
        std::thread::sleep(std::time::Duration::from_millis(100));
        if let Ok(f) = reader.TryAcquireLatestFrame() {
            let t = f.SystemRelativeTime().ok().and_then(|t| t.Value().ok()).map(|t| t.Duration);
            if t != last {
                frames += 1;
                last = t;
            }
        }
    }
    println!("distinct frames in 3 s (sampled every 100 ms): {frames}");
    let _ = reader.StopAsync()?.get();
    Ok(())
}
